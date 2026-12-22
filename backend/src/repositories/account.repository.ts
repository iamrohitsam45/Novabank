import type { BankAccount } from '@prisma/client';
import { Prisma } from '@prisma/client';
import { db, type Tx } from '../config/db';
import { errors } from '../utils/errors';

export const accountRepository = {
  listOpen: (userId: string) =>
    db.bankAccount.findMany({ where: { userId, status: { not: 'CLOSED' } }, orderBy: { createdAt: 'asc' } }),

  /** Object-level authorization: ownership is part of the query, never a later check. */
  async getOwned(userId: string, id: string, client: Tx = db): Promise<BankAccount> {
    const account = await client.bankAccount.findFirst({ where: { id, userId } });
    if (!account) throw errors.notFound('Account');
    return account;
  },

  /**
   * Locks rows with SELECT ... FOR UPDATE in a fixed (id) order, so two opposite transfers
   * between the same accounts queue up instead of deadlocking.
   */
  async lock(tx: Tx, ids: string[]): Promise<Map<string, BankAccount>> {
    const sorted = [...new Set(ids)].sort();
    await tx.$queryRaw`SELECT id FROM bank_accounts WHERE id IN (${Prisma.join(sorted.map((id) => Prisma.sql`${id}::uuid`))}) ORDER BY id FOR UPDATE`;
    const rows = await tx.bankAccount.findMany({ where: { id: { in: sorted } } });
    return new Map(rows.map((row) => [row.id, row]));
  },
};
