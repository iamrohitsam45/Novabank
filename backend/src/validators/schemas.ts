import { AccountType, BillerCategory, Category, GoalKind, TransactionStatus } from '@prisma/client';
import { z } from 'zod';
import { isValidAccountNumber } from '../utils/identifiers';
import { MAX_AMOUNT_MINOR } from '../utils/money';

/** Integer paise. JSON numbers with a fraction are rejected, not rounded. */
export const amount = z.int().positive().max(MAX_AMOUNT_MINOR);
const text = (max: number) => z.string().trim().min(1).max(max);
const email = z.string().trim().toLowerCase().pipe(z.email().max(254));
const password = z.string().min(10).max(128).regex(/\p{L}/u, 'must contain a letter').regex(/\d/, 'must contain a number');
const pin = z.string().regex(/^\d{6}$/, 'must be 6 digits');
const strongPin = pin.refine((v) => !/^(\d)\1{5}$/.test(v) && !'01234567890'.includes(v) && !'09876543210'.includes(v), 'is too easy to guess');
const otp = z.string().regex(/^\d{6}$/, 'must be 6 digits');
const accountNumber = z.string().trim().toUpperCase().refine(isValidAccountNumber, 'is not a valid NovaBank demo account number');
const isoDate = z.iso.date();
const month = z.string().regex(/^20\d{2}-(0[1-9]|1[0-2])$/, 'must look like 2026-12');
const queryBool = z.stringbool().optional();
const device = z.object({ deviceId: text(100), deviceName: text(100) });

export const idParams = z.object({ id: z.uuid() });
export const pageQuery = z.object({ limit: z.coerce.number().int().min(1).max(100).default(20), cursor: z.uuid().optional() });

export const auth = {
  register: z.object({ fullName: text(80), email, password, device }),
  login: z.object({ email, password: z.string().min(1).max(128), device }),
  verifyOtp: z.object({ challengeId: z.uuid(), code: otp, device }),
  refresh: z.object({ refreshToken: z.string().min(20).max(200) }),
  forgotPassword: z.object({ email }),
  resetPassword: z.object({ challengeId: z.uuid(), code: otp, newPassword: password }),
  stepUp: z.discriminatedUnion('method', [
    z.object({ method: z.literal('PIN'), pin }),
    z.object({ method: z.literal('BIOMETRIC'), challenge: z.string().max(200), signature: z.string().max(500) }),
  ]),
  deviceKey: z.object({ publicKey: z.string().max(200), pin }),
};
export type Register = z.output<typeof auth.register>;
export type Login = z.output<typeof auth.login>;
export type VerifyOtp = z.output<typeof auth.verifyOtp>;
export type ResetPassword = z.output<typeof auth.resetPassword>;
export type StepUp = z.output<typeof auth.stepUp>;
export type DeviceKey = z.output<typeof auth.deviceKey>;

export const accounts = {
  create: z.object({ type: z.enum(AccountType), nickname: text(40) }),
  update: z.object({ nickname: text(40).optional(), status: z.enum(['ACTIVE', 'FROZEN', 'CLOSED']).optional(), dailyTransferLimitMinor: amount.max(100_000_000).optional() })
    .refine((v) => Object.keys(v).length > 0, 'Send at least one field.'),
  statement: z.object({ month: month.optional(), from: isoDate.optional(), to: isoDate.optional(), format: z.enum(['json', 'pdf']).default('json') })
    .refine((v) => Boolean(v.month) !== Boolean(v.from && v.to), 'Send either month, or both from and to.'),
  lookup: z.object({ accountNumber }),
};
export type CreateAccount = z.output<typeof accounts.create>;
export type UpdateAccount = z.output<typeof accounts.update>;
export type StatementQuery = z.output<typeof accounts.statement>;

export const transfers = {
  create: z.object({
    sourceAccountId: z.uuid(),
    destination: z.discriminatedUnion('kind', [
      z.object({ kind: z.literal('OWN_ACCOUNT'), accountId: z.uuid() }),
      z.object({ kind: z.literal('BENEFICIARY'), beneficiaryId: z.uuid() }),
      z.object({ kind: z.literal('ACCOUNT_NUMBER'), accountNumber }),
    ]),
    amountMinor: amount,
    remarks: z.string().trim().max(140).optional(),
    moneyRequestId: z.uuid().optional(),
  }),
  beneficiary: z.object({ accountNumber, nickname: text(40).optional() }),
  moneyRequest: z.object({ payerAccountNumber: accountNumber, accountId: z.uuid(), amountMinor: amount, note: z.string().trim().max(140).optional() }),
};
export type CreateTransfer = z.output<typeof transfers.create>;
export type CreateBeneficiary = z.output<typeof transfers.beneficiary>;
export type CreateMoneyRequest = z.output<typeof transfers.moneyRequest>;

export const transactions = {
  list: pageQuery.extend({
    accountId: z.uuid().optional(), cardId: z.uuid().optional(), goalId: z.uuid().optional(),
    direction: z.enum(['CREDIT', 'DEBIT']).optional(), category: z.enum(Category).optional(), status: z.enum(TransactionStatus).optional(),
    from: isoDate.optional(), to: isoDate.optional(), search: z.string().trim().max(60).optional(),
  }),
  receipt: z.object({ format: z.enum(['json', 'pdf']).default('json') }),
};
export type TransactionQuery = z.output<typeof transactions.list>;

export const cards = {
  create: z.object({ accountId: z.uuid() }),
  limits: z.object({ perTransactionLimitMinor: amount, monthlyLimitMinor: amount })
    .refine((v) => v.perTransactionLimitMinor <= v.monthlyLimitMinor, 'The per-transaction limit cannot exceed the monthly limit.'),
  controls: z.object({ onlineEnabled: z.boolean().optional(), internationalEnabled: z.boolean().optional() }),
  purchase: z.object({
    merchant: text(60), amountMinor: amount, category: z.enum(Category).exclude(['SALARY', 'TRANSFERS']),
    channel: z.enum(['IN_STORE', 'ONLINE']), international: z.boolean().default(false),
  }),
};
export type CardLimits = z.output<typeof cards.limits>;
export type CardControls = z.output<typeof cards.controls>;
export type CardPurchase = z.output<typeof cards.purchase>;

const futureDate = isoDate.refine((v) => v > new Date().toISOString().slice(0, 10), 'must be in the future');
export const goals = {
  create: z.object({ name: text(40), kind: z.enum(GoalKind).default('OTHER'), targetMinor: amount, targetDate: futureDate }),
  update: z.object({ name: text(40).optional(), targetMinor: amount.optional(), targetDate: futureDate.optional() }),
  move: z.object({ accountId: z.uuid(), amountMinor: amount }),
};
export type CreateGoal = z.output<typeof goals.create>;
export type UpdateGoal = z.output<typeof goals.update>;
export type MoveGoalMoney = z.output<typeof goals.move>;

export const budgets = {
  params: z.object({ category: z.enum(Category).exclude(['SALARY', 'TRANSFERS']) }),
  upsert: z.object({ limitMinor: amount }),
};

const consumerNumber = z.string().trim().regex(/^[A-Za-z0-9-]{4,24}$/, 'must be 4 to 24 letters, digits or dashes');
export const bills = {
  billers: z.object({ category: z.enum(BillerCategory).optional() }),
  save: z.object({ billerId: z.uuid(), consumerNumber, nickname: text(40), dueDay: z.int().min(1).max(28).optional(), typicalAmountMinor: amount.optional() }),
  pay: z.object({ billerId: z.uuid(), consumerNumber, accountId: z.uuid(), amountMinor: amount, savedBillerId: z.uuid().optional() }),
};
export type SaveBiller = z.output<typeof bills.save>;
export type PayBill = z.output<typeof bills.pay>;

export const analytics = {
  month: z.object({ month: month.optional() }),
  trend: z.object({ months: z.coerce.number().int().min(2).max(12).default(6) }),
};
export const insights = { search: z.object({ query: text(120) }) };
export const notifications = { list: pageQuery.extend({ unreadOnly: queryBool }) };

export const profile = {
  update: z.object({
    fullName: text(80), phone: z.string().regex(/^\+?\d{8,15}$/).nullable(), city: text(60).nullable(),
    theme: z.enum(['system', 'light', 'dark']), language: z.enum(['en', 'hi']),
    loginAlerts: z.boolean(), transactionAlerts: z.boolean(), reminderAlerts: z.boolean(), hideBalances: z.boolean(), aiInsightsEnabled: z.boolean(),
  }).partial(),
  password: z.object({ currentPassword: z.string().max(128), newPassword: password }),
  pin: z.object({ password: z.string().max(128), pin: strongPin }),
  remove: z.object({ password: z.string().max(128) }),
  pushToken: z.object({ pushToken: z.string().regex(/^[0-9a-fA-F]{64,200}$/) }),
};
export type UpdateProfile = z.output<typeof profile.update>;
