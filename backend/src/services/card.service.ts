import type { VirtualCard } from '@prisma/client';
import { db, type Tx } from '../config/db';
import { accountRepository } from '../repositories/account.repository';
import { transactionRepository } from '../repositories/transaction.repository';
import type { MoneyContext, RequestMeta } from '../types/context';
import { errors } from '../utils/errors';
import { newDemoCardIdentifier } from '../utils/identifiers';
import { formatInr } from '../utils/money';
import { monthKey, monthRange } from '../utils/time';
import type { CardControls, CardLimits, CardPurchase } from '../validators/schemas';
import { audit } from './audit.service';
import { invalidateUser } from './cache.service';
import { createCompleted, type NewTransaction, post } from './ledger.service';
import { DeclinedError, runMoneyOperation } from './money-operation';
import { AfterCommit, notify } from './notification.service';
import { presentCard, presentTransaction } from './presenters';
import { accountParty, assertCanDebit } from './transfer.service';

async function getOwned(userId: string, id: string, client: Tx = db): Promise<VirtualCard> {
  const card = await client.virtualCard.findFirst({ where: { id, userId } });
  if (!card) throw errors.notFound('Card');
  return card;
}

const newCardData = (userId: string, accountId: string, cardholderName: string) => {
  const expiry = new Date();
  return {
    userId, accountId, cardholderName: cardholderName.toUpperCase(), demoIdentifier: newDemoCardIdentifier(),
    expiryMonth: expiry.getUTCMonth() + 1, expiryYear: expiry.getUTCFullYear() + 4,
  };
};

export async function issueCard(tx: Tx, userId: string, accountId: string) {
  const { fullName } = await tx.userProfile.findUniqueOrThrow({ where: { userId } });
  return tx.virtualCard.create({ data: newCardData(userId, accountId, fullName) });
}

async function change(userId: string, id: string, meta: RequestMeta, action: string, data: Partial<VirtualCard>, message?: { title: string; body: string }) {
  const after = new AfterCommit();
  const card = await db.$transaction(async (tx) => {
    const current = await getOwned(userId, id, tx);
    if (current.status === 'REPLACED') throw errors.conflict('CARD_REPLACED', 'This card has been replaced and cannot be changed.');
    const updated = await tx.virtualCard.update({ where: { id }, data });
    await audit({ userId, action, entity: 'VirtualCard', entityId: id, meta }, tx);
    if (message && current.status !== updated.status) await notify(tx, after, userId, { type: 'CARD_STATUS', ...message, link: `novabank://cards/${id}` });
    return updated;
  });
  after.add(() => invalidateUser(userId));
  await after.run();
  return presentCard(card);
}

export const cardService = {
  async list(userId: string) {
    const rows = await db.virtualCard.findMany({ where: { userId, status: { not: 'REPLACED' } }, orderBy: { createdAt: 'asc' } });
    return { items: rows.map(presentCard) };
  },

  async create(userId: string, accountId: string, meta: RequestMeta) {
    const account = await accountRepository.getOwned(userId, accountId);
    if (account.status !== 'ACTIVE') throw errors.business('ACCOUNT_NOT_ACTIVE', 'The linked account is not active.');
    if ((await db.virtualCard.count({ where: { userId, accountId, status: { not: 'REPLACED' } } })) > 0) {
      throw errors.conflict('CARD_EXISTS', 'This account already has a virtual card.');
    }
    const card = await issueCard(db, userId, accountId);
    await audit({ userId, action: 'card.create', entity: 'VirtualCard', entityId: card.id, meta });
    await invalidateUser(userId);
    return presentCard(card);
  },

  freeze: (userId: string, id: string, meta: RequestMeta) =>
    change(userId, id, meta, 'card.freeze', { status: 'FROZEN' }, { title: 'Card frozen', body: 'New payments with this card will be declined.' }),
  unfreeze: (userId: string, id: string, meta: RequestMeta) =>
    change(userId, id, meta, 'card.unfreeze', { status: 'ACTIVE' }, { title: 'Card active again', body: 'You can use this card for payments.' }),
  setLimits: (userId: string, id: string, input: CardLimits, meta: RequestMeta) =>
    change(userId, id, meta, 'card.limits', { perTransactionLimitMinor: BigInt(input.perTransactionLimitMinor), monthlyLimitMinor: BigInt(input.monthlyLimitMinor) }),
  setControls: (userId: string, id: string, input: CardControls, meta: RequestMeta) => change(userId, id, meta, 'card.controls', input),

  /** Issues a new identifier and permanently disables the old card. Limits and controls carry over. */
  async replace(userId: string, id: string, meta: RequestMeta) {
    const card = await db.$transaction(async (tx) => {
      const old = await getOwned(userId, id, tx);
      if (old.status === 'REPLACED') throw errors.conflict('CARD_REPLACED', 'This card has already been replaced.');
      const { perTransactionLimitMinor, monthlyLimitMinor, onlineEnabled, internationalEnabled } = old;
      const created = await tx.virtualCard.create({
        data: { ...newCardData(userId, old.accountId, old.cardholderName), perTransactionLimitMinor, monthlyLimitMinor, onlineEnabled, internationalEnabled },
      });
      const { count } = await tx.virtualCard.updateMany({ where: { id, replacedById: null }, data: { status: 'REPLACED', replacedById: created.id } });
      if (count !== 1) throw errors.conflict('CARD_REPLACED', 'This card has already been replaced.');
      await audit({ userId, action: 'card.replace', entity: 'VirtualCard', entityId: id, metadata: { newCardId: created.id }, meta }, tx);
      return created;
    });
    await invalidateUser(userId);
    return presentCard(card);
  },

  /** Simulated card payment, so freeze, limits and controls have something real to block. */
  purchase(context: MoneyContext, id: string, input: CardPurchase) {
    const { userId, meta } = context;
    const amountMinor = BigInt(input.amountMinor);
    return runMoneyOperation({
      scope: 'card.purchase', request: { id, ...input }, context,
      execute: async (tx, after) => {
        const { accountId } = await getOwned(userId, id, tx);
        // The account lock serialises purchases, which keeps the monthly limit exact. Re-read the card under it.
        const account = (await accountRepository.lock(tx, [accountId])).get(accountId)!;
        const card = await getOwned(userId, id, tx);
        const attempt: NewTransaction = {
          type: 'CARD_PURCHASE', category: input.category, amountMinor, description: input.merchant, counterpartyName: input.merchant,
          initiatorId: userId, sourceAccountId: accountId, cardId: id,
        };
        const decline = (code: string, message: string) => new DeclinedError(code, message, attempt);
        if (card.status !== 'ACTIVE') throw decline('CARD_NOT_ACTIVE', 'This card is frozen or replaced.');
        if (input.channel === 'ONLINE' && !card.onlineEnabled) throw decline('ONLINE_DISABLED', 'Online payments are turned off for this card.');
        if (input.international && !card.internationalEnabled) throw decline('INTERNATIONAL_DISABLED', 'International payments are turned off for this card.');
        if (amountMinor > card.perTransactionLimitMinor) throw decline('CARD_LIMIT_EXCEEDED', 'This is over the per-transaction limit of the card.');
        const { from } = monthRange(monthKey());
        const { _sum } = await tx.transaction.aggregate({ where: { cardId: id, status: 'COMPLETED', createdAt: { gte: from } }, _sum: { amountMinor: true } });
        if ((_sum.amountMinor ?? 0n) + amountMinor > card.monthlyLimitMinor) throw decline('CARD_LIMIT_EXCEEDED', 'This is over the monthly limit of the card.');
        assertCanDebit(account, amountMinor, attempt);

        const t = await createCompleted(tx, attempt);
        await post(tx, t.id, accountParty(account), { kind: 'system', code: 'SYS_MERCHANTS' }, amountMinor);
        await notify(tx, after, userId, { type: 'TRANSACTION', title: 'Card payment', body: `${formatInr(amountMinor)} at ${input.merchant}.`, link: `novabank://transactions/${t.id}` });
        await audit({ userId, action: 'card.purchase', entity: 'Transaction', entityId: t.id, meta }, tx);
        return presentTransaction(await transactionRepository.getVisible(userId, t.id, tx), userId);
      },
    });
  },
};
