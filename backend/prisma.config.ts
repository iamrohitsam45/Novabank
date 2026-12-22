import { existsSync } from 'node:fs';
import { defineConfig } from 'prisma/config';

// Prisma 7 no longer reads .env by itself.
if (existsSync('.env')) process.loadEnvFile('.env');

export default defineConfig({
  schema: 'prisma/schema.prisma',
  migrations: { path: 'prisma/migrations', seed: 'tsx prisma/seed.ts' },
  // `prisma generate` does not need a database, so the URL may be absent (Docker build, CI lint).
  datasource: { url: process.env.DATABASE_URL ?? 'postgresql://unset:unset@localhost:5432/unset' },
});
