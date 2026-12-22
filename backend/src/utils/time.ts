/** The simulated bank keeps its books in IST, which has a fixed +05:30 offset (no DST). */
export const BANK_TIME_ZONE = 'Asia/Kolkata';
const OFFSET_MS = 5.5 * 60 * 60 * 1000;

const toIst = (date: Date) => new Date(date.getTime() + OFFSET_MS);

export function startOfDay(date = new Date()): Date {
  const ist = toIst(date);
  return new Date(Date.UTC(ist.getUTCFullYear(), ist.getUTCMonth(), ist.getUTCDate()) - OFFSET_MS);
}

/** "2026-12" for the bank's local month. */
export const monthKey = (date = new Date()) => toIst(date).toISOString().slice(0, 7);
export const dayKey = (date = new Date()) => toIst(date).toISOString().slice(0, 10);

export function addMonths(month: string, delta: number): string {
  const [year, m] = month.split('-').map(Number) as [number, number];
  return new Date(Date.UTC(year, m - 1 + delta, 1)).toISOString().slice(0, 7);
}

export function monthRange(month: string): { from: Date; to: Date } {
  const start = (key: string) => new Date(new Date(`${key}-01T00:00:00.000Z`).getTime() - OFFSET_MS);
  return { from: start(month), to: start(addMonths(month, 1)) };
}

export const minutesFromNow = (n: number) => new Date(Date.now() + n * 60_000);
export const daysFromNow = (n: number) => new Date(Date.now() + n * 86_400_000);
