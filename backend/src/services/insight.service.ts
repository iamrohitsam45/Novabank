import { Category } from '@prisma/client';
import { z } from 'zod';
import { db } from '../config/db';
import { env } from '../config/env';
import { logger } from '../config/logger';
import { transactionRepository, type TransactionFilter } from '../repositories/transaction.repository';
import { formatInr } from '../utils/money';
import { addMonths, monthKey, monthRange, startOfDay } from '../utils/time';
import { analyticsService, monthlyFlows, percent, type CategoryFlow } from './analytics.service';
import { cached } from './cache.service';
import { presentTransaction } from './presenters';

export interface Insight {
  kind: 'SUMMARY' | 'PATTERN' | 'BUDGET' | 'SAVINGS' | 'UNUSUAL';
  title: string;
  detail: string;
  category: Category | null;
}

const label = (c: string) => c[0] + c.slice(1).toLowerCase();

/** Pure rules over monthly category totals. Always available, always explainable. */
export function localInsights(rows: CategoryFlow[], month: string, budgetLimits: Partial<Record<Category, number>>): Insight[] {
  const expenses = rows.filter((r) => r.flow === 'EXPENSE');
  const current = expenses.filter((r) => r.month === month).sort((a, b) => b.total - a.total);
  const total = (m: string, flow: CategoryFlow['flow']) => rows.filter((r) => r.month === m && r.flow === flow).reduce((s, r) => s + r.total, 0);
  const spent = total(month, 'EXPENSE');
  const income = total(month, 'INCOME');
  const previous = total(addMonths(month, -1), 'EXPENSE');
  if (spent === 0) return [{ kind: 'SUMMARY', title: 'No spending yet', detail: 'Insights appear here after your first payments this month.', category: null }];

  const change = previous > 0 ? percent(spent - previous, previous) : null;
  const insights: Insight[] = [{
    kind: 'SUMMARY', title: `${formatInr(spent)} spent this month`, category: null,
    detail: change === null ? 'There is no earlier month to compare with yet.' : `That is ${Math.abs(change)}% ${change >= 0 ? 'more' : 'less'} than all of last month.`,
  }];
  const top = current[0]!;
  insights.push({
    kind: 'PATTERN', title: `${label(top.category)} is your biggest category`, category: top.category,
    detail: `${formatInr(top.total)} across ${top.count} payments, ${percent(top.total, spent)}% of your spending.`,
  });

  for (const row of current) {
    const history = [1, 2, 3].map((n) => expenses.find((r) => r.month === addMonths(month, -n) && r.category === row.category)?.total ?? 0);
    const average = Math.round(history.reduce((a, b) => a + b, 0) / 3);
    if (history.every((h) => h > 0) && row.total > average * 1.5) {
      insights.push({
        kind: 'UNUSUAL', title: `${label(row.category)} is higher than usual`, category: row.category,
        detail: `${formatInr(row.total)} so far, against a three-month average of ${formatInr(average)}.`,
      });
    }
    const limit = budgetLimits[row.category];
    if (limit !== undefined && row.total >= limit * 0.8) {
      insights.push({
        kind: 'BUDGET', title: row.total > limit ? `Over your ${label(row.category)} budget` : `Close to your ${label(row.category)} budget`, category: row.category,
        detail: `You have used ${percent(row.total, limit)}% of ${formatInr(limit)}.`,
      });
    } else if (limit === undefined && row === top && average > 0) {
      insights.push({
        kind: 'BUDGET', title: `Consider a ${label(row.category)} budget`, category: row.category, detail: `Your three-month average is ${formatInr(average)}. That could be a starting limit.`,
      });
    }
  }
  if (income > 0) {
    const kept = income - spent;
    insights.push({
      kind: 'SAVINGS', category: null, title: kept >= 0 ? `You kept ${percent(kept, income)}% of your income` : 'You spent more than you earned',
      detail: kept >= 0 ? `${formatInr(kept)} is left over this month and could go to a savings goal.` : `Spending is ${formatInr(-kept)} above income this month.`,
    });
  }
  return insights;
}

const aiReply = z.object({ content: z.array(z.object({ type: z.string(), text: z.string().optional() })) });

/**
 * Optional narrative summary. Only month labels, category names and totals leave the server:
 * no names, account identifiers, merchants, remarks or transaction rows.
 */
async function aiNarrative(rows: CategoryFlow[], month: string): Promise<string | null> {
  if (!env.AI_API_KEY) return null;
  const data = rows.map(({ month: m, category, flow, total }) => ({ month: m, category, flow, totalInr: Math.round(total / 100) }));
  try {
    const response = await fetch('https://api.anthropic.com/v1/messages', {
      method: 'POST', signal: AbortSignal.timeout(8_000),
      headers: { 'content-type': 'application/json', 'x-api-key': env.AI_API_KEY, 'anthropic-version': '2023-06-01' },
      body: JSON.stringify({
        model: env.AI_MODEL, max_tokens: 300,
        system: 'You summarise simulated household spending. Use only the totals given. Two or three plain sentences. No investment, credit or tax advice.',
        messages: [{ role: 'user', content: `Current month: ${month}. Monthly totals in INR: ${JSON.stringify(data)}` }],
      }),
    });
    if (!response.ok) throw new Error(`AI provider returned ${response.status}`);
    const reply = aiReply.parse(await response.json());
    return reply.content.find((c) => c.type === 'text')?.text?.trim() ?? null;
  } catch (error) {
    logger.warn({ err: (error as Error).message }, 'AI insights unavailable, using local insights');
    return null;
  }
}

const KEYWORDS: Record<Category, string[]> = {
  SHOPPING: ['shopping', 'clothes', 'shop'], FOOD: ['food', 'restaurant', 'restaurants', 'groceries', 'grocery', 'dining', 'eating'],
  TRAVEL: ['travel', 'cab', 'cabs', 'taxi', 'flight', 'flights', 'fuel', 'train'], BILLS: ['bill', 'bills', 'electricity', 'recharge', 'internet'],
  ENTERTAINMENT: ['entertainment', 'movie', 'movies', 'streaming', 'games'], HEALTHCARE: ['healthcare', 'health', 'medical', 'pharmacy', 'doctor'],
  SALARY: ['salary', 'paycheck'], TRANSFERS: ['transfer', 'transfers'], OTHERS: [],
};
const MONTHS = ['january', 'february', 'march', 'april', 'may', 'june', 'july', 'august', 'september', 'october', 'november', 'december'];
const FILLER = new Set(('show me my all the a an of on in at for from to and with i did have was were what how much many transactions transaction payments payment '
  + 'spent spend spending money paid pay received receive income credits debits last this month week today yesterday over under above below more less than between rs inr rupees').split(' '));

/** "food over 500 last month" -> a structured filter. Deterministic, so the query never leaves the server. */
export function parseSearch(query: string, now = new Date()): TransactionFilter {
  const text = query.toLowerCase().replace(/[₹,]/g, '');
  const words: string[] = text.match(/[\p{L}\p{N}.-]+/gu) ?? [];
  const filter: TransactionFilter = {};
  const used = new Set<string>();

  for (const [category, keys] of Object.entries(KEYWORDS) as [Category, string[]][]) {
    const hit = words.find((w) => keys.includes(w));
    if (hit && !filter.category) {
      filter.category = category;
      used.add(hit);
    }
  }
  const rupees = (pattern: RegExp) => {
    const match = pattern.exec(text);
    if (!match?.[1]) return undefined;
    used.add(match[1]);
    const [whole, fraction = ''] = match[1].split('.');
    return BigInt(whole!) * 100n + BigInt(fraction.padEnd(2, '0').slice(0, 2));
  };
  filter.minMinor = rupees(/(?:over|above|more than|at least)\s+(?:rs\.?|inr)?\s*(\d{1,9}(?:\.\d+)?)/);
  filter.maxMinor = rupees(/(?:under|below|less than|at most)\s+(?:rs\.?|inr)?\s*(\d{1,9}(?:\.\d+)?)/);
  if (/\b(received|receive|income|credits?|salary)\b/.test(text)) filter.direction = 'CREDIT';
  else if (/\b(spent|spend|spending|paid|debits?)\b/.test(text)) filter.direction = 'DEBIT';

  const setRange = (range: { from: Date; to: Date }) => Object.assign(filter, range);
  const today = startOfDay(now);
  const DAY = 86_400_000;
  if (text.includes('last month')) setRange(monthRange(addMonths(monthKey(now), -1)));
  else if (text.includes('this month')) setRange(monthRange(monthKey(now)));
  else if (text.includes('today')) setRange({ from: today, to: new Date(today.getTime() + DAY) });
  else if (text.includes('yesterday')) setRange({ from: new Date(today.getTime() - DAY), to: today });
  else if (text.includes('week')) setRange({ from: new Date(today.getTime() - 6 * DAY), to: new Date(today.getTime() + DAY) });
  else {
    const index = MONTHS.findIndex((m) => words.includes(m));
    if (index >= 0) {
      used.add(MONTHS[index]!);
      const [year, month] = monthKey(now).split('-').map(Number) as [number, number];
      setRange(monthRange(`${index + 1 > month ? year - 1 : year}-${String(index + 1).padStart(2, '0')}`));
    }
  }
  const rest = words.filter((w) => !used.has(w) && !FILLER.has(w));
  if (rest.length > 0) filter.search = rest.join(' ');
  return filter;
}

export const insightService = {
  get: (userId: string) =>
    cached(userId, `insights:${monthKey()}`, 600, async () => {
      const month = monthKey();
      const [rows, { budgets }, profile] = await Promise.all([
        monthlyFlows(userId, addMonths(month, -3), month), analyticsService.overview(userId, month), db.userProfile.findUniqueOrThrow({ where: { userId } }),
      ]);
      const limits = Object.fromEntries(budgets.map((b) => [b.category, b.limitMinor])) as Partial<Record<Category, number>>;
      const narrative = profile.aiInsightsEnabled ? await aiNarrative(rows, month) : null;
      return { source: narrative ? 'AI' : 'LOCAL', narrative, insights: localInsights(rows, month, limits) };
    }),

  async search(userId: string, query: string) {
    const filter = parseSearch(query);
    const { items } = await transactionRepository.list(userId, filter, 50);
    return {
      interpretation: {
        category: filter.category ?? null, direction: filter.direction ?? null, from: filter.from ?? null, to: filter.to ?? null, text: filter.search ?? null,
        minMinor: filter.minMinor === undefined ? null : Number(filter.minMinor), maxMinor: filter.maxMinor === undefined ? null : Number(filter.maxMinor),
      },
      items: items.map((t) => presentTransaction(t, userId)),
    };
  },
};
