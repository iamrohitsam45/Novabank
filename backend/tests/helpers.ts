import { randomUUID } from 'node:crypto';
import { once } from 'node:events';
import type { Express } from 'express';
import request from 'supertest';
import { createApp } from '../src/app';
import { db } from '../src/config/db';
import { redis } from '../src/config/redis';
import { hashSecret } from '../src/security/crypto';
import { verifyLedger } from '../src/services/ledger.service';

export const PASSWORD = 'DemoPass2026';
export const PIN = '246810';
export const app: Express = createApp();
export const device = (id = 'device-a') => ({ deviceId: id, deviceName: `Test iPhone ${id}` });

let secrets: Promise<[string, string]> | undefined;

export async function resetState(): Promise<void> {
  if (redis.status !== 'ready') await once(redis, 'ready');
  await redis.flushdb();
  await db.$executeRaw`TRUNCATE users, bank_accounts, transactions, ledger_entries, savings_goals, audit_logs CASCADE`;
  await db.$executeRaw`DELETE FROM ledger_accounts WHERE kind <> 'SYSTEM'`;
}

export async function closeAll(): Promise<void> {
  await db.$disconnect();
  redis.disconnect();
}

type Method = 'get' | 'post' | 'put' | 'patch' | 'delete';

/** A signed-in customer with one funded current account. */
export class TestUser {
  accountId = '';
  accountNumber = '';
  constructor(readonly id: string, readonly email: string, readonly token: string, readonly refreshToken: string, readonly sessionId: string) {}

  call(method: Method, path: string, body?: object) {
    const req = request(app)[method](`/api/v1${path}`).auth(this.token, { type: 'bearer' });
    return body ? req.send(body) : req;
  }

  async stepUp(): Promise<string> {
    return (await this.call('post', '/auth/step-up', { method: 'PIN', pin: PIN }).expect(200)).body.stepUpToken;
  }

  async money(path: string, body: object, options: { key?: string; stepUp?: string } = {}) {
    return this.call('post', path, body).set('Idempotency-Key', options.key ?? randomUUID()).set('X-Step-Up-Token', options.stepUp ?? (await this.stepUp()));
  }

  async balance(accountId = this.accountId): Promise<{ availableMinor: number; ledgerMinor: number; heldMinor: number }> {
    return (await this.call('get', `/accounts/${accountId}/balance`).expect(200)).body;
  }
}

export async function signIn(email: string, deviceId = 'device-a', password = PASSWORD) {
  let response = await request(app).post('/api/v1/auth/login').send({ email, password, device: device(deviceId) }).expect(200);
  if (response.body.status === 'OTP_REQUIRED') {
    const { challengeId, demoCode: code } = response.body.challenge;
    response = await request(app).post('/api/v1/auth/verify-otp').send({ challengeId, code, device: device(deviceId) }).expect(200);
  }
  const { tokens, user } = response.body;
  return new TestUser(user.id, email, tokens.accessToken, tokens.refreshToken, tokens.sessionId);
}

/** Opens with INR 10,000.00, the simulated welcome deposit. */
export async function createUser(name = 'Test User'): Promise<TestUser> {
  secrets ??= Promise.all([hashSecret(PASSWORD), hashSecret(PIN)]);
  const [passwordHash, pinHash] = await secrets;
  const email = `${randomUUID()}@example.com`;
  await db.user.create({ data: { email, passwordHash, pinHash, status: 'ACTIVE', profile: { create: { fullName: name } } } });
  const user = await signIn(email);
  const account = (await user.call('post', '/accounts', { type: 'CURRENT', nickname: 'Everyday' }).expect(201)).body;
  user.accountId = account.id;
  user.accountNumber = account.accountNumber;
  return user;
}

export const toNumber = (accountNumber: string) => ({ kind: 'ACCOUNT_NUMBER', accountNumber });

export async function expectLedgerConsistent(): Promise<void> {
  expect(await verifyLedger(db)).toEqual({ ok: true, unbalancedTransactions: 0, accountMismatches: 0, goalMismatches: 0, holdMismatches: 0 });
}
