import type { SavingsGoal } from '@prisma/client';
import { randomUUID } from 'node:crypto';
import { db, type Tx } from '../config/db';
import { accountRepository } from '../repositories/account.repository';
import type { MoneyContext, RequestMeta } from '../types/context';
import { errors } from '../utils/errors';
import type { CreateGoal, MoveGoalMoney, UpdateGoal } from '../validators/schemas';
import { audit } from './audit.service';
import { invalidateUser } from './cache.service';
import { createCompleted, type NewTransaction, post } from './ledger.service';
import { DeclinedError, runMoneyOperation } from './money-operation';
import { notify } from './notification.service';
import { presentGoal } from './presenters';
import { accountParty, assertCanDebit } from './transfer.service';

async function getOwned(userId: string, id: string, client: Tx = db): Promise<SavingsGoal> {
  const goal = await client.savingsGoal.findFirst({ where: { id, userId, status: { not: 'CLOSED' } } });
  if (!goal) throw errors.notFound('Savings goal');
  return goal;
}

async function lockGoal(tx: Tx, userId: string, id: string): Promise<SavingsGoal> {
  await tx.$queryRaw`SELECT id FROM savings_goals WHERE id = ${id}::uuid FOR NO KEY UPDATE`;
  return getOwned(userId, id, tx);
}

const goalParty = (g: SavingsGoal) => ({ kind: 'goal' as const, id: g.id, ledgerAccountId: g.ledgerAccountId });
const statusFor = (saved: bigint, target: bigint) => (saved >= target ? 'COMPLETED' as const : 'ACTIVE' as const);

export async function openGoal(tx: Tx, userId: string, input: CreateGoal) {
  return tx.savingsGoal.create({
    data: {
      name: input.name, kind: input.kind, targetMinor: BigInt(input.targetMinor), targetDate: new Date(input.targetDate), user: { connect: { id: userId } },
      ledgerAccount: { create: { code: `GOAL_${randomUUID()}`, kind: 'SAVINGS_GOAL', name: 'Savings goal' } },
    },
  });
}

export const goalService = {
  async list(userId: string) {
    const rows = await db.savingsGoal.findMany({ where: { userId, status: { not: 'CLOSED' } }, orderBy: { targetDate: 'asc' } });
    return { items: rows.map(presentGoal) };
  },
  get: async (userId: string, id: string) => presentGoal(await getOwned(userId, id)),

  async create(userId: string, input: CreateGoal, meta: RequestMeta) {
    if ((await db.savingsGoal.count({ where: { userId, status: { not: 'CLOSED' } } })) >= 10) throw errors.business('GOAL_LIMIT', 'You can have up to 10 goals.');
    const goal = await openGoal(db, userId, input);
    await audit({ userId, action: 'goal.create', entity: 'SavingsGoal', entityId: goal.id, meta });
    return presentGoal(goal);
  },

  async update(userId: string, id: string, input: UpdateGoal, meta: RequestMeta) {
    const goal = await db.$transaction(async (tx) => {
      const current = await lockGoal(tx, userId, id);
      const targetMinor = input.targetMinor ? BigInt(input.targetMinor) : current.targetMinor;
      return tx.savingsGoal.update({
        where: { id },
        data: { name: input.name, targetMinor, targetDate: input.targetDate ? new Date(input.targetDate) : undefined, status: statusFor(current.savedMinor, targetMinor) },
      });
    });
    await audit({ userId, action: 'goal.update', entity: 'SavingsGoal', entityId: id, meta });
    return presentGoal(goal);
  },

  /** A goal holding money cannot be closed, so no balance can disappear with it. */
  async close(userId: string, id: string, meta: RequestMeta) {
    await db.$transaction(async (tx) => {
      const goal = await lockGoal(tx, userId, id);
      if (goal.savedMinor > 0n) throw errors.business('GOAL_NOT_EMPTY', 'Withdraw the saved money before deleting this goal.');
      await tx.savingsGoal.update({ where: { id }, data: { status: 'CLOSED' } });
      await audit({ userId, action: 'goal.close', entity: 'SavingsGoal', entityId: id, meta }, tx);
    });
  },

  move(context: MoneyContext, id: string, input: MoveGoalMoney, kind: 'CONTRIBUTE' | 'WITHDRAW') {
    const { userId, meta } = context;
    const amountMinor = BigInt(input.amountMinor);
    const contributing = kind === 'CONTRIBUTE';
    return runMoneyOperation({
      scope: contributing ? 'goal.contribute' : 'goal.withdraw', request: { id, ...input }, context,
      execute: async (tx, after) => {
        await accountRepository.getOwned(userId, input.accountId, tx);
        await getOwned(userId, id, tx);
        const account = (await accountRepository.lock(tx, [input.accountId])).get(input.accountId)!;
        const goal = await lockGoal(tx, userId, id);
        const record: NewTransaction = {
          type: contributing ? 'GOAL_CONTRIBUTION' : 'GOAL_WITHDRAWAL', category: 'TRANSFERS', amountMinor, initiatorId: userId, goalId: id,
          description: contributing ? `Saved to ${goal.name}` : `Withdrawn from ${goal.name}`,
          ...(contributing ? { sourceAccountId: account.id } : { destinationAccountId: account.id }),
        };
        if (contributing) assertCanDebit(account, amountMinor, record);
        else if (goal.savedMinor < amountMinor) throw new DeclinedError('INSUFFICIENT_GOAL_FUNDS', 'The goal does not hold that much money.', record);
        else if (account.status !== 'ACTIVE') throw new DeclinedError('ACCOUNT_NOT_ACTIVE', 'The receiving account is not active.', record);

        const t = await createCompleted(tx, record);
        const [from, to] = contributing ? [accountParty(account), goalParty(goal)] : [goalParty(goal), accountParty(account)];
        await post(tx, t.id, from, to, amountMinor);
        const saved = goal.savedMinor + (contributing ? amountMinor : -amountMinor);
        const status = statusFor(saved, goal.targetMinor);
        const updated = await tx.savingsGoal.update({ where: { id }, data: { status } });
        const justCompleted = status === 'COMPLETED' && goal.status !== 'COMPLETED';
        if (justCompleted) await notify(tx, after, userId, { type: 'GOAL_REMINDER', title: 'Goal reached', body: `You reached your ${goal.name} goal.`, link: `novabank://goals/${id}` });
        await audit({ userId, action: `goal.${kind.toLowerCase()}`, entity: 'Transaction', entityId: t.id, meta }, tx);
        return { goal: presentGoal(updated), justCompleted, transactionId: t.id, reference: t.reference };
      },
    });
  },
};

export const budgetService = {
  async upsert(userId: string, category: 'SHOPPING' | 'FOOD' | 'TRAVEL' | 'BILLS' | 'ENTERTAINMENT' | 'HEALTHCARE' | 'OTHERS', limitMinor: number) {
    const data = { limitMinor: BigInt(limitMinor) };
    await db.budget.upsert({ where: { userId_category: { userId, category } }, create: { userId, category, ...data }, update: data });
    await invalidateUser(userId);
    return { category, limitMinor };
  },
  async remove(userId: string, category: 'SHOPPING' | 'FOOD' | 'TRAVEL' | 'BILLS' | 'ENTERTAINMENT' | 'HEALTHCARE' | 'OTHERS') {
    const { count } = await db.budget.deleteMany({ where: { userId, category } });
    if (count === 0) throw errors.notFound('Budget');
    await invalidateUser(userId);
  },
};
