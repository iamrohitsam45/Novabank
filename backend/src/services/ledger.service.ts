import type { Category, TransactionType } from '@prisma/client';
import type { Tx } from '../config/db';
import { newReference } from '../utils/identifiers';

export type SystemAccount = 'SYS_FUNDING' | 'SYS_BILLERS' | 'SYS_MERCHANTS';

/** Any place money can sit. Bank accounts and goals are liabilities: a CREDIT increases them. */
export type Party =
  | { kind: 'account'; id: string; ledgerAccountId: string }
  | { kind: 'goal'; id: string; ledgerAccountId: string }
  | { kind: 'system'; code: SystemAccount };

const systemIds = new Map<SystemAccount, string>();

async function ledgerIdOf(tx: Tx, party: Party): Promise<string> {
  if (party.kind !== 'system') return party.ledgerAccountId;
  const cached = systemIds.get(party.code);
  if (cached) return cached;
  const { id } = await tx.ledgerAccount.findUniqueOrThrow({ where: { code: party.code }, select: { id: true } });
  systemIds.set(party.code, id);
  return id;
}

async function project(tx: Tx, party: Party, delta: bigint, fundsHeld: boolean): Promise<void> {
  if (party.kind === 'account') {
    await tx.bankAccount.update({
      where: { id: party.id },
      data: { ledgerMinor: { increment: delta }, availableMinor: { increment: fundsHeld ? 0n : delta } },
    });
  } else if (party.kind === 'goal') {
    await tx.savingsGoal.update({ where: { id: party.id }, data: { savedMinor: { increment: delta } } });
  }
}

/**
 * The only function that moves money: writes one DEBIT and one CREDIT and updates the balance
 * projections. The caller must hold row locks on every bank account and goal involved.
 */
export async function post(
  tx: Tx, transactionId: string, from: Party, to: Party, amountMinor: bigint,
  options: { fundsAlreadyHeld?: boolean; at?: Date } = {},
): Promise<void> {
  if (amountMinor <= 0n) throw new RangeError('Ledger amounts must be positive');
  const [debitId, creditId] = [await ledgerIdOf(tx, from), await ledgerIdOf(tx, to)];
  await tx.ledgerEntry.createMany({
    data: [
      { transactionId, ledgerAccountId: debitId, direction: 'DEBIT', amountMinor, createdAt: options.at },
      { transactionId, ledgerAccountId: creditId, direction: 'CREDIT', amountMinor, createdAt: options.at },
    ],
  });
  await project(tx, from, -amountMinor, options.fundsAlreadyHeld ?? false);
  await project(tx, to, amountMinor, false);
}

export interface NewTransaction {
  type: TransactionType;
  category: Category;
  amountMinor: bigint;
  description: string;
  initiatorId: string;
  remarks?: string | null;
  counterpartyName?: string | null;
  sourceAccountId?: string;
  destinationAccountId?: string;
  goalId?: string;
  cardId?: string;
}

export const createCompleted = (tx: Tx, data: NewTransaction, at = new Date()) =>
  tx.transaction.create({ data: { ...data, reference: newReference(), status: 'COMPLETED', completedAt: at, createdAt: at } });

export interface LedgerReport {
  ok: boolean;
  unbalancedTransactions: number;
  accountMismatches: number;
  goalMismatches: number;
  holdMismatches: number;
}

/** Rebuilds every balance from ledger entries and compares it with the stored projection. */
export async function verifyLedger(client: Tx): Promise<LedgerReport> {
  const count = async (rows: Promise<{ n: bigint }[]>) => Number((await rows)[0]?.n ?? 0n);
  const report = {
    unbalancedTransactions: await count(client.$queryRaw`
      SELECT COUNT(*) AS n FROM (
        SELECT transaction_id FROM ledger_entries GROUP BY transaction_id
        HAVING SUM(CASE WHEN direction = 'CREDIT' THEN amount_minor ELSE -amount_minor END) <> 0) t`),
    accountMismatches: await count(client.$queryRaw`
      SELECT COUNT(*) AS n FROM bank_accounts a WHERE a.ledger_minor <> COALESCE((
        SELECT SUM(CASE WHEN direction = 'CREDIT' THEN amount_minor ELSE -amount_minor END)
        FROM ledger_entries e WHERE e.ledger_account_id = a.ledger_account_id), 0)`),
    goalMismatches: await count(client.$queryRaw`
      SELECT COUNT(*) AS n FROM savings_goals g WHERE g.saved_minor <> COALESCE((
        SELECT SUM(CASE WHEN direction = 'CREDIT' THEN amount_minor ELSE -amount_minor END)
        FROM ledger_entries e WHERE e.ledger_account_id = g.ledger_account_id), 0)`),
    holdMismatches: await count(client.$queryRaw`
      SELECT COUNT(*) AS n FROM bank_accounts a WHERE a.ledger_minor - a.available_minor <> COALESCE((
        SELECT SUM(amount_minor) FROM transactions t WHERE t.source_account_id = a.id AND t.status = 'PENDING'), 0)`),
  };
  return { ok: Object.values(report).every((n) => n === 0), ...report };
}
