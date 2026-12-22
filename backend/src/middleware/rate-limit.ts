import type { RequestHandler } from 'express';
import { RateLimiterMemory, RateLimiterRedis, RateLimiterRes } from 'rate-limiter-flexible';
import { redis } from '../config/redis';
import { AppError } from '../utils/errors';

export const RATE_LIMITS = {
  global: { points: 300, duration: 60 },
  auth: { points: 20, duration: 60 },
  otp: { points: 10, duration: 60 },
  money: { points: 30, duration: 60 },
  insights: { points: 10, duration: 60 },
} as const;
export type RateLimitName = keyof typeof RATE_LIMITS;

const limiters = Object.fromEntries(
  Object.entries(RATE_LIMITS).map(([name, options]) => [
    name,
    new RateLimiterRedis({
      storeClient: redis,
      keyPrefix: `rl:${name}`,
      ...options,
      // If Redis is down, each instance still limits from memory instead of failing open.
      insuranceLimiter: new RateLimiterMemory({ keyPrefix: `rl:${name}`, ...options }),
    }),
  ]),
) as Record<RateLimitName, RateLimiterRedis>;

export function rateLimit(name: RateLimitName, by: 'ip' | 'user' = 'ip'): RequestHandler {
  return async (req, res, next) => {
    const key = by === 'user' && req.auth ? req.auth.userId : (req.ip ?? 'unknown');
    try {
      const state = await limiters[name].consume(key);
      res.setHeader('RateLimit-Remaining', state.remainingPoints);
      next();
    } catch (rejection) {
      if (!(rejection instanceof RateLimiterRes)) return next(rejection);
      const retryAfter = Math.ceil(rejection.msBeforeNext / 1000);
      res.setHeader('Retry-After', retryAfter);
      next(new AppError(429, 'RATE_LIMITED', `Too many requests. Try again in ${retryAfter} seconds.`));
    }
  };
}
