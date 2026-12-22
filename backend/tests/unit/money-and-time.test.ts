import { suggestMonthlyContribution, monthsRemaining } from '../../src/services/goal-math';
import { nextDueDate } from '../../src/services/bill.service';
import { isValidAccountNumber, newAccountNumber, newDemoCardIdentifier, newReference } from '../../src/utils/identifiers';
import { formatInr, formatMinor, toMinorNumber } from '../../src/utils/money';
import { addMonths, dayKey, monthKey, monthRange, startOfDay } from '../../src/utils/time';
import { closeAll } from '../helpers';

afterAll(closeAll);

describe('money', () => {
  it.each([[0, '0.00'], [5, '0.05'], [12345, '123.45'], [12345678, '1,23,456.78'], [100000000000, '1,00,00,00,000.00'], [-250050, '-2,500.50']])(
    'formats %i as %s', (minor, text) => expect(formatMinor(minor)).toBe(text));
  it('adds the currency code', () => expect(formatInr(100n)).toBe('INR 1.00'));
  it('refuses to lose precision', () => expect(() => toMinorNumber(2n ** 60n)).toThrow(RangeError));
});

describe('bank calendar (IST)', () => {
  it('starts the month at midnight in India', () => {
    expect(monthRange('2026-12')).toEqual({ from: new Date('2026-11-30T18:30:00Z'), to: new Date('2026-12-31T18:30:00Z') });
  });
  it('puts late-evening UTC in the next local day and month', () => {
    const date = new Date('2026-12-31T19:00:00Z');
    expect(monthKey(date)).toBe('2027-01');
    expect(dayKey(date)).toBe('2027-01-01');
    expect(startOfDay(date)).toEqual(new Date('2026-12-31T18:30:00Z'));
  });
  it('crosses years when adding months', () => {
    expect(addMonths('2026-12', 1)).toBe('2027-01');
    expect(addMonths('2026-01', -1)).toBe('2025-12');
  });
  it('finds the next due date', () => {
    expect(nextDueDate(10, '2026-12-05')).toBe('2026-12-10');
    expect(nextDueDate(10, '2026-12-10')).toBe('2026-12-10');
    expect(nextDueDate(10, '2026-12-11')).toBe('2027-01-10');
  });
});

describe('savings goals', () => {
  const now = new Date('2026-12-15T00:00:00Z');
  it('counts the current month', () => {
    expect(monthsRemaining(new Date('2027-02-20'), now)).toBe(3);
    expect(monthsRemaining(new Date('2026-01-01'), now)).toBe(1);
  });
  it('rounds up so the target is always reached', () => {
    const monthly = suggestMonthlyContribution(100_00n, 0n, new Date('2027-02-20'), now);
    expect(monthly).toBe(3334n);
    expect(monthly * 3n).toBeGreaterThanOrEqual(100_00n);
  });
  it('suggests nothing once the target is met', () => expect(suggestMonthlyContribution(100n, 150n, now, now)).toBe(0n));
});

describe('identifiers', () => {
  it('generates valid account numbers and catches any single-digit typo', () => {
    const number = newAccountNumber();
    expect(isValidAccountNumber(number)).toBe(true);
    for (let i = 4; i < number.length; i += 1) {
      const typo = number.slice(0, i) + ((Number(number[i]) + 1) % 10) + number.slice(i + 1);
      expect(isValidAccountNumber(typo)).toBe(false);
    }
  });
  it('makes card identifiers that cannot be mistaken for a PAN', () => expect(newDemoCardIdentifier()).toMatch(/^DEMO-[A-Z0-9]{4}-[A-Z0-9]{4}-\d{4}$/));
  it('makes unique references', () => expect(new Set(Array.from({ length: 1000 }, newReference)).size).toBe(1000));
});
