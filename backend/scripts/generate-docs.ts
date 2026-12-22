/**
 * Writes docs/openapi.json and docs/NovaBank.postman_collection.json from the route table.
 *
 * With `--capture`, it also calls every endpoint and stores the real responses as examples.
 * Capture changes data, so point DATABASE_URL at a disposable, freshly seeded database.
 */
import { randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import request from 'supertest';
import { createApp } from '../src/app';
import { db } from '../src/config/db';
import { redis } from '../src/config/redis';
import { allRoutes } from '../src/routes';
import { buildOpenApi, buildPostman, type Examples, routeKey } from '../src/routes/openapi';

const EXAMPLES = 'docs/response-examples.json';
const device = { deviceId: 'docs-capture', deviceName: 'iPhone 16 Pro' };

/** Tokens and codes are replaced, and long lists are cut, before anything is written to disk. */
function clean(value: unknown, key = ''): unknown {
  if (['accessToken', 'refreshToken', 'stepUpToken', 'challenge'].includes(key) && typeof value === 'string') return `<${key}>`;
  if (key === 'demoCode' && value) return '123456';
  if (Array.isArray(value)) return value.slice(0, 2).map((v) => clean(v));
  if (value && typeof value === 'object') return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, clean(v, k)]));
  return value;
}

async function capture(): Promise<Examples> {
  if (redis.status !== 'ready') await once(redis, 'ready');
  await redis.flushdb();
  const app = createApp();
  const examples: Examples = {};
  const api = (method: string, path: string) => request(app)[method as 'get'](`/api/v1${path}`);

  const signIn = async (email: string) => {
    const login = await api('post', '/auth/login').send({ email, password: 'DemoPass2026', device });
    const verified = await api('post', '/auth/verify-otp').send({ challengeId: login.body.challenge.challengeId, code: login.body.challenge.demoCode, device });
    return { login: login.body, verified: verified.body };
  };
  const main = await signIn('aarav@demo.novabank.app');
  const token = main.verified.tokens.accessToken as string;
  const get = async (path: string) => (await api('get', path).auth(token, { type: 'bearer' })).body;

  const [accounts, transactions, cards, goals, billers, beneficiaries, notifications] = await Promise.all(
    ['/accounts', '/transactions', '/cards', '/goals', '/billers', '/beneficiaries', '/notifications'].map(get),
  );
  const current = accounts.items[0].id;
  const ids: Record<string, string> = {
    accounts: current, transactions: transactions.items[0].id, cards: cards.items[0].id, goals: goals.items[0].id, notifications: notifications.items[0].id,
  };
  const empty = (await api('post', '/accounts').auth(token, { type: 'bearer' }).send({ type: 'SAVINGS', nickname: 'Rainy day' })).body.id;
  const bodies: Record<string, unknown> = {
    'POST /transfers': { sourceAccountId: current, destination: { kind: 'BENEFICIARY', beneficiaryId: beneficiaries.items[0].id }, amountMinor: 25000, remarks: 'Lunch' },
    'POST /beneficiaries': undefined,
    'POST /cards': { accountId: empty },
    'POST /goals/:id/contribute': { accountId: current, amountMinor: 100000 },
    'POST /goals/:id/withdraw': { accountId: current, amountMinor: 50000 },
    'POST /billers/saved': { billerId: billers.items[0].id, consumerNumber: 'DEMO-778812', nickname: 'Home power', dueDay: 10, typicalAmountMinor: 180000 },
    'POST /bill-payments': { billerId: billers.items[0].id, consumerNumber: 'DEMO-778812', accountId: current, amountMinor: 180000 },
  };
  const payer = await db.beneficiary.findUniqueOrThrow({ where: { id: beneficiaries.items[0].id }, include: { bankAccount: true } });
  bodies['POST /money-requests'] = { payerAccountNumber: payer.bankAccount.accountNumber, accountId: current, amountMinor: 50000, note: 'Movie tickets' };
  bodies['POST /beneficiaries'] = { accountNumber: payer.bankAccount.accountNumber, nickname: 'Diya' };

  examples['POST /auth/login'] = main.login;
  examples['POST /auth/verify-otp'] = main.verified;
  const query: Record<string, string> = {
    'GET /accounts/:id/statement': `?month=${new Date().toISOString().slice(0, 7)}`, 'GET /accounts/lookup': `?accountNumber=${payer.bankAccount.accountNumber}`,
  };
  const skip = new Set(['POST /auth/logout', 'POST /profile/delete', 'POST /profile/password', 'POST /auth/login', 'POST /auth/verify-otp', 'POST /auth/refresh']);

  // Reads first, so examples show seeded data; then writes.
  for (const r of [...allRoutes].sort((a, b) => Number(a.method !== 'get') - Number(b.method !== 'get'))) {
    const key = routeKey(r);
    if (skip.has(key) || r.status === 204) continue;
    let path = r.path.replace(':category', 'FOOD').replace(':id', ids[r.path.split('/')[1]!] ?? ids.transactions!);
    if (key === 'POST /beneficiaries') await db.beneficiary.delete({ where: { id: beneficiaries.items[0].id } });
    if (key === 'GET /transfers/:id') path = path.replace(ids.transactions!, (await db.transaction.findFirstOrThrow({ where: { type: 'TRANSFER', sourceAccountId: current } })).id);
    let call = api(r.method, path + (query[key] ?? ''));
    if (r.auth) call = call.auth(token, { type: 'bearer' });
    if (r.money) {
      const stepUp = await api('post', '/auth/step-up').auth(token, { type: 'bearer' }).send({ method: 'PIN', pin: '246810' });
      call = call.set('Idempotency-Key', randomUUID()).set('X-Step-Up-Token', stepUp.body.stepUpToken);
    }
    const body = bodies[key] ?? r.exampleBody;
    const response = await (body ? call.send(body) : call);
    if (response.status >= 400) throw new Error(`${key} -> ${response.status} ${JSON.stringify(response.body)}`);
    examples[key] = response.body;
    if (key === 'POST /cards/:id/replace') ids.cards = response.body.id;
  }
  const refreshed = await api('post', '/auth/refresh').send({ refreshToken: main.verified.tokens.refreshToken });
  examples['POST /auth/refresh'] = refreshed.body;
  return clean(examples) as Examples;
}

async function main() {
  if (process.argv.includes('--capture')) writeFileSync(EXAMPLES, `${JSON.stringify(await capture(), null, 2)}\n`);
  const examples: Examples = existsSync(EXAMPLES) ? JSON.parse(readFileSync(EXAMPLES, 'utf8')) : {};
  writeFileSync('docs/openapi.json', `${JSON.stringify(buildOpenApi(allRoutes, examples), null, 2)}\n`);
  writeFileSync('docs/NovaBank.postman_collection.json', `${JSON.stringify(buildPostman(allRoutes, examples), null, 2)}\n`);
  console.log(`Documented ${allRoutes.length} endpoints, ${Object.keys(examples).length} with captured responses.`);
}

main()
  .catch((error: unknown) => {
    console.error(error);
    process.exitCode = 1;
  })
  .finally(async () => {
    await db.$disconnect();
    redis.disconnect();
  });
