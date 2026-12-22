import type { Notification, NotificationType } from '@prisma/client';
import { db, type Tx } from '../config/db';
import { logger } from '../config/logger';
import { emitToUser } from '../websocket/realtime';
import { errors } from '../utils/errors';
import { invalidateUser } from './cache.service';
import { presentNotification } from './presenters';
import { sendPush } from './push.service';

interface NewNotification {
  type: NotificationType;
  title: string;
  body: string;
  link?: string;
}

const preferenceFor: Partial<Record<NotificationType, 'loginAlerts' | 'transactionAlerts' | 'reminderAlerts'>> = {
  LOGIN_ALERT: 'loginAlerts',
  TRANSACTION: 'transactionAlerts',
  TRANSFER_SUCCESS: 'transactionAlerts',
  GOAL_REMINDER: 'reminderAlerts',
  BILL_REMINDER: 'reminderAlerts',
};

/** Side effects collected during a DB transaction and run only after it commits. */
export class AfterCommit {
  private readonly tasks: (() => unknown)[] = [];
  add(task: () => unknown) {
    this.tasks.push(task);
  }
  async run() {
    for (const task of this.tasks) {
      try {
        await task();
      } catch (error) {
        logger.error({ err: error as Error }, 'After-commit task failed');
      }
    }
  }
}

function deliver(n: Notification) {
  emitToUser(n.userId, 'notification.created', { id: n.id });
  void sendPush(n.userId, n).catch((error: Error) => logger.warn({ err: error.message }, 'Push failed'));
}

/** Security, failure and card alerts have no preference and are always recorded. */
export async function notify(tx: Tx, after: AfterCommit, userId: string, data: NewNotification): Promise<void> {
  const preference = preferenceFor[data.type];
  if (preference) {
    const profile = await tx.userProfile.findUnique({ where: { userId } });
    if (profile && !profile[preference]) return;
  }
  const created = await tx.notification.create({ data: { userId, ...data } });
  after.add(() => invalidateUser(userId));
  after.add(() => deliver(created));
}

export async function notifyNow(userId: string, data: NewNotification): Promise<void> {
  const after = new AfterCommit();
  await notify(db, after, userId, data);
  await after.run();
}

export const notificationService = {
  async list(userId: string, limit: number, cursor?: string, unreadOnly = false) {
    const rows = await db.notification.findMany({
      where: { userId, ...(unreadOnly ? { readAt: null } : {}) },
      orderBy: [{ createdAt: 'desc' }, { id: 'desc' }], take: limit + 1,
      ...(cursor ? { cursor: { id: cursor }, skip: 1 } : {}),
    });
    const items = rows.slice(0, limit);
    return {
      items: items.map(presentNotification),
      nextCursor: rows.length > limit ? (items.at(-1)?.id ?? null) : null,
      unreadCount: await db.notification.count({ where: { userId, readAt: null } }),
    };
  },
  async markRead(userId: string, id: string) {
    const existing = await db.notification.findFirst({ where: { id, userId } });
    if (!existing) throw errors.notFound('Notification');
    const updated = await db.notification.update({ where: { id }, data: { readAt: existing.readAt ?? new Date() } });
    await invalidateUser(userId);
    return presentNotification(updated);
  },
  async markAllRead(userId: string) {
    const { count } = await db.notification.updateMany({ where: { userId, readAt: null }, data: { readAt: new Date() } });
    await invalidateUser(userId);
    return { updated: count };
  },
};
