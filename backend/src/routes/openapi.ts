import { STATUS_CODES } from 'node:http';
import { z } from 'zod';
import { env } from '../config/env';
import type { RouteDefinition } from './define';

type Json = Record<string, unknown>;
export type Examples = Record<string, unknown>;

const jsonSchema = (schema: z.ZodType) => {
  const { $schema: _ignored, ...rest } = z.toJSONSchema(schema, { io: 'input', unrepresentable: 'any' }) as Json;
  return rest;
};
export const routeKey = (r: RouteDefinition) => `${r.method.toUpperCase()} ${r.path}`;

function parameters(schema: z.ZodType | undefined, location: 'path' | 'query'): Json[] {
  if (!schema) return [];
  const { properties = {}, required = [] } = jsonSchema(schema) as { properties?: Record<string, Json>; required?: string[] };
  return Object.entries(properties).map(([name, property]) => ({ name, in: location, required: location === 'path' || required.includes(name), schema: property }));
}

function errorResponses(r: RouteDefinition): Json {
  const all: Record<string, string[]> = { 429: ['`RATE_LIMITED`: too many requests; see Retry-After.'] };
  const add = (status: string, text: string) => (all[status] ??= []).push(text);
  if (r.body || r.query || r.params) add('400', '`VALIDATION_ERROR`: a field is missing or not valid.');
  if (r.auth) add('401', '`TOKEN_EXPIRED`, `INVALID_TOKEN` or `SESSION_REVOKED`.');
  if (r.params && r.auth) add('404', '`NOT_FOUND`: missing, or owned by someone else.');
  if (r.money) {
    add('400', '`IDEMPOTENCY_KEY_REQUIRED`: the header is missing or not a UUID.');
    add('403', '`STEP_UP_REQUIRED` or `STEP_UP_USED`: confirm with PIN or biometrics again.');
  }
  for (const [key, text] of Object.entries(r.errors)) {
    const [status, code] = key.split(' ') as [string, string | undefined];
    add(status, code ? `\`${code}\`: ${text}` : text);
  }
  return Object.fromEntries(Object.entries(all).map(([status, lines]) => [
    status, { description: lines.join('\n\n'), content: { 'application/json': { schema: { $ref: '#/components/schemas/Error' } } } },
  ]));
}

export function buildOpenApi(routes: RouteDefinition[], examples: Examples = {}): Json {
  const paths: Record<string, Json> = {};
  for (const r of routes) {
    const path = `/api/v1${r.path.replace(/:(\w+)/g, '{$1}')}`;
    const headers = r.money
      ? [
        { name: 'Idempotency-Key', in: 'header', required: true, schema: { type: 'string', format: 'uuid' }, description: 'New UUID per user action. Reuse it only to retry that same action.' },
        { name: 'X-Step-Up-Token', in: 'header', required: true, schema: { type: 'string' }, description: 'Single-use token from POST /auth/step-up.' },
      ] : [];
    const example = examples[routeKey(r)];
    (paths[path] ??= {})[r.method] = {
      tags: [r.tag], summary: r.summary,
      description: r.auth ? `Requires a bearer token.${r.money ? ' Requires fresh PIN or biometric confirmation and runs at most once per Idempotency-Key.' : ''} Only the caller's own data is reachable.` : 'Public.',
      security: r.auth ? [{ bearerAuth: [] }] : [],
      parameters: [...parameters(r.params, 'path'), ...parameters(r.query, 'query'), ...headers],
      ...(r.body ? { requestBody: { required: true, content: { 'application/json': { schema: jsonSchema(r.body), example: r.exampleBody } } } } : {}),
      responses: {
        [r.status]: { description: STATUS_CODES[r.status], ...(r.status === 204 ? {} : { content: { 'application/json': { schema: { type: 'object' }, ...(example === undefined ? {} : { example }) } } }) },
        ...errorResponses(r),
      },
    };
  }
  return {
    openapi: '3.1.0',
    info: {
      title: 'NovaBank API', version: '1.0.0',
      description: 'Simulated banking API for a portfolio project. Not a real bank: no real money, accounts or card numbers. All amounts are integer minor units (paise): 12345 means INR 123.45.',
    },
    servers: [{ url: env.PUBLIC_BASE_URL }],
    paths,
    components: {
      securitySchemes: { bearerAuth: { type: 'http', scheme: 'bearer', bearerFormat: 'JWT' } },
      schemas: {
        Error: {
          type: 'object', required: ['error'],
          properties: { error: { type: 'object', required: ['code', 'message', 'requestId'], properties: { code: { type: 'string' }, message: { type: 'string' }, requestId: { type: 'string' }, details: {} } } },
          example: { error: { code: 'INSUFFICIENT_FUNDS', message: 'There is not enough available balance.', requestId: '0b0c9f0e-6d3a-4b8f-9a53-0f1a2b3c4d5e' } },
        },
      },
    },
  };
}

/** Postman v2.1 collection with variables, and scripts that save tokens after sign-in. */
export function buildPostman(routes: RouteDefinition[], examples: Examples = {}): Json {
  const saveTokens = [
    'const r = pm.response.json();',
    'const t = r.tokens || r;',
    "if (t.accessToken) { pm.collectionVariables.set('accessToken', t.accessToken); pm.collectionVariables.set('refreshToken', t.refreshToken); }",
    "if (r.challenge) { pm.collectionVariables.set('challengeId', r.challenge.challengeId); pm.collectionVariables.set('otp', r.challenge.demoCode); }",
    "if (r.stepUpToken) { pm.collectionVariables.set('stepUpToken', r.stepUpToken); }",
  ];
  const item = (r: RouteDefinition): Json => {
    const body = r.exampleBody
      ? JSON.stringify(r.exampleBody, null, 2).replace(/"challengeId": "[^"]*"/, '"challengeId": "{{challengeId}}"').replace(/"code": "\d+"/, '"code": "{{otp}}"').replace(/"refreshToken": "[^"]*"/, '"refreshToken": "{{refreshToken}}"')
      : undefined;
    const request = {
      method: r.method.toUpperCase(),
      header: [
        ...(body ? [{ key: 'Content-Type', value: 'application/json' }] : []),
        ...(r.money ? [{ key: 'Idempotency-Key', value: '{{$guid}}' }, { key: 'X-Step-Up-Token', value: '{{stepUpToken}}' }] : []),
      ],
      url: {
        raw: `{{baseUrl}}/api/v1${r.path}`, host: ['{{baseUrl}}'], path: ['api', 'v1', ...r.path.slice(1).split('/')],
        variable: [...r.path.matchAll(/:(\w+)/g)].map((m) => ({ key: m[1], value: '' })),
        query: parameters(r.query, 'query').map((p) => ({ key: p.name, value: '', disabled: !p.required })),
      },
      description: r.summary, ...(body ? { body: { mode: 'raw', raw: body } } : {}), ...(r.auth ? {} : { auth: { type: 'noauth' } }),
    };
    const example = examples[routeKey(r)];
    return {
      name: r.summary, request,
      ...(r.tag === 'Authentication' ? { event: [{ listen: 'test', script: { type: 'text/javascript', exec: ['if (pm.response.code === 204) return;', ...saveTokens] } }] } : {}),
      response: example === undefined ? [] : [{ name: 'Example', status: STATUS_CODES[r.status], code: r.status, originalRequest: request, header: [{ key: 'Content-Type', value: 'application/json' }], body: JSON.stringify(example, null, 2) }],
    };
  };
  return {
    info: { name: 'NovaBank API', schema: 'https://schema.getpostman.com/json/collection/v2.1.0/collection.json', description: 'Sign in, verify the OTP, then call Step-up before any money request (each step-up token works once).' },
    auth: { type: 'bearer', bearer: [{ key: 'token', value: '{{accessToken}}', type: 'string' }] },
    variable: ['baseUrl', 'accessToken', 'refreshToken', 'challengeId', 'otp', 'stepUpToken'].map((key) => ({ key, value: key === 'baseUrl' ? 'http://localhost:4000' : '' })),
    item: [...new Set(routes.map((r) => r.tag))].map((tag) => ({ name: tag, item: routes.filter((r) => r.tag === tag).map(item) })),
  };
}
