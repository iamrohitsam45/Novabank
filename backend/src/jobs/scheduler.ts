import { db } from '../config/db';
import { redis } from '../config/redis';
import { logger } from '../config/logger';
import { billService } from '../services/bill.service';
import { goalService } from '../services/goal.service';
import { notifyNow } from '../services/notification.service';
import { transferService } from '../services/transfer.service';
import { dayKey } from '../utils/time';

export async function purgeExpired(now = new Date()): Promise<void> {
  await db.idempotencyKey.deleteMany({ where: { expiresAt: { lt: now } } });
  await db.otpChallenge.deleteMany({ where: { expiresAt: { lt: new Date(now.getTime() - 86_400_000) } } });
  await db.refreshToken.deleteMany({ where: { expiresAt: { lt: now } } });
}

/** On the 1st of each month: a nudge for every goal that is still open. */
export async function sendGoalReminders(): Promise<void> {
  const users = await db.savingsGoal.findMany({ where: { status: 'ACTIVE', user: { status: 'ACTIVE' } }, distinct: ['userId'], select: { userId: true } });
  for (const { userId } of users) {
    const { items } = await goalService.list(userId);
    const open = items.filter((g) => g.status === 'ACTIVE').length;
    await notifyNow(userId, { type: 'GOAL_REMINDER', title: 'Monthly savings check-in', body: `You have ${open} open savings goal${open === 1 ? '' : 's'}. See the suggested amounts.`, link: 'novabank://goals' });
  }
}

/** Once per day across all instances. */
async function daily(): Promise<void> {
  const today = dayKey();
  if ((await redis.set(`job:daily:${today}`, '1', 'EX', 172_800, 'NX')) !== 'OK') return;
  await purgeExpired();
  await billService.sendReminders(today);
  if (today.endsWith('-01')) await sendGoalReminders();
}

export function startJobs(): () => void {
  const every = (ms: number, name: string, job: () => Promise<unknown>) => {
    let running = false;
    return setInterval(() => {
      if (running) return;
      running = true;
      job().catch((error: Error) => logger.error({ err: error.message, job: name }, 'Job failed')).finally(() => (running = false));
    }, ms);
  };
  const timers = [every(5_000, 'settle-transfers', () => transferService.settleDue()), every(600_000, 'daily', daily)];
  return () => timers.forEach(clearInterval);
}
