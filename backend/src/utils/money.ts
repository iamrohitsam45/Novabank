/** Largest single amount the API accepts: INR 10 crore, far below Number.MAX_SAFE_INTEGER. */
export const MAX_AMOUNT_MINOR = 10_000_000_00;

/** BigInt paise -> JSON number. Refuses to lose precision instead of rounding silently. */
export function toMinorNumber(value: bigint): number {
  const n = Number(value);
  if (!Number.isSafeInteger(n)) throw new RangeError('Amount exceeds the safe integer range');
  return n;
}

/** 12345678 -> "1,23,456.78" (Indian digit grouping), using integer maths only. */
export function formatMinor(value: bigint | number): string {
  const v = BigInt(value);
  const abs = v < 0n ? -v : v;
  const rupees = (abs / 100n).toString();
  const paise = (abs % 100n).toString().padStart(2, '0');
  const last3 = rupees.slice(-3);
  const rest = rupees.slice(0, -3).replace(/\B(?=(\d{2})+(?!\d))/g, ',');
  return `${v < 0n ? '-' : ''}${rest ? `${rest},` : ''}${last3}.${paise}`;
}

export const formatInr = (value: bigint | number) => `INR ${formatMinor(value)}`;
