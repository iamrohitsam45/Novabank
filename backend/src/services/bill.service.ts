import type { BillerCategory } from '@prisma/client';
import { db } from '../config/db';
import { accountRepository } from '../repositories/account.repository';
import { transactionInclude, transactionRepository } from '../repositories/transaction.repository';
import type { MoneyContext } from '../types/context';
import { errors } from '../utils/errors';
import { formatInr } from '../utils/money';
import { dayKey } from '../utils/time';
import type { PayBill, SaveBiller } from '../validators/schemas';
import { audit } from './audit.service';
import { createCompleted, type NewTransaction, post } from './ledger.service';
import { runMoneyOperation } from './money-operation';
import { notify, notifyNow } from './notification.service';
import { presentSavedBiller, presentTransaction } from './presenters';
import { accountParty, assertCanDebit } from './transfer.service';

/** Next due date (YYYY-MM-DD) on or after today for a day-of-month between 1 and 28. */
export function nextDueDate(dueDay: number, today = dayKey()): string {
  const [year, month, day] = today.split('-').map(Number) as [number, number, number];
  return new Date(Date.UTC(year, day <= dueDay ? month - 1 : month, dueDay)).toISOString().slice(0, 10);
}

export const billService = {
  billers: async (category?: BillerCategory) => ({ items: await db.biller.findMany({ where: { category }, orderBy: { name: 'asc' } }) }),

  async saved(userId: string) {
    const rows = await db.savedBiller.findMany({ where: { userId }, include: { biller: true }, orderBy: { nickname: 'asc' } });
    return { items: rows.map((row) => ({ ...presentSavedBiller(row), nextDueDate: row.dueDay ? nextDueDate(row.dueDay) : null })) };
  },

  async save(userId: string, input: SaveBiller) {
    if (!(await db.biller.findUnique({ where: { id: input.billerId } }))) throw errors.notFound('Biller');
    const data = {
      nickname: input.nickname, dueDay: input.dueDay ?? null, typicalAmountMinor: input.typicalAmountMinor ? BigInt(input.typicalAmountMinor) : null,
    };
    const key = { userId, billerId: input.billerId, consumerNumber: input.consumerNumber };
    const row = await db.savedBiller.upsert({ where: { userId_billerId_consumerNumber: key }, create: { ...key, ...data }, update: data, include: { biller: true } });
    return { ...presentSavedBiller(row), nextDueDate: row.dueDay ? nextDueDate(row.dueDay) : null };
  },

  async removeSaved(userId: string, id: string) {
    const { count } = await db.savedBiller.deleteMany({ where: { id, userId } });
    if (count === 0) throw errors.notFound('Saved biller');
  },

  async history(userId: string) {
    const rows = await db.billPayment.findMany({
      where: { userId }, include: { biller: true, transaction: { include: transactionInclude } }, orderBy: { createdAt: 'desc' }, take: 50,
    });
    return { items: rows.map((r) => ({ id: r.id, biller: r.biller, consumerNumber: r.consumerNumber, transaction: presentTransaction(r.transaction, userId) })) };
  },

  pay(context: MoneyContext, input: PayBill) {
    const { userId, meta } = context;
    const amountMinor = BigInt(input.amountMinor);
    return runMoneyOperation({
      scope: 'bill.pay', request: input, context,
      execute: async (tx, after) => {
        const biller = await tx.biller.findUnique({ where: { id: input.billerId } });
        if (!biller) throw errors.notFound('Biller');
        if (input.savedBillerId && !(await tx.savedBiller.findFirst({ where: { id: input.savedBillerId, userId, billerId: biller.id } }))) throw errors.notFound('Saved biller');
        await accountRepository.getOwned(userId, input.accountId, tx);
        const account = (await accountRepository.lock(tx, [input.accountId])).get(input.accountId)!;
        const record: NewTransaction = {
          type: 'BILL_PAYMENT', category: 'BILLS', amountMinor, description: biller.name, counterpartyName: biller.name,
          remarks: `Consumer ${input.consumerNumber}`, initiatorId: userId, sourceAccountId: account.id,
        };
        assertCanDebit(account, amountMinor, record);
        const t = await createCompleted(tx, record);
        await post(tx, t.id, accountParty(account), { kind: 'system', code: 'SYS_BILLERS' }, amountMinor);
        await tx.billPayment.create({
          data: { userId, billerId: biller.id, savedBillerId: input.savedBillerId, transactionId: t.id, consumerNumber: input.consumerNumber },
        });
        await notify(tx, after, userId, { type: 'TRANSACTION', title: 'Bill paid', body: `${formatInr(amountMinor)} to ${biller.name}.`, link: `novabank://transactions/${t.id}` });
        await audit({ userId, action: 'bill.pay', entity: 'Transaction', entityId: t.id, meta }, tx);
        return presentTransaction(await transactionRepository.getVisible(userId, t.id, tx), userId);
      },
    });
  },

  /** One reminder per bill, up to three days before it is due. */
  async sendReminders(today = dayKey()): Promise<number> {
    const day = new Date(today);
    const rows = await db.savedBiller.findMany({ where: { dueDay: { not: null }, user: { status: 'ACTIVE' } }, include: { biller: true } });
    let sent = 0;
    for (const row of rows) {
      const due = new Date(nextDueDate(row.dueDay!, today));
      const windowStart = new Date(due.getTime() - 3 * 86_400_000);
      if (day < windowStart) continue;
      const { count } = await db.savedBiller.updateMany({
        where: { id: row.id, OR: [{ lastRemindedOn: null }, { lastRemindedOn: { lt: windowStart } }] }, data: { lastRemindedOn: day },
      });
      if (count === 0) continue;
      await notifyNow(row.userId, { type: 'BILL_REMINDER', title: 'Bill due soon', body: `${row.nickname} is due on ${due.toISOString().slice(0, 10)}.`, link: 'novabank://bills' });
      sent += 1;
    }
    return sent;
  },
};
