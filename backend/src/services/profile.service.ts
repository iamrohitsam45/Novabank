import { randomUUID } from 'node:crypto';
import { db } from '../config/db';
import { hashSecret, verifySecret } from '../security/crypto';
import type { AuthContext, RequestMeta } from '../types/context';
import { errors } from '../utils/errors';
import type { UpdateProfile } from '../validators/schemas';
import { assertPassword, revokeSessions } from './auth.service';
import { audit } from './audit.service';
import { invalidateUser } from './cache.service';
import { notifyNow } from './notification.service';

export const profileService = {
  async get(userId: string) {
    const { email, pinHash, createdAt, profile } = await db.user.findUniqueOrThrow({ where: { id: userId }, include: { profile: true } });
    const { userId: id, updatedAt: _updatedAt, ...rest } = profile!;
    return { id, email, hasPin: pinHash !== null, memberSince: createdAt, ...rest };
  },

  async update(userId: string, input: UpdateProfile, meta: RequestMeta) {
    await db.userProfile.update({ where: { userId }, data: input });
    await audit({ userId, action: 'profile.update', metadata: { fields: Object.keys(input) }, meta });
    await invalidateUser(userId);
    return profileService.get(userId);
  },

  /** Keeps this device signed in and signs out all others. */
  async changePassword({ userId, sessionId }: AuthContext, currentPassword: string, newPassword: string, meta: RequestMeta) {
    const user = await assertPassword(userId, currentPassword, meta);
    if (await verifySecret(user.passwordHash, newPassword)) throw errors.badRequest('SAME_PASSWORD', 'Choose a password you are not using now.');
    await db.user.update({ where: { id: userId }, data: { passwordHash: await hashSecret(newPassword) } });
    await revokeSessions({ userId, exceptId: sessionId });
    await audit({ userId, action: 'auth.password.change', meta });
    await notifyNow(userId, { type: 'SECURITY', title: 'Password changed', body: 'Your other devices were signed out.' });
  },

  async setPin(userId: string, password: string, pin: string, meta: RequestMeta) {
    await assertPassword(userId, password, meta);
    await db.user.update({ where: { id: userId }, data: { pinHash: await hashSecret(pin), failedPinCount: 0, pinLockedUntil: null } });
    // A new PIN invalidates every biometric enrolment made under the old one.
    await db.deviceSession.updateMany({ where: { userId }, data: { devicePublicKey: null } });
    await audit({ userId, action: 'auth.pin.set', meta });
    await notifyNow(userId, { type: 'SECURITY', title: 'App PIN changed', body: 'If this was not you, change your password now.' });
  },

  /** Removes personal data but keeps anonymous ledger rows, because the books must still balance. */
  async deleteAccount(userId: string, password: string, meta: RequestMeta) {
    await assertPassword(userId, password, meta);
    if ((await db.transaction.count({ where: { status: 'PENDING', OR: [{ initiatorId: userId }, { destinationAccount: { userId } }] } })) > 0) {
      throw errors.conflict('TRANSFERS_PENDING', 'Wait for pending transfers to finish first.');
    }
    await revokeSessions({ userId });
    const passwordHash = await hashSecret(randomUUID());
    await db.$transaction(async (tx) => {
      await tx.user.update({ where: { id: userId }, data: { email: `deleted-${userId}@deleted.invalid`, passwordHash, pinHash: null, status: 'DELETED' } });
      await tx.userProfile.update({ where: { userId }, data: { fullName: 'Former customer', phone: null, city: null } });
      await tx.bankAccount.updateMany({ where: { userId }, data: { status: 'CLOSED' } });
      await tx.virtualCard.updateMany({ where: { userId }, data: { status: 'REPLACED', cardholderName: 'FORMER CUSTOMER' } });
      await tx.beneficiary.updateMany({ where: { bankAccount: { userId } }, data: { name: 'Former customer', nickname: null } });
      await tx.beneficiary.deleteMany({ where: { userId } });
      await tx.moneyRequest.deleteMany({ where: { OR: [{ requesterId: userId }, { payerId: userId }] } });
      await tx.savedBiller.deleteMany({ where: { userId } });
      await tx.budget.deleteMany({ where: { userId } });
      await tx.notification.deleteMany({ where: { userId } });
      await tx.deviceSession.deleteMany({ where: { userId } });
      await tx.otpChallenge.deleteMany({ where: { userId } });
      await tx.idempotencyKey.deleteMany({ where: { userId } });
      await audit({ userId, action: 'profile.delete', meta }, tx);
    });
    await invalidateUser(userId);
  },
};

export const sessionService = {
  async list({ userId, sessionId }: AuthContext) {
    const rows = await db.deviceSession.findMany({ where: { userId, revokedAt: null }, orderBy: { lastSeenAt: 'desc' } });
    return { items: rows.map((s) => ({ id: s.id, deviceName: s.deviceName, lastSeenAt: s.lastSeenAt, createdAt: s.createdAt, isCurrent: s.id === sessionId })) };
  },
  async revoke({ userId }: AuthContext, id: string, meta: RequestMeta) {
    if ((await revokeSessions({ userId, id })) === 0) throw errors.notFound('Session');
    await audit({ userId, action: 'auth.session.revoke', entity: 'DeviceSession', entityId: id, meta });
  },
  revokeOthers: async ({ userId, sessionId }: AuthContext) => ({ revoked: await revokeSessions({ userId, exceptId: sessionId }) }),
  async setPushToken({ sessionId }: AuthContext, pushToken: string) {
    await db.deviceSession.update({ where: { id: sessionId }, data: { pushToken } });
  },
};
