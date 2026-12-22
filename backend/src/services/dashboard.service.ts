import { db } from '../config/db';
import { accountRepository } from '../repositories/account.repository';
import { transactionRepository } from '../repositories/transaction.repository';
import { analyticsService } from './analytics.service';
import { cached } from './cache.service';
import { cardService } from './card.service';
import { presentAccount, presentTransaction } from './presenters';

export const dashboardService = {
  /** Everything the home screen needs in one round trip. */
  get: (userId: string) =>
    cached(userId, 'dashboard', 30, async () => {
      const [profile, rows, recent, overview, cards, unreadCount] = await Promise.all([
        db.userProfile.findUniqueOrThrow({ where: { userId } }), accountRepository.listOpen(userId), transactionRepository.list(userId, {}, 5),
        analyticsService.overview(userId), cardService.list(userId), db.notification.count({ where: { userId, readAt: null } }),
      ]);
      const accounts = rows.map(presentAccount);
      const total = (type?: string) => accounts.filter((a) => !type || a.type === type).reduce((s, a) => s + a.availableMinor, 0);
      return {
        fullName: profile.fullName, totalAvailableMinor: total(), savingsMinor: total('SAVINGS'), currentMinor: total('CURRENT'), accounts,
        card: cards.items[0] ?? null, recentTransactions: recent.items.map((t) => presentTransaction(t, userId)),
        incomeMinor: overview.incomeMinor, expensesMinor: overview.expensesMinor, topCategories: overview.categories.slice(0, 4), unreadCount, asOf: new Date(),
      };
    }),
};
