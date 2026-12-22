import { db } from '../config/db';
import type { RequestMeta } from '../types/context';
import { errors } from '../utils/errors';
import { formatInr, toMinorNumber } from '../utils/money';
import type { CreateBeneficiary, CreateMoneyRequest } from '../validators/schemas';
import { accountRepository } from '../repositories/account.repository';
import { audit } from './audit.service';
import { notifyNow } from './notification.service';

const withAccount = { bankAccount: { select: { accountNumber: true } } } as const;
const present = (b: { id: string; name: string; nickname: string | null; createdAt: Date; bankAccount: { accountNumber: string } }) => ({
  id: b.id, name: b.name, nickname: b.nickname, accountNumber: b.bankAccount.accountNumber, createdAt: b.createdAt,
});

export const payeeService = {
  async list(userId: string) {
    const rows = await db.beneficiary.findMany({ where: { userId }, include: withAccount, orderBy: { name: 'asc' } });
    return { items: rows.map(present) };
  },

  async create(userId: string, input: CreateBeneficiary, meta: RequestMeta) {
    const account = await db.bankAccount.findUnique({ where: { accountNumber: input.accountNumber }, include: { user: { include: { profile: true } } } });
    if (account?.status !== 'ACTIVE') throw errors.notFound('Account');
    if (account.userId === userId) throw errors.badRequest('OWN_ACCOUNT', 'You do not need to add your own account.');
    if (await db.beneficiary.findUnique({ where: { userId_bankAccountId: { userId, bankAccountId: account.id } } })) {
      throw errors.conflict('BENEFICIARY_EXISTS', 'This person is already in your list.');
    }
    const row = await db.beneficiary.create({
      data: { userId, bankAccountId: account.id, name: account.user.profile?.fullName ?? 'NovaBank customer', nickname: input.nickname }, include: withAccount,
    });
    await audit({ userId, action: 'beneficiary.create', entity: 'Beneficiary', entityId: row.id, meta });
    return present(row);
  },

  async remove(userId: string, id: string, meta: RequestMeta) {
    const { count } = await db.beneficiary.deleteMany({ where: { id, userId } });
    if (count === 0) throw errors.notFound('Beneficiary');
    await audit({ userId, action: 'beneficiary.delete', entity: 'Beneficiary', entityId: id, meta });
  },
};

export const moneyRequestService = {
  async list(userId: string) {
    const include = { requester: { select: { profile: true } }, payer: { select: { profile: true } }, account: true } as const;
    const rows = await db.moneyRequest.findMany({ where: { OR: [{ payerId: userId }, { requesterId: userId }] }, include, orderBy: { createdAt: 'desc' }, take: 50 });
    return {
      items: rows.map((r) => ({
        id: r.id, direction: r.payerId === userId ? 'INCOMING' : 'OUTGOING', status: r.status, amountMinor: toMinorNumber(r.amountMinor), note: r.note,
        counterpartyName: (r.payerId === userId ? r.requester : r.payer).profile?.fullName ?? 'NovaBank customer',
        // Only the payer needs the number, to send the money.
        accountNumber: r.payerId === userId ? r.account.accountNumber : null, createdAt: r.createdAt,
      })),
    };
  },

  async create(userId: string, input: CreateMoneyRequest) {
    const account = await accountRepository.getOwned(userId, input.accountId);
    const payer = await db.bankAccount.findUnique({ where: { accountNumber: input.payerAccountNumber } });
    if (payer?.status !== 'ACTIVE') throw errors.notFound('Account');
    if (payer.userId === userId) throw errors.badRequest('OWN_ACCOUNT', 'You cannot request money from yourself.');
    const open = await db.moneyRequest.count({ where: { requesterId: userId, payerId: payer.userId, status: 'PENDING' } });
    if (open >= 5) throw errors.business('TOO_MANY_REQUESTS', 'You already have 5 open requests with this person.');
    const row = await db.moneyRequest.create({
      data: { requesterId: userId, payerId: payer.userId, accountId: account.id, amountMinor: BigInt(input.amountMinor), note: input.note },
    });
    const me = await db.userProfile.findUniqueOrThrow({ where: { userId } });
    await notifyNow(payer.userId, { type: 'MONEY_REQUEST', title: 'Money request', body: `${me.fullName} asked you for ${formatInr(input.amountMinor)}.`, link: 'novabank://requests' });
    return { id: row.id, status: row.status };
  },

  async decline(userId: string, id: string) {
    const { count } = await db.moneyRequest.updateMany({ where: { id, payerId: userId, status: 'PENDING' }, data: { status: 'DECLINED', resolvedAt: new Date() } });
    if (count === 0) throw errors.notFound('Money request');
  },
};
