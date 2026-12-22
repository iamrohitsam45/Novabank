import { z } from 'zod';

const optionalString = z.string().optional().transform((v) => (v ? v : undefined));

const schema = z
  .object({
    NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
    PORT: z.coerce.number().int().default(4000),
    PUBLIC_BASE_URL: z.url().default('http://localhost:4000'),
    DATABASE_URL: z.string().min(1),
    REDIS_URL: z.string().min(1),
    JWT_ACCESS_SECRET: z.string().min(32, 'must be at least 32 characters'),
    OTP_HMAC_SECRET: z.string().min(32, 'must be at least 32 characters'),
    DEMO_MODE: z.stringbool().default(true),
    ACCESS_TOKEN_TTL_SECONDS: z.coerce.number().int().positive().default(900),
    REFRESH_TOKEN_TTL_DAYS: z.coerce.number().positive().default(7),
    SESSION_ABSOLUTE_TTL_DAYS: z.coerce.number().positive().default(30),
    REVIEW_THRESHOLD_MINOR: z.coerce.bigint().default(5_000_000n),
    REVIEW_HOLD_SECONDS: z.coerce.number().int().nonnegative().default(30),
    CORS_ORIGINS: z.string().default('').transform((v) => v.split(',').map((s) => s.trim()).filter(Boolean)),
    TRUST_PROXY_HOPS: z.coerce.number().int().nonnegative().default(0),
    AI_API_KEY: optionalString,
    AI_MODEL: z.string().default('claude-haiku-5-5'),
    APNS_KEY_ID: optionalString,
    APNS_TEAM_ID: optionalString,
    APNS_BUNDLE_ID: optionalString,
    APNS_PRIVATE_KEY: optionalString.transform((v) => v?.replace(/\\n/g, '\n')),
    APNS_ENV: z.enum(['sandbox', 'production']).default('sandbox'),
  })
  .refine((e) => e.JWT_ACCESS_SECRET !== e.OTP_HMAC_SECRET, 'JWT_ACCESS_SECRET and OTP_HMAC_SECRET must differ');

const parsed = schema.safeParse(process.env);
if (!parsed.success) {
  // Names and reasons only: never echo values, they may be secrets.
  throw new Error(`Invalid environment configuration:\n${z.prettifyError(parsed.error)}`);
}

export const env = parsed.data;
