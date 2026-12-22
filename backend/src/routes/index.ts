import * as c from '../controllers';
import { analyticsService } from '../services/analytics.service';
import { dashboardService } from '../services/dashboard.service';
import { budgetService, goalService } from '../services/goal.service';
import { insightService } from '../services/insight.service';
import { notificationService } from '../services/notification.service';
import { moneyRequestService, payeeService } from '../services/payee.service';
import { profileService, sessionService } from '../services/profile.service';
import * as v from '../validators/schemas';
import { route, type RouteDefinition } from './define';

const UUID = '3fa85f64-5717-4562-b3fc-2c963f66afa6';
const device = { deviceId: 'demo-iphone', deviceName: 'iPhone 16 Pro' };
const moneyErrors = {
  '422 INSUFFICIENT_FUNDS': 'Declined. The attempt is stored with status FAILED and no ledger entries.',
  '409 IDEMPOTENCY_KEY_REUSED': 'Same key, different request body.',
};

export const authRoutes: RouteDefinition[] = [
  route({
    method: 'post', path: '/auth/register', tag: 'Authentication', summary: 'Create a user and send a demo OTP', public: true, limit: 'auth', status: 201, body: v.auth.register,
    exampleBody: { fullName: 'Asha Rao', email: 'asha@example.com', password: 'DemoPass2026', device }, errors: { '409 EMAIL_IN_USE': 'A verified account has this email.' }, handler: c.authController.register,
  }),
  route({
    method: 'post', path: '/auth/login', tag: 'Authentication', summary: 'Sign in. New devices get an OTP challenge first', public: true, limit: 'auth', body: v.auth.login,
    exampleBody: { email: 'aarav@demo.novabank.app', password: 'DemoPass2026', device },
    errors: { '401 INVALID_CREDENTIALS': 'Wrong email or password.', '423 ACCOUNT_LOCKED': 'Five failures lock the account for 15 minutes.' }, handler: c.authController.login,
  }),
  route({
    method: 'post', path: '/auth/verify-otp', tag: 'Authentication', summary: 'Complete registration or a new-device sign-in', public: true, limit: 'otp', body: v.auth.verifyOtp,
    exampleBody: { challengeId: UUID, code: '123456', device }, errors: { '400 INVALID_OTP': 'Wrong, expired, already used, or five attempts made.' }, handler: c.authController.verifyOtp,
  }),
  route({
    method: 'post', path: '/auth/refresh', tag: 'Authentication', summary: 'Rotate the refresh token', public: true, limit: 'auth', body: v.auth.refresh, exampleBody: { refreshToken: '<refresh-token-from-login>' },
    errors: { '401 INVALID_REFRESH_TOKEN': 'Unknown, expired or reused. Reuse revokes the whole session.' }, handler: c.authController.refresh,
  }),
  route({ method: 'post', path: '/auth/logout', tag: 'Authentication', summary: 'End this session on the server', status: 204, handler: c.authController.logout }),
  route({
    method: 'post', path: '/auth/forgot-password', tag: 'Authentication', summary: 'Start a password reset. The answer never reveals whether the email exists', public: true, limit: 'otp',
    body: v.auth.forgotPassword, exampleBody: { email: 'aarav@demo.novabank.app' }, handler: c.authController.forgotPassword,
  }),
  route({
    method: 'post', path: '/auth/reset-password', tag: 'Authentication', summary: 'Set a new password and end all sessions', public: true, limit: 'otp', status: 204, body: v.auth.resetPassword,
    exampleBody: { challengeId: UUID, code: '123456', newPassword: 'NewDemoPass2026' }, errors: { '400 INVALID_OTP': 'Wrong or expired code.' }, handler: c.authController.resetPassword,
  }),
  route({
    method: 'put', path: '/auth/device-key', tag: 'Authentication', summary: 'Enrol the Secure Enclave public key for biometric confirmation', status: 204, body: v.auth.deviceKey,
    exampleBody: { publicKey: '<base64 x963 P-256 public key>', pin: '246810' }, errors: { '403 WRONG_PIN': 'The PIN is not correct.' }, handler: c.authController.registerDeviceKey,
  }),
  route({ method: 'delete', path: '/auth/device-key', tag: 'Authentication', summary: 'Remove biometric confirmation from this device', status: 204, handler: c.authController.removeDeviceKey }),
  route({ method: 'post', path: '/auth/step-up/challenge', tag: 'Authentication', summary: 'Get a one-minute nonce to sign with the device key', limit: 'money', handler: c.authController.stepUpChallenge }),
  route({
    method: 'post', path: '/auth/step-up', tag: 'Authentication', summary: 'Exchange a PIN or device signature for a single-use step-up token', limit: 'money', body: v.auth.stepUp, exampleBody: { method: 'PIN', pin: '246810' },
    errors: { '403 WRONG_PIN': 'Wrong PIN.', '423 PIN_LOCKED': 'Five wrong PINs lock it for 15 minutes.', '409 PIN_NOT_SET': 'Set a PIN first.' }, handler: c.authController.stepUp,
  }),
];

export const accountRoutes: RouteDefinition[] = [
  route({ method: 'get', path: '/dashboard', tag: 'Dashboard', summary: 'Balances, card, recent activity and month totals in one call', handler: ({ auth }) => dashboardService.get(auth.userId) }),
  route({ method: 'get', path: '/accounts', tag: 'Accounts', summary: 'List open accounts', handler: c.accountController.list }),
  route({
    method: 'post', path: '/accounts', tag: 'Accounts', summary: 'Open a simulated savings or current account', status: 201, body: v.accounts.create, exampleBody: { type: 'SAVINGS', nickname: 'Rainy day' },
    errors: { '422 ACCOUNT_LIMIT': 'Five open accounts at most.' }, handler: c.accountController.create,
  }),
  route({ method: 'get', path: '/accounts/lookup', tag: 'Accounts', summary: 'Validate an account number and show a masked holder name', limit: 'money', query: v.accounts.lookup, handler: c.accountController.lookup }),
  route({ method: 'get', path: '/accounts/:id', tag: 'Accounts', summary: 'Account details', params: v.idParams, handler: c.accountController.get }),
  route({
    method: 'patch', path: '/accounts/:id', tag: 'Accounts', summary: 'Rename, freeze, unfreeze or close an account, or change its daily limit', params: v.idParams, body: v.accounts.update,
    exampleBody: { nickname: 'Household' }, errors: { '422 BALANCE_NOT_ZERO': 'Only empty accounts can be closed.' }, handler: c.accountController.update,
  }),
  route({ method: 'get', path: '/accounts/:id/balance', tag: 'Accounts', summary: 'Available, ledger and held balances', params: v.idParams, handler: c.accountController.balance }),
  route({
    method: 'get', path: '/accounts/:id/statement', tag: 'Accounts', summary: 'Statement for a month or date range, as JSON or PDF', params: v.idParams, query: v.accounts.statement,
    errors: { '400 RANGE_TOO_LONG': 'At most one year.' }, handler: c.accountController.statement,
  }),
];

export const transferRoutes: RouteDefinition[] = [
  route({
    method: 'post', path: '/transfers', tag: 'Transfers', summary: 'Move money to an own account, a beneficiary or an account number', money: true, status: 201, params: undefined, body: v.transfers.create,
    exampleBody: { sourceAccountId: UUID, destination: { kind: 'BENEFICIARY', beneficiaryId: UUID }, amountMinor: 25000, remarks: 'Lunch' },
    errors: { ...moneyErrors, '422 DAILY_LIMIT_EXCEEDED': 'Over the daily limit of the source account.', '409 REQUEST_NOT_PAYABLE': 'The linked money request is closed or does not match.' }, handler: c.transferController.create,
  }),
  route({ method: 'get', path: '/transfers/:id', tag: 'Transfers', summary: 'Transfer status', params: v.idParams, handler: c.transferController.get }),
  route({ method: 'get', path: '/beneficiaries', tag: 'Transfers', summary: 'List beneficiaries', handler: ({ auth }) => payeeService.list(auth.userId) }),
  route({
    method: 'post', path: '/beneficiaries', tag: 'Transfers', summary: 'Add a beneficiary', status: 201, body: v.transfers.beneficiary, exampleBody: { accountNumber: 'NOVA1000000032', nickname: 'Diya' },
    errors: { '409 BENEFICIARY_EXISTS': 'Already saved.' }, handler: c.transferController.createBeneficiary,
  }),
  route({ method: 'delete', path: '/beneficiaries/:id', tag: 'Transfers', summary: 'Remove a beneficiary', status: 204, params: v.idParams, handler: ({ auth, params, meta }) => payeeService.remove(auth.userId, params.id, meta) }),
  route({ method: 'get', path: '/money-requests', tag: 'Transfers', summary: 'Money requests sent and received', handler: ({ auth }) => moneyRequestService.list(auth.userId) }),
  route({
    method: 'post', path: '/money-requests', tag: 'Transfers', summary: 'Ask another customer for money', status: 201, limit: 'money', body: v.transfers.moneyRequest,
    exampleBody: { payerAccountNumber: 'NOVA1000000032', accountId: UUID, amountMinor: 50000, note: 'Movie tickets' }, handler: ({ auth, body }) => moneyRequestService.create(auth.userId, body),
  }),
  route({ method: 'post', path: '/money-requests/:id/decline', tag: 'Transfers', summary: 'Decline a request. To accept it, pay it with POST /transfers', status: 204, params: v.idParams, handler: ({ auth, params }) => moneyRequestService.decline(auth.userId, params.id) }),
];

export const transactionRoutes: RouteDefinition[] = [
  route({ method: 'get', path: '/transactions', tag: 'Transactions', summary: 'Cursor-paginated history with filters and search', query: v.transactions.list, handler: c.transactionController.list }),
  route({ method: 'get', path: '/transactions/:id', tag: 'Transactions', summary: 'Transaction details', params: v.idParams, handler: c.transactionController.get }),
  route({ method: 'get', path: '/transactions/:id/receipt', tag: 'Transactions', summary: 'Receipt as JSON or PDF', params: v.idParams, query: v.transactions.receipt, handler: c.transactionController.receipt }),
];

export const cardRoutes: RouteDefinition[] = [
  route({ method: 'get', path: '/cards', tag: 'Cards', summary: 'List current virtual cards', handler: c.cardController.list }),
  route({
    method: 'post', path: '/cards', tag: 'Cards', summary: 'Create a fictional virtual card', status: 201, body: v.cards.create, exampleBody: { accountId: UUID },
    errors: { '409 CARD_EXISTS': 'One card per account.' }, handler: c.cardController.create,
  }),
  route({ method: 'patch', path: '/cards/:id/freeze', tag: 'Cards', summary: 'Freeze a card', params: v.idParams, handler: c.cardController.freeze }),
  route({ method: 'patch', path: '/cards/:id/unfreeze', tag: 'Cards', summary: 'Unfreeze a card', params: v.idParams, handler: c.cardController.unfreeze }),
  route({
    method: 'patch', path: '/cards/:id/limits', tag: 'Cards', summary: 'Set per-transaction and monthly limits', params: v.idParams, body: v.cards.limits,
    exampleBody: { perTransactionLimitMinor: 2500000, monthlyLimitMinor: 10000000 }, handler: c.cardController.limits,
  }),
  route({ method: 'patch', path: '/cards/:id/controls', tag: 'Cards', summary: 'Turn online and international payments on or off', params: v.idParams, body: v.cards.controls, exampleBody: { onlineEnabled: true, internationalEnabled: false }, handler: c.cardController.controls }),
  route({ method: 'post', path: '/cards/:id/replace', tag: 'Cards', summary: 'Replace a card', status: 201, params: v.idParams, handler: c.cardController.replace }),
  route({
    method: 'post', path: '/cards/:id/simulate-purchase', tag: 'Cards', summary: 'Simulate a card payment', money: true, status: 201, params: v.idParams, body: v.cards.purchase,
    exampleBody: { merchant: 'Demo Coffee House', amountMinor: 32000, category: 'FOOD', channel: 'IN_STORE' },
    errors: { ...moneyErrors, '422 CARD_NOT_ACTIVE': 'The card is frozen or replaced.', '422 CARD_LIMIT_EXCEEDED': 'Over a card limit.', '422 ONLINE_DISABLED': 'Online payments are off.' }, handler: c.cardController.purchase,
  }),
];

export const planningRoutes: RouteDefinition[] = [
  route({ method: 'get', path: '/analytics/overview', tag: 'Analytics', summary: 'Income, spending, categories, weeks and budgets for one month', query: v.analytics.month, handler: ({ auth, query }) => analyticsService.overview(auth.userId, query.month) }),
  route({ method: 'get', path: '/analytics/trend', tag: 'Analytics', summary: 'Income and expenses for the last 2 to 12 months', query: v.analytics.trend, handler: ({ auth, query }) => analyticsService.trend(auth.userId, query.months) }),
  route({
    method: 'put', path: '/budgets/:category', tag: 'Budgets', summary: 'Create or change the monthly budget of a category', params: v.budgets.params, body: v.budgets.upsert, exampleBody: { limitMinor: 1200000 },
    handler: ({ auth, params, body }) => budgetService.upsert(auth.userId, params.category, body.limitMinor),
  }),
  route({ method: 'delete', path: '/budgets/:category', tag: 'Budgets', summary: 'Remove a budget', status: 204, params: v.budgets.params, handler: ({ auth, params }) => budgetService.remove(auth.userId, params.category) }),
  route({ method: 'get', path: '/goals', tag: 'Savings goals', summary: 'List savings goals', handler: ({ auth }) => goalService.list(auth.userId) }),
  route({
    method: 'post', path: '/goals', tag: 'Savings goals', summary: 'Create a savings goal', status: 201, body: v.goals.create,
    exampleBody: { name: 'Goa trip', kind: 'VACATION', targetMinor: 5000000, targetDate: '2027-12-01' }, handler: ({ auth, body, meta }) => goalService.create(auth.userId, body, meta),
  }),
  route({ method: 'get', path: '/goals/:id', tag: 'Savings goals', summary: 'Goal details', params: v.idParams, handler: ({ auth, params }) => goalService.get(auth.userId, params.id) }),
  route({ method: 'patch', path: '/goals/:id', tag: 'Savings goals', summary: 'Edit a goal', params: v.idParams, body: v.goals.update, exampleBody: { targetMinor: 6000000 }, handler: ({ auth, params, body, meta }) => goalService.update(auth.userId, params.id, body, meta) }),
  route({ method: 'delete', path: '/goals/:id', tag: 'Savings goals', summary: 'Delete an empty goal', status: 204, params: v.idParams, errors: { '422 GOAL_NOT_EMPTY': 'Withdraw the money first.' }, handler: ({ auth, params, meta }) => goalService.close(auth.userId, params.id, meta) }),
  route({
    method: 'post', path: '/goals/:id/contribute', tag: 'Savings goals', summary: 'Move money from an account into a goal', money: true, status: 201, params: v.idParams, body: v.goals.move, exampleBody: { accountId: UUID, amountMinor: 100000 },
    errors: moneyErrors, handler: ({ money, params, body }) => goalService.move(money, params.id, body, 'CONTRIBUTE'),
  }),
  route({
    method: 'post', path: '/goals/:id/withdraw', tag: 'Savings goals', summary: 'Move money from a goal back to an account', money: true, status: 201, params: v.idParams, body: v.goals.move, exampleBody: { accountId: UUID, amountMinor: 50000 },
    errors: { '422 INSUFFICIENT_GOAL_FUNDS': 'The goal holds less than that.' }, handler: ({ money, params, body }) => goalService.move(money, params.id, body, 'WITHDRAW'),
  }),
  route({ method: 'get', path: '/insights', tag: 'Insights', summary: 'Spending insights. Local rules, plus an AI summary if configured and opted in', limit: 'insights', handler: ({ auth }) => insightService.get(auth.userId) }),
  route({
    method: 'post', path: '/insights/search', tag: 'Insights', summary: 'Natural-language transaction search, parsed locally', limit: 'insights', body: v.insights.search, exampleBody: { query: 'food over 300 last month' },
    handler: ({ auth, body }) => insightService.search(auth.userId, body.query),
  }),
];

export const billRoutes: RouteDefinition[] = [
  route({ method: 'get', path: '/billers', tag: 'Bill payments', summary: 'Simulated biller catalogue', query: v.bills.billers, handler: c.billController.billers }),
  route({ method: 'get', path: '/billers/saved', tag: 'Bill payments', summary: 'Saved billers with their next due date', handler: c.billController.saved }),
  route({
    method: 'post', path: '/billers/saved', tag: 'Bill payments', summary: 'Save a biller, optionally with a due day for reminders', status: 201, body: v.bills.save,
    exampleBody: { billerId: UUID, consumerNumber: 'DEMO-778812', nickname: 'Home electricity', dueDay: 10, typicalAmountMinor: 180000 }, handler: c.billController.save,
  }),
  route({ method: 'delete', path: '/billers/saved/:id', tag: 'Bill payments', summary: 'Remove a saved biller', status: 204, params: v.idParams, handler: c.billController.removeSaved }),
  route({
    method: 'post', path: '/bill-payments', tag: 'Bill payments', summary: 'Pay a simulated bill', money: true, status: 201, body: v.bills.pay,
    exampleBody: { billerId: UUID, consumerNumber: 'DEMO-778812', accountId: UUID, amountMinor: 180000 }, errors: moneyErrors, handler: c.billController.pay,
  }),
  route({ method: 'get', path: '/bill-payments', tag: 'Bill payments', summary: 'The last 50 bill payments', handler: c.billController.history }),
];

export const profileRoutes: RouteDefinition[] = [
  route({ method: 'get', path: '/notifications', tag: 'Notifications', summary: 'Notification centre', query: v.notifications.list, handler: ({ auth, query }) => notificationService.list(auth.userId, query.limit, query.cursor, query.unreadOnly) }),
  route({ method: 'post', path: '/notifications/read-all', tag: 'Notifications', summary: 'Mark everything as read', handler: ({ auth }) => notificationService.markAllRead(auth.userId) }),
  route({ method: 'patch', path: '/notifications/:id/read', tag: 'Notifications', summary: 'Mark one notification as read', params: v.idParams, handler: ({ auth, params }) => notificationService.markRead(auth.userId, params.id) }),
  route({ method: 'get', path: '/profile', tag: 'Profile', summary: 'Profile and preferences', handler: ({ auth }) => profileService.get(auth.userId) }),
  route({ method: 'patch', path: '/profile', tag: 'Profile', summary: 'Edit profile or preferences', body: v.profile.update, exampleBody: { city: 'Bengaluru', theme: 'dark' }, handler: ({ auth, body, meta }) => profileService.update(auth.userId, body, meta) }),
  route({
    method: 'post', path: '/profile/password', tag: 'Profile', summary: 'Change password and sign out other devices', status: 204, limit: 'auth', body: v.profile.password,
    exampleBody: { currentPassword: 'DemoPass2026', newPassword: 'NewDemoPass2026' }, errors: { '403 WRONG_PASSWORD': 'The current password is not correct.' },
    handler: ({ auth, body, meta }) => profileService.changePassword(auth, body.currentPassword, body.newPassword, meta),
  }),
  route({ method: 'put', path: '/profile/pin', tag: 'Profile', summary: 'Set or change the app PIN', status: 204, limit: 'auth', body: v.profile.pin, exampleBody: { password: 'DemoPass2026', pin: '246810' }, handler: ({ auth, body, meta }) => profileService.setPin(auth.userId, body.password, body.pin, meta) }),
  route({
    method: 'post', path: '/profile/delete', tag: 'Profile', summary: 'Delete the demo account and erase personal data', status: 204, limit: 'auth', body: v.profile.remove, exampleBody: { password: 'DemoPass2026' },
    errors: { '409 TRANSFERS_PENDING': 'A transfer is still being reviewed.' }, handler: ({ auth, body, meta }) => profileService.deleteAccount(auth.userId, body.password, meta),
  }),
  route({ method: 'get', path: '/sessions', tag: 'Device sessions', summary: 'List signed-in devices', handler: ({ auth }) => sessionService.list(auth) }),
  route({ method: 'post', path: '/sessions/revoke-others', tag: 'Device sessions', summary: 'Sign out every other device', handler: ({ auth }) => sessionService.revokeOthers(auth) }),
  route({ method: 'delete', path: '/sessions/:id', tag: 'Device sessions', summary: 'Sign out one device', status: 204, params: v.idParams, handler: ({ auth, params, meta }) => sessionService.revoke(auth, params.id, meta) }),
  route({ method: 'put', path: '/sessions/current/push-token', tag: 'Device sessions', summary: 'Store the APNs token of this device', status: 204, body: v.profile.pushToken, exampleBody: { pushToken: 'ab'.repeat(32) }, handler: ({ auth, body }) => sessionService.setPushToken(auth, body.pushToken) }),
];

export const healthRoutes: RouteDefinition[] = [
  route({ method: 'get', path: '/health', tag: 'Health', summary: 'Liveness: the process is running', public: true, handler: c.healthController.live }),
  route({ method: 'get', path: '/health/ready', tag: 'Health', summary: 'Readiness: PostgreSQL and Redis respond', public: true, errors: { '503': 'A dependency is down.' }, handler: c.healthController.ready }),
];

export const allRoutes = [
  ...healthRoutes, ...authRoutes, ...accountRoutes, ...transferRoutes, ...transactionRoutes, ...cardRoutes, ...planningRoutes, ...billRoutes, ...profileRoutes,
];
