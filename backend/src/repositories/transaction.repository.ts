import type { Category, Prisma, TransactionStatus } from '@prisma/client';
import { db, type Tx } from '../config/db';
import { errors } from '../utils/errors';

const accountView = {
  select: { id: true, userId: true, accountNumber: true, nickname: true, user: { select: { profile: { select: { fullName: true } } } } },
} as const;

export const transactionInclude = {
  sourceAccount: accountView,
  destinationAccount: accountView,
} satisfies Prisma.TransactionInclude;

export type TransactionRow = Prisma.TransactionGetPayload<{ include: typeof transactionInclude }>;

export interface TransactionFilter {
  accountId?: string;
  cardId?: string;
  goalId?: string;
  direction?: 'CREDIT' | 'DEBIT';
  category?: Category;
  status?: TransactionStatus;
  from?: Date;
  to?: Date;
  minMinor?: bigint;
  maxMinor?: bigint;
  search?: string;
}

/** A user sees what they sent, plus what they received once it has settled. */
function visibleTo(userId: string, filter: TransactionFilter): Prisma.TransactionWhereInput {
  const mine = { userId, ...(filter.accountId ? { id: filter.accountId } : {}) };
  const sent: Prisma.TransactionWhereInput = { sourceAccount: mine };
  const received: Prisma.TransactionWhereInput = { destinationAccount: mine, status: 'COMPLETED' };
  if (filter.direction === 'DEBIT') return { AND: [sent, { NOT: { destinationAccount: mine } }] };
  if (filter.direction === 'CREDIT') return { AND: [received, { NOT: { sourceAccount: mine } }] };
  return { OR: [sent, received] };
}

export const transactionRepository = {
  async list(userId: string, filter: TransactionFilter, limit: number, cursor?: string) {
    const and: Prisma.TransactionWhereInput[] = [visibleTo(userId, filter)];
    if (filter.search) {
      const contains = { contains: filter.search, mode: 'insensitive' as const };
      and.push({ OR: [{ reference: contains }, { description: contains }, { remarks: contains }, { counterpartyName: contains }] });
    }
    const rows = await db.transaction.findMany({
      where: {
        AND: and,
        cardId: filter.cardId, goalId: filter.goalId, category: filter.category, status: filter.status,
        createdAt: { gte: filter.from, lt: filter.to },
        amountMinor: { gte: filter.minMinor, lte: filter.maxMinor },
      },
      include: transactionInclude,
      orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
      take: limit + 1,
      ...(cursor ? { cursor: { id: cursor }, skip: 1 } : {}),
    });
    const items = rows.slice(0, limit);
    return { items, nextCursor: rows.length > limit ? (items.at(-1)?.id ?? null) : null };
  },

  async getVisible(userId: string, id: string, client: Tx = db): Promise<TransactionRow> {
    const row = await client.transaction.findFirst({ where: { AND: [{ id }, visibleTo(userId, {})] }, include: transactionInclude });
    if (!row) throw errors.notFound('Transaction');
    return row;
  },
};
