import type { BankAccount } from '@prisma/client';
import { env } from '../config/env';
import { db, type Tx } from '../config/db';
import { accountRepository } from '../repositories/account.repository';
import { transactionRepository } from '../repositories/transaction.repository';
import type { MoneyContext } from '../types/context';
import { errors } from '../utils/errors';
import { newReference } from '../utils/identifiers';
import { formatInr } from '../utils/money';
import { startOfDay } from '../utils/time';
import type { CreateTransfer } from '../validators/schemas';
import { audit } from './audit.service';
import { invalidateUser } from './cache.service';
import { createCompleted, type NewTransaction, post } from './ledger.service';
import { DeclinedError, runMoneyOperation } from './money-operation';
import { AfterCommit, notify } from './notification.service';
import { presentTransaction } from './presenters';
import { emitToUser } from '../websocket/realtime';

export const accountParty = (a: BankAccount) => ({ kind: 'account' as const, id: a.id, ledgerAccountId: a.ledgerAccountId });

/** Shared checks for anything that takes money out of a customer account (row must be locked). */
export function assertCanDebit(source: BankAccount, amountMinor: bigint, attempt: NewTransaction): void {
  if (source.status !== 'ACTIVE') throw new DeclinedError('ACCOUNT_NOT_ACTIVE', 'The account you are paying from is not active.', attempt);
  if (source.availableMinor < amountMinor) throw new DeclinedError('INSUFFICIENT_FUNDS', 'There is not enough available balance.', attempt);
}

async function resolveDestinationId(tx: Tx, userId: string, destination: CreateTransfer['destination']): Promise<string> {
  switch (destination.kind) {
    case 'OWN_ACCOUNT':
      return (await accountRepository.getOwned(userId, destination.accountId, tx)).id;
    case 'BENEFICIARY': {
      const row = await tx.beneficiary.findFirst({ where: { id: destination.beneficiaryId, userId } });
      if (!row) throw errors.notFound('Beneficiary');
      return row.bankAccountId;
    }
    case 'ACCOUNT_NUMBER': {
      const row = await tx.bankAccount.findUnique({ where: { accountNumber: destination.accountNumber } });
      if (!row || row.status === 'CLOSED') throw errors.notFound('Account');
      return row.id;
    }
  }
}

async function sentToday(tx: Tx, sourceAccountId: string): Promise<bigint> {
  const { _sum } = await tx.transaction.aggregate({
    where: { sourceAccountId, type: 'TRANSFER', status: { in: ['PENDING', 'COMPLETED'] }, createdAt: { gte: startOfDay() }, counterpartyName: { not: null } },
    _sum: { amountMinor: true },
  });
  return _sum.amountMinor ?? 0n;
}

export const transferService = {
  create(context: MoneyContext, input: CreateTransfer) {
    const { userId, meta } = context;
    const amountMinor = BigInt(input.amountMinor);
    return runMoneyOperation({
      scope: 'transfer.create', request: input, context,
      execute: async (tx, after) => {
        await accountRepository.getOwned(userId, input.sourceAccountId, tx);
        const destinationId = await resolveDestinationId(tx, userId, input.destination);
        if (destinationId === input.sourceAccountId) throw errors.badRequest('SAME_ACCOUNT', 'Choose two different accounts.');

        const locked = await accountRepository.lock(tx, [input.sourceAccountId, destinationId]);
        const source = locked.get(input.sourceAccountId)!;
        const destination = locked.get(destinationId)!;
        const isExternal = destination.userId !== userId;
        // Only transfers to other people have a counterparty; the daily limit relies on that.
        const recipient = isExternal
          ? (await tx.userProfile.findUniqueOrThrow({ where: { userId: destination.userId } })).fullName : null;

        const record: NewTransaction = {
          type: 'TRANSFER', category: 'TRANSFERS', amountMinor, initiatorId: userId, sourceAccountId: source.id, destinationAccountId: destination.id,
          description: recipient ? `Transfer to ${recipient}` : `Transfer to ${destination.nickname}`, remarks: input.remarks, counterpartyName: recipient,
        };
        assertCanDebit(source, amountMinor, record);
        if (destination.status !== 'ACTIVE') throw new DeclinedError('RECIPIENT_NOT_ACTIVE', 'The receiving account cannot accept money.', record);
        if (isExternal && (await sentToday(tx, source.id)) + amountMinor > source.dailyTransferLimitMinor) {
          throw new DeclinedError('DAILY_LIMIT_EXCEEDED', `This is over the daily limit of ${formatInr(source.dailyTransferLimitMinor)}.`, record);
        }
        if (input.moneyRequestId) await settleMoneyRequest(tx, userId, input.moneyRequestId, destination.id, amountMinor);

        const needsHold = isExternal && amountMinor >= env.REVIEW_THRESHOLD_MINOR;
        let transactionId: string;
        if (needsHold) {
          // Reserve the money now, post to the ledger when the hold ends (see jobs/settlement).
          const pending = await tx.transaction.create({
            data: { ...record, reference: newReference(), status: 'PENDING', settlesAt: new Date(Date.now() + env.REVIEW_HOLD_SECONDS * 1000) },
          });
          await tx.bankAccount.update({ where: { id: source.id }, data: { availableMinor: { decrement: amountMinor } } });
          transactionId = pending.id;
        } else {
          const completed = await createCompleted(tx, record);
          await post(tx, completed.id, accountParty(source), accountParty(destination), amountMinor);
          transactionId = completed.id;
          await announceCompletion(tx, after, transactionId);
        }
        await audit({ userId, action: 'transfer.create', entity: 'Transaction', entityId: transactionId, metadata: { amountMinor: input.amountMinor, pending: needsHold }, meta }, tx);
        return presentTransaction(await transactionRepository.getVisible(userId, transactionId, tx), userId);
      },
    });
  },

  async get(userId: string, id: string) {
    const row = await transactionRepository.getVisible(userId, id);
    if (row.type !== 'TRANSFER') throw errors.notFound('Transfer');
    return presentTransaction(row, userId);
  },

  /** Posts every held transfer whose review window has ended. Safe to run on several instances. */
  async settleDue(now = new Date()): Promise<number> {
    let settled = 0;
    for (;;) {
      const after = new AfterCommit();
      const found = await db.$transaction(async (tx) => {
        const [due] = await tx.$queryRaw<{ id: string }[]>`
          SELECT id FROM transactions WHERE status = 'PENDING' AND settles_at <= ${now}
          ORDER BY settles_at LIMIT 1 FOR UPDATE SKIP LOCKED`;
        if (!due) return false;
        const t = await tx.transaction.findUniqueOrThrow({ where: { id: due.id } });
        const locked = await accountRepository.lock(tx, [t.sourceAccountId!, t.destinationAccountId!]);
        const source = locked.get(t.sourceAccountId!)!;
        const destination = locked.get(t.destinationAccountId!)!;
        if (destination.status === 'ACTIVE') {
          await post(tx, t.id, accountParty(source), accountParty(destination), t.amountMinor, { fundsAlreadyHeld: true });
          await tx.transaction.update({ where: { id: t.id }, data: { status: 'COMPLETED', completedAt: now } });
          await announceCompletion(tx, after, t.id);
        } else {
          await tx.bankAccount.update({ where: { id: source.id }, data: { availableMinor: { increment: t.amountMinor } } });
          await tx.transaction.update({ where: { id: t.id }, data: { status: 'FAILED', failureCode: 'RECIPIENT_NOT_ACTIVE' } });
          await notify(tx, after, source.userId, {
            type: 'PAYMENT_FAILED', title: 'Transfer returned', body: `${t.description} could not be completed. ${formatInr(t.amountMinor)} is available again.`,
            link: `novabank://transactions/${t.id}`,
          });
          after.add(() => emitToUser(source.userId, 'transaction.updated', { id: t.id }));
        }
        await audit({ userId: source.userId, action: 'transfer.settle', entity: 'Transaction', entityId: t.id }, tx);
        after.add(() => invalidateUser(source.userId));
        return true;
      });
      if (!found) return settled;
      settled += 1;
      await after.run();
    }
  },
};

async function announceCompletion(tx: Tx, after: AfterCommit, transactionId: string) {
  const t = await tx.transaction.findUniqueOrThrow({ where: { id: transactionId }, include: { sourceAccount: true, destinationAccount: true } });
  const [from, to] = [t.sourceAccount!.userId, t.destinationAccount!.userId];
  const link = `novabank://transactions/${t.id}`;
  await notify(tx, after, from, { type: 'TRANSFER_SUCCESS', title: 'Transfer complete', body: `${formatInr(t.amountMinor)}: ${t.description}.`, link });
  after.add(() => emitToUser(from, 'transaction.updated', { id: t.id }));
  if (from === to) return;
  const sender = await tx.userProfile.findUniqueOrThrow({ where: { userId: from } });
  await notify(tx, after, to, { type: 'TRANSACTION', title: 'Money received', body: `${formatInr(t.amountMinor)} from ${sender.fullName}.`, link });
  after.add(() => emitToUser(to, 'transaction.updated', { id: t.id }));
  after.add(() => invalidateUser(to));
}

async function settleMoneyRequest(tx: Tx, userId: string, id: string, destinationId: string, amountMinor: bigint) {
  // The conditional update makes "pay the same request twice" impossible even in parallel.
  const { count } = await tx.moneyRequest.updateMany({
    where: { id, payerId: userId, status: 'PENDING', accountId: destinationId, amountMinor }, data: { status: 'PAID', resolvedAt: new Date() },
  });
  if (count !== 1) throw errors.conflict('REQUEST_NOT_PAYABLE', 'This money request is no longer open or does not match the payment.');
}
