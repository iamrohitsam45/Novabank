import { Router, type RequestHandler } from 'express';
import { z } from 'zod';
import { authenticate } from '../middleware/authenticate';
import { rateLimit, type RateLimitName } from '../middleware/rate-limit';
import { type Ctx, FileResponse, StatusResponse } from '../types/context';
import { errors } from '../utils/errors';

/**
 * One declaration per endpoint. The Express router, the OpenAPI document and the Postman
 * collection are all built from it, so the documentation cannot drift from the code.
 */
export interface RouteDefinition {
  method: 'get' | 'post' | 'put' | 'patch' | 'delete';
  path: string;
  tag: string;
  summary: string;
  auth: boolean;
  /** Needs an Idempotency-Key and a fresh X-Step-Up-Token. */
  money: boolean;
  limit?: RateLimitName;
  status: number;
  params?: z.ZodType;
  query?: z.ZodType;
  body?: z.ZodType;
  exampleBody?: unknown;
  errors: Record<string, string>;
  handler: (ctx: Ctx<{ params: never; query: never; body: never }>) => unknown;
}

interface Input<P extends z.ZodType, Q extends z.ZodType, B extends z.ZodType> {
  method: RouteDefinition['method'];
  path: string;
  tag: string;
  summary: string;
  public?: boolean;
  money?: boolean;
  limit?: RateLimitName;
  status?: number;
  params?: P;
  query?: Q;
  body?: B;
  exampleBody?: z.input<B>;
  errors?: Record<string, string>;
  handler: (ctx: Ctx<{ params: z.output<P>; query: z.output<Q>; body: z.output<B> }>) => unknown;
}

export function route<P extends z.ZodType, Q extends z.ZodType, B extends z.ZodType>(r: Input<P, Q, B>): RouteDefinition {
  return {
    ...r,
    auth: !r.public,
    money: r.money ?? false,
    limit: r.limit ?? (r.money ? 'money' : undefined),
    status: r.status ?? 200,
    errors: r.errors ?? {},
    handler: r.handler,
  };
}

const idempotencyKeySchema = z.uuid();

function toHandler(definition: RouteDefinition): RequestHandler {
  return async (req, res) => {
    const auth = req.auth ?? { userId: '', sessionId: '' };
    const meta = { ip: req.ip ?? 'unknown', requestId: req.id as string };
    let money = { ...auth, meta, idempotencyKey: '', stepUpToken: '' };
    if (definition.money) {
      const key = idempotencyKeySchema.safeParse(req.get('Idempotency-Key'));
      if (!key.success) throw errors.badRequest('IDEMPOTENCY_KEY_REQUIRED', 'Send a UUID in the Idempotency-Key header.');
      money = { ...money, idempotencyKey: key.data, stepUpToken: req.get('X-Step-Up-Token') ?? '' };
    }
    const result = await definition.handler({
      req, auth, meta, money,
      params: definition.params?.parse(req.params) as never,
      query: definition.query?.parse(req.query) as never,
      body: definition.body?.parse(req.body ?? {}) as never,
    });
    // Account data must not be kept by shared or on-device HTTP caches.
    res.setHeader('Cache-Control', 'no-store');
    if (result instanceof FileResponse) {
      res.type(result.contentType).attachment(result.filename).send(result.data);
    } else if (result instanceof StatusResponse) {
      if (result.replayed) res.setHeader('Idempotent-Replayed', 'true');
      res.status(result.status).json(result.body);
    } else if (result === undefined) {
      res.status(204).end();
    } else {
      res.status(definition.status).json(result);
    }
  };
}

export function buildRouter(definitions: RouteDefinition[]): Router {
  const router = Router();
  for (const definition of definitions) {
    const chain: RequestHandler[] = [];
    if (definition.auth) chain.push(authenticate);
    if (definition.limit) chain.push(rateLimit(definition.limit, definition.auth ? 'user' : 'ip'));
    router[definition.method](definition.path, ...chain, toHandler(definition));
  }
  return router;
}
