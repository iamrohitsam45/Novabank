import type { AccountType } from '@prisma/client';
import { db, type Tx } from '../config/db';
import { accountRepository } from '../repositories/account.repository';
import { transactionInclude } from '../repositories/transaction.repository';
import type { RequestMeta } from '../types/context';
import { errors } from '../utils/errors';
import { newAccountNumber } from '../utils/identifiers';
import { toMinorNumber } from '../utils/money';
import { monthRange } from '../utils/time';
import type { CreateAccount, StatementQuery, UpdateAccount } from '../validators/schemas';
import { audit } from './audit.service';
import { invalidateUser } from './cache.service';
import { createCompleted, post } from './ledger.service';
import { presentAccount, presentTransaction } from './presenters';

const MAX_OPEN_ACCOUNTS = 5;
const WELCOME_MINOR = 10_000_00n;

export async function openAccount(tx: Tx, userId: string, type: AccountType, nickname: string, accountNumber = newAccountNumber()) {
  return tx.bankAccount.create({
    data: {
      type, nickname, accountNumber, user: { connect: { id: userId } },
      ledgerAccount: { create: { code: `CUST_${accountNumber}`, kind: 'CUSTOMER_DEPOSIT', name: `Deposit ${accountNumber.slice(-4)}` } },
    },
  });
}

export const accountService = {
  list: async (userId: string) => ({ items: (await accountRepository.listOpen(userId)).map(presentAccount) }),
  get: async (userId: string, id: string) => presentAccount(await accountRepository.getOwned(userId, id)),

  async balance(userId: string, id: string) {
    const a = await accountRepository.getOwned(userId, id);
    return {
      accountId: a.id, currency: a.currency, availableMinor: toMinorNumber(a.availableMinor), ledgerMinor: toMinorNumber(a.ledgerMinor),
      heldMinor: toMinorNumber(a.ledgerMinor - a.availableMinor), asOf: new Date(),
    };
  },

  /** The first account gets simulated opening money, itself posted through the ledger. */
  async create(userId: string, input: CreateAccount, meta: RequestMeta) {
    const account = await db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT id FROM users WHERE id = ${userId}::uuid FOR NO KEY UPDATE`;
      const [open, ever] = await Promise.all([
        tx.bankAccount.count({ where: { userId, status: { not: 'CLOSED' } } }), tx.bankAccount.count({ where: { userId } }),
      ]);
      if (open >= MAX_OPEN_ACCOUNTS) throw errors.business('ACCOUNT_LIMIT', `You can have up to ${MAX_OPEN_ACCOUNTS} open accounts.`);
      const created = await openAccount(tx, userId, input.type, input.nickname);
      if (ever === 0) {
        const t = await createCompleted(tx, {
          type: 'DEPOSIT', category: 'OTHERS', amountMinor: WELCOME_MINOR, description: 'Simulated welcome deposit',
          initiatorId: userId, destinationAccountId: created.id, counterpartyName: 'NovaBank Demo',
        });
        await post(tx, t.id, { kind: 'system', code: 'SYS_FUNDING' }, { kind: 'account', id: created.id, ledgerAccountId: created.ledgerAccountId }, WELCOME_MINOR);
      }
      await audit({ userId, action: 'account.create', entity: 'BankAccount', entityId: created.id, meta }, tx);
      return tx.bankAccount.findUniqueOrThrow({ where: { id: created.id } });
    });
    await invalidateUser(userId);
    return presentAccount(account);
  },

  async update(userId: string, id: string, input: UpdateAccount, meta: RequestMeta) {
    const updated = await db.$transaction(async (tx) => {
      await accountRepository.getOwned(userId, id, tx);
      const account = (await accountRepository.lock(tx, [id])).get(id)!;
      if (account.status === 'CLOSED') throw errors.conflict('ACCOUNT_CLOSED', 'A closed account cannot be changed.');
      if (input.status === 'CLOSED' && account.ledgerMinor !== 0n) {
        throw errors.business('BALANCE_NOT_ZERO', 'Move the remaining balance out before closing this account.');
      }
      const { dailyTransferLimitMinor, ...rest } = input;
      await audit({ userId, action: 'account.update', entity: 'BankAccount', entityId: id, metadata: { ...input }, meta }, tx);
      return tx.bankAccount.update({
        where: { id }, data: { ...rest, ...(dailyTransferLimitMinor ? { dailyTransferLimitMinor: BigInt(dailyTransferLimitMinor) } : {}) },
      });
    });
    await invalidateUser(userId);
    return presentAccount(updated);
  },

  /** Confirms who will be paid before a transfer. Shows a partly masked name only. */
  async lookup(accountNumber: string) {
    const account = await db.bankAccount.findUnique({ where: { accountNumber }, include: { user: { include: { profile: true } } } });
    if (account?.status !== 'ACTIVE') throw errors.notFound('Account');
    const name = account.user.profile?.fullName ?? 'NovaBank customer';
    return { accountNumber, name: name.split(' ').map((part, i) => (i === 0 ? part : `${part[0]}.`)).join(' ') };
  },

  /** Opening and closing balances come from ledger entries, not from the stored projection. */
  async statement(userId: string, id: string, query: StatementQuery) {
    const account = await accountRepository.getOwned(userId, id);
    const range = query.month
      ? monthRange(query.month)
      : { from: new Date(`${query.from}T00:00:00+05:30`), to: new Date(new Date(`${query.to}T00:00:00+05:30`).getTime() + 86_400_000) };
    if (range.from >= range.to) throw errors.badRequest('INVALID_RANGE', 'The start date must be before the end date.');
    if (range.to.getTime() - range.from.getTime() > 367 * 86_400_000) throw errors.badRequest('RANGE_TOO_LONG', 'A statement can cover up to one year.');

    const [before] = await db.$queryRaw<{ total: bigint }[]>`
      SELECT COALESCE(SUM(CASE WHEN direction = 'CREDIT' THEN amount_minor ELSE -amount_minor END), 0)::bigint AS total
      FROM ledger_entries WHERE ledger_account_id = ${account.ledgerAccountId}::uuid AND created_at < ${range.from}`;
    const entries = await db.ledgerEntry.findMany({
      where: { ledgerAccountId: account.ledgerAccountId, createdAt: { gte: range.from, lt: range.to } },
      include: { transaction: { include: transactionInclude } }, orderBy: [{ createdAt: 'asc' }, { id: 'asc' }],
    });
    const opening = before?.total ?? 0n;
    let running = opening;
    let credits = 0n;
    let debits = 0n;
    const lines = entries.map((entry) => {
      if (entry.direction === 'CREDIT') credits += entry.amountMinor;
      else debits += entry.amountMinor;
      running += entry.direction === 'CREDIT' ? entry.amountMinor : -entry.amountMinor;
      const t = presentTransaction(entry.transaction, userId, account.id);
      return {
        transactionId: t.id, date: entry.createdAt, reference: t.reference, description: t.direction === 'CREDIT' && t.counterpartyName ? `From ${t.counterpartyName}` : t.description,
        direction: entry.direction, amountMinor: t.amountMinor, balanceMinor: toMinorNumber(running),
      };
    });
    return {
      account: presentAccount(account), from: range.from, to: range.to, openingMinor: toMinorNumber(opening), closingMinor: toMinorNumber(running),
      totalCreditsMinor: toMinorNumber(credits), totalDebitsMinor: toMinorNumber(debits), lines,
    };
  },
};
