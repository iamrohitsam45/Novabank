import type { BankAccount, Biller, Notification, SavedBiller, SavingsGoal, VirtualCard } from '@prisma/client';
import type { TransactionRow } from '../repositories/transaction.repository';
import { toMinorNumber } from '../utils/money';
import { suggestMonthlyContribution } from './goal-math';

export const presentAccount = (a: BankAccount) => ({
  id: a.id, type: a.type, nickname: a.nickname, accountNumber: a.accountNumber, status: a.status, currency: a.currency,
  availableMinor: toMinorNumber(a.availableMinor), ledgerMinor: toMinorNumber(a.ledgerMinor),
  dailyTransferLimitMinor: toMinorNumber(a.dailyTransferLimitMinor), createdAt: a.createdAt,
});

/** Direction and counterparty depend on who is looking (and on the account, for statements). */
export function presentTransaction(t: TransactionRow, userId: string, accountId?: string) {
  const isMine = (a: TransactionRow['sourceAccount']) => (a ? (accountId ? a.id === accountId : a.userId === userId) : false);
  const outgoing = isMine(t.sourceAccount);
  const incoming = isMine(t.destinationAccount);
  const direction = outgoing && incoming ? 'INTERNAL' : outgoing ? 'DEBIT' : 'CREDIT';
  const senderName = t.sourceAccount && t.sourceAccount.userId !== userId ? t.sourceAccount.user.profile?.fullName : undefined;
  return {
    id: t.id, reference: t.reference, type: t.type, status: t.status, category: t.category, direction,
    amountMinor: toMinorNumber(t.amountMinor), currency: t.currency, description: t.description, remarks: t.remarks,
    counterpartyName: senderName ?? t.counterpartyName, failureCode: t.failureCode,
    sourceAccountId: t.sourceAccount?.userId === userId ? t.sourceAccountId : null,
    destinationAccountId: t.destinationAccount?.userId === userId ? t.destinationAccountId : null,
    cardId: outgoing ? t.cardId : null, goalId: t.goalId,
    settlesAt: t.settlesAt, completedAt: t.completedAt, createdAt: t.createdAt,
  };
}

export const presentCard = (c: VirtualCard) => ({
  id: c.id, accountId: c.accountId, maskedNumber: `DEMO •••• •••• ${c.demoIdentifier.slice(-4)}`, cardholderName: c.cardholderName,
  expiryMonth: c.expiryMonth, expiryYear: c.expiryYear, status: c.status,
  perTransactionLimitMinor: toMinorNumber(c.perTransactionLimitMinor), monthlyLimitMinor: toMinorNumber(c.monthlyLimitMinor),
  onlineEnabled: c.onlineEnabled, internationalEnabled: c.internationalEnabled, createdAt: c.createdAt,
});

export const presentGoal = (g: SavingsGoal) => ({
  id: g.id, name: g.name, kind: g.kind, status: g.status, targetMinor: toMinorNumber(g.targetMinor), savedMinor: toMinorNumber(g.savedMinor),
  targetDate: g.targetDate.toISOString().slice(0, 10),
  suggestedMonthlyMinor: toMinorNumber(suggestMonthlyContribution(g.targetMinor, g.savedMinor, g.targetDate)), createdAt: g.createdAt,
});

export const presentSavedBiller = (s: SavedBiller & { biller: Biller }) => ({
  id: s.id, nickname: s.nickname, consumerNumber: s.consumerNumber, dueDay: s.dueDay,
  typicalAmountMinor: s.typicalAmountMinor === null ? null : toMinorNumber(s.typicalAmountMinor), biller: s.biller,
});

export const presentNotification = (n: Notification) => ({
  id: n.id, type: n.type, title: n.title, body: n.body, link: n.link, isRead: n.readAt !== null, createdAt: n.createdAt,
});
