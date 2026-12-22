import type { OtpPurpose, User } from '@prisma/client';
import { randomUUID } from 'node:crypto';
import { db, type Tx } from '../config/db';
import { env } from '../config/env';
import { redis } from '../config/redis';
import {
  burnPasswordCheck, hashOtp, hashSecret, isValidP256PublicKey, newOpaqueToken, safeEqual, sha256, verifyDeviceSignature, verifySecret,
} from '../security/crypto';
import { STEP_UP_TTL_SECONDS, signAccessToken, signStepUpToken } from '../security/tokens';
import type { AuthContext, RequestMeta } from '../types/context';
import { AppError, errors } from '../utils/errors';
import { newOtpCode } from '../utils/identifiers';
import { daysFromNow, minutesFromNow } from '../utils/time';
import type { DeviceKey, Login, Register, ResetPassword, StepUp, VerifyOtp } from '../validators/schemas';
import { disconnectSession } from '../websocket/realtime';
import { audit } from './audit.service';
import { notifyNow } from './notification.service';

export const MAX_FAILED_LOGINS = 5;
export const MAX_FAILED_PINS = 5;
const MAX_OTP_ATTEMPTS = 5;
const LOCK_MINUTES = 15;
const OTP_MINUTES = 5;

const badCredentials = () => errors.unauthorized('INVALID_CREDENTIALS', 'The email or password is not correct.');
const badOtp = () => errors.badRequest('INVALID_OTP', 'That code is wrong or has expired.');

async function createChallenge(userId: string, purpose: OtpPurpose) {
  const id = randomUUID();
  const code = newOtpCode();
  await db.otpChallenge.updateMany({ where: { userId, purpose, consumedAt: null }, data: { consumedAt: new Date() } });
  const { expiresAt } = await db.otpChallenge.create({
    data: { id, userId, purpose, codeHash: hashOtp(id, code), expiresAt: minutesFromNow(OTP_MINUTES) },
  });
  // DEMO ONLY: no SMS or email provider is connected, so the code is returned to the app.
  return { challengeId: id, expiresAt, demoCode: env.DEMO_MODE ? code : null };
}

async function consumeChallenge(id: string, code: string, purposes: OtpPurpose[]) {
  // Count the attempt first, atomically, so parallel guesses cannot exceed the cap.
  const { count } = await db.otpChallenge.updateMany({
    where: { id, purpose: { in: purposes }, consumedAt: null, expiresAt: { gt: new Date() }, attempts: { lt: MAX_OTP_ATTEMPTS } },
    data: { attempts: { increment: 1 } },
  });
  if (count === 0) throw badOtp();
  const challenge = await db.otpChallenge.findUniqueOrThrow({ where: { id } });
  if (!safeEqual(challenge.codeHash, hashOtp(id, code))) throw badOtp();
  const used = await db.otpChallenge.updateMany({ where: { id, consumedAt: null }, data: { consumedAt: new Date() } });
  if (used.count !== 1) throw badOtp();
  return challenge;
}

async function issueRefreshToken(tx: Tx, userId: string, sessionId: string, sessionCreatedAt: Date) {
  const token = newOpaqueToken();
  const absoluteEnd = sessionCreatedAt.getTime() + env.SESSION_ABSOLUTE_TTL_DAYS * 86_400_000;
  const expiresAt = new Date(Math.min(daysFromNow(env.REFRESH_TOKEN_TTL_DAYS).getTime(), absoluteEnd));
  await tx.refreshToken.create({ data: { userId, sessionId, tokenHash: sha256(token), expiresAt } });
  return token;
}

const tokenResponse = (userId: string, sessionId: string, refreshToken: string) => ({
  accessToken: signAccessToken(userId, sessionId), refreshToken, expiresIn: env.ACCESS_TOKEN_TTL_SECONDS, sessionId,
});

async function startSession(userId: string, device: Login['device'], meta: RequestMeta) {
  const tokens = await db.$transaction(async (tx) => {
    // One live session per device: signing in again replaces the old one.
    await tx.deviceSession.updateMany({ where: { userId, deviceId: device.deviceId, revokedAt: null }, data: { revokedAt: new Date() } });
    const session = await tx.deviceSession.create({ data: { userId, ...device, ipAddress: meta.ip } });
    const refreshToken = await issueRefreshToken(tx, userId, session.id, session.createdAt);
    await audit({ userId, action: 'auth.session.start', entity: 'DeviceSession', entityId: session.id, meta }, tx);
    return tokenResponse(userId, session.id, refreshToken);
  });
  await notifyNow(userId, {
    type: 'LOGIN_ALERT', title: 'New sign-in', body: `Your account was opened on ${device.deviceName}. If this was not you, end the session now.`, link: 'novabank://sessions',
  });
  const user = await db.user.findUniqueOrThrow({ where: { id: userId }, include: { profile: true } });
  return { status: 'AUTHENTICATED' as const, tokens, user: { id: user.id, email: user.email, fullName: user.profile?.fullName ?? '', hasPin: user.pinHash !== null } };
}

/** Atomic failure counter shared by password and PIN checks. */
async function registerFailure(userId: string, kind: 'login' | 'pin', meta?: RequestMeta) {
  const max = kind === 'login' ? MAX_FAILED_LOGINS : MAX_FAILED_PINS;
  const user = await db.user.update({
    where: { id: userId }, data: kind === 'login' ? { failedLoginCount: { increment: 1 } } : { failedPinCount: { increment: 1 } },
  });
  const locked = (kind === 'login' ? user.failedLoginCount : user.failedPinCount) >= max;
  if (locked) {
    await db.user.update({
      where: { id: userId },
      data: kind === 'login' ? { failedLoginCount: 0, lockedUntil: minutesFromNow(LOCK_MINUTES) } : { failedPinCount: 0, pinLockedUntil: minutesFromNow(LOCK_MINUTES) },
    });
    await notifyNow(userId, {
      type: 'SECURITY', title: kind === 'login' ? 'Account locked' : 'PIN locked', body: `Too many failed attempts. Try again in ${LOCK_MINUTES} minutes.`,
    });
  }
  await audit({ userId, action: `auth.${kind}`, outcome: 'FAILURE', metadata: { locked }, meta });
}

export async function assertPassword(userId: string, password: string, meta?: RequestMeta): Promise<User> {
  const user = await db.user.findUniqueOrThrow({ where: { id: userId } });
  if (user.lockedUntil && user.lockedUntil > new Date()) throw new AppError(423, 'ACCOUNT_LOCKED', 'Too many attempts. Please try again later.');
  if (!(await verifySecret(user.passwordHash, password))) {
    await registerFailure(userId, 'login', meta);
    throw errors.forbidden('WRONG_PASSWORD', 'The password is not correct.');
  }
  return user;
}

export async function assertPin(userId: string, pin: string, meta?: RequestMeta): Promise<void> {
  const user = await db.user.findUniqueOrThrow({ where: { id: userId } });
  if (!user.pinHash) throw errors.conflict('PIN_NOT_SET', 'Set an app PIN first.');
  if (user.pinLockedUntil && user.pinLockedUntil > new Date()) throw new AppError(423, 'PIN_LOCKED', 'Too many wrong PINs. Please try again later.');
  if (!(await verifySecret(user.pinHash, pin))) {
    await registerFailure(userId, 'pin', meta);
    throw errors.forbidden('WRONG_PIN', 'That PIN is not correct.');
  }
  if (user.failedPinCount > 0) await db.user.update({ where: { id: userId }, data: { failedPinCount: 0 } });
}

export async function revokeSessions(where: { userId: string; id?: string; exceptId?: string }): Promise<number> {
  const sessions = await db.deviceSession.findMany({
    where: { userId: where.userId, revokedAt: null, id: where.id ?? (where.exceptId ? { not: where.exceptId } : undefined) }, select: { id: true },
  });
  const ids = sessions.map((s) => s.id);
  await db.deviceSession.updateMany({ where: { id: { in: ids } }, data: { revokedAt: new Date(), pushToken: null, devicePublicKey: null } });
  ids.forEach(disconnectSession);
  return ids.length;
}

export const authService = {
  async register(input: Register, meta: RequestMeta) {
    const existing = await db.user.findUnique({ where: { email: input.email } });
    if (existing && existing.status !== 'PENDING_VERIFICATION') throw errors.conflict('EMAIL_IN_USE', 'An account with this email already exists.');
    const passwordHash = await hashSecret(input.password);
    // An unverified registration can be restarted: whoever proves the OTP owns it.
    const user = existing
      ? await db.user.update({ where: { id: existing.id }, data: { passwordHash, profile: { update: { fullName: input.fullName } } } })
      : await db.user.create({ data: { email: input.email, passwordHash, profile: { create: { fullName: input.fullName } } } });
    await audit({ userId: user.id, action: 'auth.register', meta });
    return { status: 'OTP_REQUIRED' as const, challenge: await createChallenge(user.id, 'REGISTRATION') };
  },

  async login(input: Login, meta: RequestMeta) {
    const user = await db.user.findUnique({ where: { email: input.email } });
    if (!user || user.status === 'DELETED') {
      await burnPasswordCheck(input.password);
      throw badCredentials();
    }
    if (user.lockedUntil && user.lockedUntil > new Date()) throw new AppError(423, 'ACCOUNT_LOCKED', 'Too many attempts. Please try again later.');
    if (!(await verifySecret(user.passwordHash, input.password))) {
      await registerFailure(user.id, 'login', meta);
      throw badCredentials();
    }
    if (user.failedLoginCount > 0) await db.user.update({ where: { id: user.id }, data: { failedLoginCount: 0 } });
    if (user.status === 'PENDING_VERIFICATION') return { status: 'OTP_REQUIRED' as const, challenge: await createChallenge(user.id, 'REGISTRATION') };
    const knownDevice = await db.deviceSession.findFirst({ where: { userId: user.id, deviceId: input.device.deviceId } });
    if (!knownDevice) return { status: 'OTP_REQUIRED' as const, challenge: await createChallenge(user.id, 'LOGIN') };
    return startSession(user.id, input.device, meta);
  },

  async verifyOtp(input: VerifyOtp, meta: RequestMeta) {
    const challenge = await consumeChallenge(input.challengeId, input.code, ['REGISTRATION', 'LOGIN']);
    if (challenge.purpose === 'REGISTRATION') await db.user.update({ where: { id: challenge.userId }, data: { status: 'ACTIVE' } });
    return startSession(challenge.userId, input.device, meta);
  },

  /**
   * Each refresh token works once. Presenting a used one means it was copied, so the whole
   * session is revoked and both the thief and the owner must sign in again.
   */
  async refresh(refreshToken: string, meta: RequestMeta) {
    const invalid = () => errors.unauthorized('INVALID_REFRESH_TOKEN', 'Please sign in again.');
    const row = await db.refreshToken.findUnique({ where: { tokenHash: sha256(refreshToken) }, include: { session: true, user: true } });
    if (!row || row.session.revokedAt || row.user.status !== 'ACTIVE' || row.expiresAt < new Date()) throw invalid();
    const next = await db.$transaction(async (tx) => {
      const { count } = await tx.refreshToken.updateMany({ where: { id: row.id, usedAt: null }, data: { usedAt: new Date() } });
      return count === 1 ? issueRefreshToken(tx, row.userId, row.sessionId, row.session.createdAt) : null;
    });
    if (!next) {
      await revokeSessions({ userId: row.userId, id: row.sessionId });
      await audit({ userId: row.userId, action: 'auth.refresh.reuse_detected', entity: 'DeviceSession', entityId: row.sessionId, outcome: 'FAILURE', meta });
      throw invalid();
    }
    return tokenResponse(row.userId, row.sessionId, next);
  },

  async logout({ userId, sessionId }: AuthContext, meta: RequestMeta) {
    await revokeSessions({ userId, id: sessionId });
    await audit({ userId, action: 'auth.logout', entity: 'DeviceSession', entityId: sessionId, meta });
  },

  /** Same answer whether or not the email exists. */
  async forgotPassword(email: string, meta: RequestMeta) {
    const user = await db.user.findUnique({ where: { email } });
    if (user?.status !== 'ACTIVE') {
      return { challenge: { challengeId: randomUUID(), expiresAt: minutesFromNow(OTP_MINUTES), demoCode: env.DEMO_MODE ? newOtpCode() : null } };
    }
    await audit({ userId: user.id, action: 'auth.password.forgot', meta });
    return { challenge: await createChallenge(user.id, 'PASSWORD_RESET') };
  },

  async resetPassword(input: ResetPassword, meta: RequestMeta) {
    const { userId } = await consumeChallenge(input.challengeId, input.code, ['PASSWORD_RESET']);
    await db.user.update({ where: { id: userId }, data: { passwordHash: await hashSecret(input.newPassword), failedLoginCount: 0, lockedUntil: null } });
    await revokeSessions({ userId });
    await audit({ userId, action: 'auth.password.reset', meta });
    await notifyNow(userId, { type: 'SECURITY', title: 'Password changed', body: 'Your password was reset and all devices were signed out.' });
  },

  /** Registers this device's Secure Enclave key. The PIN proves the owner is present. */
  async registerDeviceKey({ userId, sessionId }: AuthContext, input: DeviceKey, meta: RequestMeta) {
    if (!isValidP256PublicKey(input.publicKey)) throw errors.badRequest('INVALID_PUBLIC_KEY', 'The device key is not a P-256 public key.');
    await assertPin(userId, input.pin, meta);
    await db.deviceSession.update({ where: { id: sessionId }, data: { devicePublicKey: input.publicKey } });
    await audit({ userId, action: 'auth.device_key.register', entity: 'DeviceSession', entityId: sessionId, meta });
  },

  async removeDeviceKey({ userId, sessionId }: AuthContext, meta: RequestMeta) {
    await db.deviceSession.update({ where: { id: sessionId }, data: { devicePublicKey: null } });
    await audit({ userId, action: 'auth.device_key.remove', entity: 'DeviceSession', entityId: sessionId, meta });
  },

  async stepUpChallenge({ sessionId }: AuthContext) {
    const challenge = newOpaqueToken();
    await redis.set(`stepup-challenge:${sessionId}`, challenge, 'EX', 60);
    return { challenge };
  },

  /** Exchanges a PIN, or a biometric-gated Secure Enclave signature, for a single-use token. */
  async stepUp(auth: AuthContext, input: StepUp, meta: RequestMeta) {
    if (input.method === 'PIN') {
      await assertPin(auth.userId, input.pin, meta);
    } else {
      const [expected, session] = await Promise.all([
        redis.getdel(`stepup-challenge:${auth.sessionId}`),
        db.deviceSession.findUniqueOrThrow({ where: { id: auth.sessionId } }),
      ]);
      const valid = expected !== null && session.devicePublicKey !== null && safeEqual(expected, input.challenge)
        && verifyDeviceSignature(session.devicePublicKey, input.challenge, input.signature);
      if (!valid) {
        await audit({ userId: auth.userId, action: 'auth.step_up', outcome: 'FAILURE', metadata: { method: 'BIOMETRIC' }, meta });
        throw errors.forbidden('BIOMETRIC_REJECTED', 'Biometric confirmation failed. Use your PIN instead.');
      }
    }
    await audit({ userId: auth.userId, action: 'auth.step_up', metadata: { method: input.method }, meta });
    return { stepUpToken: signStepUpToken(auth.userId, auth.sessionId), expiresIn: STEP_UP_TTL_SECONDS };
  },
};
