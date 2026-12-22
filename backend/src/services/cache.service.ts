import { redis } from '../config/redis';
import { logger } from '../config/logger';

/**
 * Per-user read cache. Invalidation bumps a version number instead of deleting keys, so one
 * INCR makes every cached view of that user unreachable. Redis errors fall back to the database.
 */
const versionKey = (userId: string) => `cachever:${userId}`;

export async function cached<T>(userId: string, name: string, ttlSeconds: number, load: () => Promise<T>): Promise<T> {
  let key: string | undefined;
  try {
    key = `cache:${userId}:${(await redis.get(versionKey(userId))) ?? '0'}:${name}`;
    const hit = await redis.get(key);
    if (hit) return JSON.parse(hit) as T;
  } catch (error) {
    logger.warn({ err: (error as Error).message }, 'Cache read failed');
  }
  const value = await load();
  if (key) await redis.set(key, JSON.stringify(value), 'EX', ttlSeconds).catch(() => undefined);
  return value;
}

export async function invalidateUser(userId: string): Promise<void> {
  await redis.multi().incr(versionKey(userId)).expire(versionKey(userId), 86_400).exec().catch(() => undefined);
}
