import { Prisma, type IdempotencyKey } from '@prisma/client';
import { redis } from '../config/redis';
import { db, type Tx } from '../config/db';
import { sha256 } from '../security/crypto';
import { STEP_UP_TTL_SECONDS, verifyStepUpToken } from '../security/tokens';
import { type MoneyContext, StatusResponse } from '../types/context';
import { AppError, errors } from '../utils/errors';
import { newReference } from '../utils/identifiers';
import { daysFromNow } from '../utils/time';
import { audit } from './audit.service';
import { invalidateUser } from './cache.service';
import type { NewTransaction } from './ledger.service';
import { AfterCommit, notify } from './notification.service';

/** Thrown when a well-formed request is declined, so the attempt shows up in the user's history. */
export class DeclinedError extends AppError {
  constructor(code: string, message: string, readonly attempt: NewTransaction) {
    super(422, code, message);
  }
}

interface MoneyOperation {
  scope: string;
  request: unknown;
  context: MoneyContext;
  /** Runs inside one database transaction. Anything thrown rolls everything back. */
  execute: (tx: Tx, after: AfterCommit) => Promise<unknown>;
}

const isDuplicateKey = (error: unknown) =>
  error instanceof Prisma.PrismaClientKnownRequestError && error.code === 'P2002' && error.meta?.modelName === 'IdempotencyKey';

async function consumeStepUp(context: MoneyContext): Promise<void> {
  const claims = verifyStepUpToken(context.stepUpToken);
  if (claims.sub !== context.userId || claims.sid !== context.sessionId) {
    throw errors.forbidden('STEP_UP_REQUIRED', 'Confirm with your PIN or biometrics to continue.');
  }
  // Fails closed: with Redis down, single use cannot be proven, so no money moves.
  const first = await redis.set(`stepup:${claims.jti}`, '1', 'EX', STEP_UP_TTL_SECONDS + 5, 'NX').catch(() => {
    throw new AppError(503, 'SERVICE_UNAVAILABLE', 'Payments are briefly unavailable. No money has moved.');
  });
  if (first !== 'OK') throw errors.forbidden('STEP_UP_USED', 'That confirmation was already used. Please confirm again.');
}

function replay(row: IdempotencyKey, scope: string, requestHash: string): StatusResponse {
  if (row.scope !== scope || row.requestHash !== requestHash) {
    throw errors.conflict('IDEMPOTENCY_KEY_REUSED', 'This Idempotency-Key was already used for a different request.');
  }
  return new StatusResponse(row.responseStatus ?? 200, row.responseBody, true);
}

/**
 * Runs a financial operation exactly once per (user, Idempotency-Key).
 *
 * The key row is inserted in the same transaction as the ledger entries. A concurrent duplicate
 * blocks on the unique index until the first request finishes: if that one committed, the
 * duplicate gets the stored response; if it rolled back, the duplicate runs as the first.
 */
export async function runMoneyOperation({ scope, request, context, execute }: MoneyOperation): Promise<StatusResponse> {
  const { userId, idempotencyKey: key, meta } = context;
  const requestHash = sha256(JSON.stringify(request, (_k, v: unknown) => (typeof v === 'bigint' ? v.toString() : v)));
  const findKey = () => db.idempotencyKey.findUnique({ where: { userId_key: { userId, key } } });
  const newKey = { userId, key, scope, requestHash, expiresAt: daysFromNow(1) };

  const existing = await findKey();
  if (existing) return replay(existing, scope, requestHash);

  const after = new AfterCommit();
  after.add(() => invalidateUser(userId));
  try {
    const body = await db.$transaction(async (tx) => {
      const row = await tx.idempotencyKey.create({ data: newKey });
      await consumeStepUp(context);
      const result = await execute(tx, after);
      const json = JSON.parse(JSON.stringify(result)) as Prisma.InputJsonValue;
      await tx.idempotencyKey.update({ where: { id: row.id }, data: { responseStatus: 201, responseBody: json } });
      return json;
    }, { timeout: 15_000, maxWait: 10_000 });
    await after.run();
    return new StatusResponse(201, body);
  } catch (error) {
    if (isDuplicateKey(error) || (error instanceof AppError && error.code === 'STEP_UP_USED')) {
      const winner = await findKey();
      if (winner) return replay(winner, scope, requestHash);
    }
    if (error instanceof DeclinedError) return recordDecline(error, newKey, context);
    if (error instanceof AppError) {
      await audit({ userId, action: scope, outcome: 'FAILURE', metadata: { code: error.code }, meta });
    }
    throw error;
  }
}

/** Runs after rollback: stores the declined attempt (no ledger entries) and its replayable response. */
async function recordDecline(
  error: DeclinedError, newKey: { userId: string; key: string; scope: string; requestHash: string; expiresAt: Date }, context: MoneyContext,
): Promise<StatusResponse> {
  const { userId, meta } = context;
  const after = new AfterCommit();
  const body = { error: { code: error.code, message: error.message, requestId: meta.requestId } };
  await db.$transaction(async (tx) => {
    await tx.idempotencyKey.create({ data: { ...newKey, responseStatus: 422, responseBody: body } });
    const failed = await tx.transaction.create({
      data: { ...error.attempt, reference: newReference(), status: 'FAILED', failureCode: error.code },
    });
    await audit({ userId, action: newKey.scope, entity: 'Transaction', entityId: failed.id, outcome: 'FAILURE', metadata: { code: error.code }, meta }, tx);
    await notify(tx, after, userId, {
      type: 'PAYMENT_FAILED', title: 'Payment not completed', body: `${error.attempt.description}: ${error.message}`, link: `novabank://transactions/${failed.id}`,
    });
  });
  after.add(() => invalidateUser(userId));
  await after.run();
  return new StatusResponse(422, body);
}
