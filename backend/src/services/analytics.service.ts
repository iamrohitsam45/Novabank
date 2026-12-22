import { Category, Prisma } from '@prisma/client';
import { db } from '../config/db';
import { toMinorNumber } from '../utils/money';
import { addMonths, BANK_TIME_ZONE, monthKey, monthRange } from '../utils/time';
import { cached } from './cache.service';

/**
 * Money that truly entered or left. Transfers between own accounts and goal movements are
 * excluded: moving savings around is neither income nor spending.
 */
const flows = (userId: string, from: Date, to: Date) => Prisma.sql`
  SELECT t.created_at, t.category::text AS category, t.amount_minor, t.counterparty_name, t.id,
         CASE WHEN s.user_id = ${userId}::uuid THEN 'EXPENSE' ELSE 'INCOME' END AS flow
  FROM transactions t
  LEFT JOIN bank_accounts s ON s.id = t.source_account_id
  LEFT JOIN bank_accounts d ON d.id = t.destination_account_id
  WHERE t.status = 'COMPLETED' AND t.type NOT IN ('GOAL_CONTRIBUTION', 'GOAL_WITHDRAWAL')
    AND (s.user_id = ${userId}::uuid OR d.user_id = ${userId}::uuid)
    AND s.user_id IS DISTINCT FROM d.user_id
    AND t.created_at >= ${from} AND t.created_at < ${to}`;

/** Whole-number percentage; the ratio is display-only, so it never feeds back into money. */
export const percent = (part: number, whole: number) => (whole > 0 ? Math.round((part * 100) / whole) : 0);

export interface CategoryFlow {
  month: string;
  category: Category;
  flow: 'INCOME' | 'EXPENSE';
  total: number;
  count: number;
}

export async function monthlyFlows(userId: string, firstMonth: string, lastMonth: string): Promise<CategoryFlow[]> {
  const rows = await db.$queryRaw<{ month: string; category: Category; flow: 'INCOME' | 'EXPENSE'; total: bigint; count: bigint }[]>`
    SELECT to_char(created_at AT TIME ZONE ${BANK_TIME_ZONE}, 'YYYY-MM') AS month, category, flow, SUM(amount_minor)::bigint AS total, COUNT(*) AS count
    FROM (${flows(userId, monthRange(firstMonth).from, monthRange(lastMonth).to)}) f GROUP BY 1, 2, 3`;
  return rows.map((r) => ({ ...r, total: toMinorNumber(r.total), count: Number(r.count) }));
}

const sum = (rows: CategoryFlow[], test: (r: CategoryFlow) => boolean) => rows.filter(test).reduce((acc, r) => acc + r.total, 0);

export const analyticsService = {
  overview: (userId: string, month = monthKey()) =>
    cached(userId, `overview:${month}`, 120, async () => {
      const previous = addMonths(month, -1);
      const { from, to } = monthRange(month);
      const [rows, budgets, weeks] = await Promise.all([
        monthlyFlows(userId, previous, month),
        db.budget.findMany({ where: { userId }, orderBy: { category: 'asc' } }),
        db.$queryRaw<{ week: number; total: bigint }[]>`
          SELECT ((EXTRACT(DAY FROM created_at AT TIME ZONE ${BANK_TIME_ZONE})::int - 1) / 7 + 1) AS week, SUM(amount_minor)::bigint AS total
          FROM (${flows(userId, from, to)}) f WHERE flow = 'EXPENSE' GROUP BY 1`,
      ]);
      const incomeMinor = sum(rows, (r) => r.month === month && r.flow === 'INCOME');
      const expensesMinor = sum(rows, (r) => r.month === month && r.flow === 'EXPENSE');
      const categories = rows
        .filter((r) => r.month === month && r.flow === 'EXPENSE')
        .map((r) => ({
          category: r.category, amountMinor: r.total, transactionCount: r.count, percentage: percent(r.total, expensesMinor),
          previousMinor: sum(rows, (p) => p.month === previous && p.flow === 'EXPENSE' && p.category === r.category),
        }))
        .sort((a, b) => b.amountMinor - a.amountMinor);
      return {
        month, incomeMinor, expensesMinor, savingsPercentage: Math.max(0, percent(incomeMinor - expensesMinor, incomeMinor)),
        previousExpensesMinor: sum(rows, (r) => r.month === previous && r.flow === 'EXPENSE'),
        highestCategory: categories[0]?.category ?? null, categories,
        weekly: [1, 2, 3, 4, 5].map((week) => ({ week, amountMinor: toMinorNumber(weeks.find((w) => w.week === week)?.total ?? 0n) })),
        budgets: budgets.map((b) => {
          const limitMinor = toMinorNumber(b.limitMinor);
          const spentMinor = categories.find((c) => c.category === b.category)?.amountMinor ?? 0;
          return { category: b.category, limitMinor, spentMinor, percentage: percent(spentMinor, limitMinor) };
        }),
      };
    }),

  trend: (userId: string, months: number) =>
    cached(userId, `trend:${monthKey()}:${months}`, 120, async () => {
      const last = monthKey();
      const keys = Array.from({ length: months }, (_, i) => addMonths(last, i - months + 1));
      const rows = await monthlyFlows(userId, keys[0]!, last);
      return {
        items: keys.map((month) => ({
          month, incomeMinor: sum(rows, (r) => r.month === month && r.flow === 'INCOME'), expensesMinor: sum(rows, (r) => r.month === month && r.flow === 'EXPENSE'),
        })),
      };
    }),
};
