import type { CategoryFlow } from '../../src/services/analytics.service';
import { localInsights, parseSearch } from '../../src/services/insight.service';
import { closeAll } from '../helpers';

afterAll(closeAll);
const now = new Date('2026-12-22T10:00:00Z');
const row = (month: string, category: CategoryFlow['category'], total: number, flow: CategoryFlow['flow'] = 'EXPENSE'): CategoryFlow => ({ month, category, total, flow, count: 2 });

describe('natural-language search', () => {
  it('understands category, amount and period', () => {
    expect(parseSearch('food over ₹1,500 last month', now)).toMatchObject({
      category: 'FOOD', minMinor: 150000n, from: new Date('2026-10-31T18:30:00Z'), to: new Date('2026-11-30T18:30:00Z'),
    });
  });
  it('understands direction and decimals', () => {
    expect(parseSearch('money received under 99.5', now)).toMatchObject({ direction: 'CREDIT', maxMinor: 9950n });
    expect(parseSearch('what did I spend yesterday', now)).toMatchObject({ direction: 'DEBIT', from: new Date('2026-12-20T18:30:00Z'), to: new Date('2026-12-21T18:30:00Z') });
  });
  it('reads a month name as its most recent occurrence', () => {
    expect(parseSearch('travel in march', now).from).toEqual(new Date('2026-02-28T18:30:00Z'));
    expect(parseSearch('travel in march', new Date('2026-02-10T00:00:00Z')).from).toEqual(new Date('2025-02-28T18:30:00Z'));
  });
  it('keeps unknown words as free text', () => expect(parseSearch('show me streambox payments this week', now).search).toBe('streambox'));
});

describe('local insights', () => {
  it('flags unusual spending, budgets and savings', () => {
    const rows = [
      ...['2026-09', '2026-10', '2026-11'].map((m) => row(m, 'FOOD', 100000)), row('2026-12', 'FOOD', 200000), row('2026-12', 'TRAVEL', 50000), row('2026-12', 'SALARY', 1000000, 'INCOME'),
    ];
    const insights = localInsights(rows, '2026-12', { FOOD: 150000 });
    expect(insights.map((i) => i.kind)).toEqual(['SUMMARY', 'PATTERN', 'UNUSUAL', 'BUDGET', 'SAVINGS']);
    expect(insights.find((i) => i.kind === 'BUDGET')?.title).toBe('Over your Food budget');
    expect(insights.at(-1)?.title).toBe('You kept 75% of your income');
  });
  it('says so when there is nothing to analyse', () => expect(localInsights([], '2026-12', {})).toHaveLength(1));
  it('reports overspending', () => expect(localInsights([row('2026-12', 'FOOD', 300), row('2026-12', 'SALARY', 200, 'INCOME')], '2026-12', {}).at(-1)?.title).toBe('You spent more than you earned'));
});
