import { PrismaPg } from '@prisma/adapter-pg';
import { Prisma, PrismaClient } from '@prisma/client';
import { env } from './env';

export const db = new PrismaClient({
  adapter: new PrismaPg({ connectionString: env.DATABASE_URL, max: 15 }),
});

/** A client bound to an open database transaction. */
export type Tx = Prisma.TransactionClient;
