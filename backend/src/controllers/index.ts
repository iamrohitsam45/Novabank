import type { BillerCategory } from '@prisma/client';
import { db } from '../config/db';
import { redis } from '../config/redis';
import { transactionRepository } from '../repositories/transaction.repository';
import { accountService } from '../services/account.service';
import { authService } from '../services/auth.service';
import { cardService } from '../services/card.service';
import { payeeService } from '../services/payee.service';
import { receiptPdf, statementPdf } from '../services/pdf.service';
import { presentTransaction } from '../services/presenters';
import { transferService } from '../services/transfer.service';
import { billService } from '../services/bill.service';
import { type Ctx, FileResponse, StatusResponse } from '../types/context';
import type * as v from '../validators/schemas';

/** Controllers translate HTTP into service calls. They hold no business rules. */
type Id = { id: string };

export const healthController = {
  live: () => ({ status: 'ok', uptimeSeconds: Math.round(process.uptime()) }),
  async ready() {
    const check = async (probe: Promise<unknown>) => probe.then(() => 'up' as const, () => 'down' as const);
    const [database, cache] = await Promise.all([check(db.$queryRaw`SELECT 1`), check(redis.ping())]);
    const healthy = database === 'up' && cache === 'up';
    return new StatusResponse(healthy ? 200 : 503, { status: healthy ? 'ready' : 'degraded', database, redis: cache });
  },
};

export const authController = {
  register: ({ body, meta }: Ctx<{ body: v.Register }>) => authService.register(body, meta),
  login: ({ body, meta }: Ctx<{ body: v.Login }>) => authService.login(body, meta),
  verifyOtp: ({ body, meta }: Ctx<{ body: v.VerifyOtp }>) => authService.verifyOtp(body, meta),
  refresh: ({ body, meta }: Ctx<{ body: { refreshToken: string } }>) => authService.refresh(body.refreshToken, meta),
  logout: ({ auth, meta }: Ctx) => authService.logout(auth, meta),
  forgotPassword: ({ body, meta }: Ctx<{ body: { email: string } }>) => authService.forgotPassword(body.email, meta),
  resetPassword: ({ body, meta }: Ctx<{ body: v.ResetPassword }>) => authService.resetPassword(body, meta),
  registerDeviceKey: ({ auth, body, meta }: Ctx<{ body: v.DeviceKey }>) => authService.registerDeviceKey(auth, body, meta),
  removeDeviceKey: ({ auth, meta }: Ctx) => authService.removeDeviceKey(auth, meta),
  stepUpChallenge: ({ auth }: Ctx) => authService.stepUpChallenge(auth),
  stepUp: ({ auth, body, meta }: Ctx<{ body: v.StepUp }>) => authService.stepUp(auth, body, meta),
};

export const accountController = {
  list: ({ auth }: Ctx) => accountService.list(auth.userId),
  create: ({ auth, body, meta }: Ctx<{ body: v.CreateAccount }>) => accountService.create(auth.userId, body, meta),
  get: ({ auth, params }: Ctx<{ params: Id }>) => accountService.get(auth.userId, params.id),
  update: ({ auth, params, body, meta }: Ctx<{ params: Id; body: v.UpdateAccount }>) => accountService.update(auth.userId, params.id, body, meta),
  balance: ({ auth, params }: Ctx<{ params: Id }>) => accountService.balance(auth.userId, params.id),
  lookup: ({ query }: Ctx<{ query: { accountNumber: string } }>) => accountService.lookup(query.accountNumber),
  async statement({ auth, params, query }: Ctx<{ params: Id; query: v.StatementQuery }>) {
    const statement = await accountService.statement(auth.userId, params.id, query);
    if (query.format === 'json') return statement;
    return new FileResponse('application/pdf', `novabank-statement-${query.month ?? `${query.from}-${query.to}`}.pdf`, await statementPdf(statement));
  },
};

export const transferController = {
  create: ({ money, body }: Ctx<{ body: v.CreateTransfer }>) => transferService.create(money, body),
  get: ({ auth, params }: Ctx<{ params: Id }>) => transferService.get(auth.userId, params.id),
  createBeneficiary: ({ auth, body, meta }: Ctx<{ body: v.CreateBeneficiary }>) => payeeService.create(auth.userId, body, meta),
};

export const transactionController = {
  async list({ auth, query }: Ctx<{ query: v.TransactionQuery }>) {
    const { limit, cursor, from, to, ...filter } = query;
    const page = await transactionRepository.list(auth.userId, {
      ...filter,
      from: from ? new Date(`${from}T00:00:00+05:30`) : undefined,
      to: to ? new Date(new Date(`${to}T00:00:00+05:30`).getTime() + 86_400_000) : undefined,
    }, limit, cursor);
    return { items: page.items.map((t) => presentTransaction(t, auth.userId, query.accountId)), nextCursor: page.nextCursor };
  },
  get: async ({ auth, params }: Ctx<{ params: Id }>) => presentTransaction(await transactionRepository.getVisible(auth.userId, params.id), auth.userId),
  async receipt({ auth, params, query }: Ctx<{ params: Id; query: { format: 'json' | 'pdf' } }>) {
    const t = presentTransaction(await transactionRepository.getVisible(auth.userId, params.id), auth.userId);
    if (query.format === 'pdf') return new FileResponse('application/pdf', `novabank-receipt-${t.reference}.pdf`, await receiptPdf(t));
    return { ...t, disclaimer: 'Simulated receipt. No real money was moved.' };
  },
};

export const cardController = {
  list: ({ auth }: Ctx) => cardService.list(auth.userId),
  create: ({ auth, body, meta }: Ctx<{ body: { accountId: string } }>) => cardService.create(auth.userId, body.accountId, meta),
  freeze: ({ auth, params, meta }: Ctx<{ params: Id }>) => cardService.freeze(auth.userId, params.id, meta),
  unfreeze: ({ auth, params, meta }: Ctx<{ params: Id }>) => cardService.unfreeze(auth.userId, params.id, meta),
  limits: ({ auth, params, body, meta }: Ctx<{ params: Id; body: v.CardLimits }>) => cardService.setLimits(auth.userId, params.id, body, meta),
  controls: ({ auth, params, body, meta }: Ctx<{ params: Id; body: v.CardControls }>) => cardService.setControls(auth.userId, params.id, body, meta),
  replace: ({ auth, params, meta }: Ctx<{ params: Id }>) => cardService.replace(auth.userId, params.id, meta),
  purchase: ({ money, params, body }: Ctx<{ params: Id; body: v.CardPurchase }>) => cardService.purchase(money, params.id, body),
};

export const billController = {
  billers: ({ query }: Ctx<{ query: { category?: BillerCategory } }>) => billService.billers(query.category),
  saved: ({ auth }: Ctx) => billService.saved(auth.userId),
  save: ({ auth, body }: Ctx<{ body: v.SaveBiller }>) => billService.save(auth.userId, body),
  removeSaved: ({ auth, params }: Ctx<{ params: Id }>) => billService.removeSaved(auth.userId, params.id),
  pay: ({ money, body }: Ctx<{ body: v.PayBill }>) => billService.pay(money, body),
  history: ({ auth }: Ctx) => billService.history(auth.userId),
};
