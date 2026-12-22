/** Whole months left including the current one; never less than 1. */
export function monthsRemaining(targetDate: Date, now = new Date()): number {
  const months = (targetDate.getUTCFullYear() - now.getUTCFullYear()) * 12 + targetDate.getUTCMonth() - now.getUTCMonth();
  return Math.max(1, months + (targetDate.getUTCDate() >= now.getUTCDate() ? 1 : 0));
}

/** Rounded up to a whole paisa, so following the suggestion always reaches the target. */
export function suggestMonthlyContribution(target: bigint, saved: bigint, targetDate: Date, now = new Date()): bigint {
  const remaining = target - saved;
  if (remaining <= 0n) return 0n;
  const months = BigInt(monthsRemaining(targetDate, now));
  return (remaining + months - 1n) / months;
}
