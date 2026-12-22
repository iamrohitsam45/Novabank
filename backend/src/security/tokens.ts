import { randomUUID } from 'node:crypto';
import jwt from 'jsonwebtoken';
import { env } from '../config/env';
import { errors } from '../utils/errors';

const ISSUER = 'novabank';
export const STEP_UP_TTL_SECONDS = 120;

interface Claims {
  sub: string;
  sid: string;
  jti: string;
  exp: number;
}

function sign(audience: string, userId: string, sessionId: string, ttlSeconds: number): string {
  return jwt.sign({ sid: sessionId }, env.JWT_ACCESS_SECRET, {
    algorithm: 'HS256', issuer: ISSUER, audience, subject: userId, jwtid: randomUUID(), expiresIn: ttlSeconds,
  });
}

function verifyToken(audience: string, token: string): Claims {
  // The algorithm is pinned: a token cannot choose how it is verified.
  return jwt.verify(token, env.JWT_ACCESS_SECRET, { algorithms: ['HS256'], issuer: ISSUER, audience }) as unknown as Claims;
}

export const signAccessToken = (userId: string, sessionId: string) =>
  sign('novabank-api', userId, sessionId, env.ACCESS_TOKEN_TTL_SECONDS);

export function verifyAccessToken(token: string): Claims {
  try {
    return verifyToken('novabank-api', token);
  } catch (error) {
    if (error instanceof jwt.TokenExpiredError) throw errors.unauthorized('TOKEN_EXPIRED', 'Your session needs a refresh.');
    throw errors.unauthorized('INVALID_TOKEN');
  }
}

/** Proof of a fresh PIN or biometric check. Separate audience, so it is useless as an access token. */
export const signStepUpToken = (userId: string, sessionId: string) =>
  sign('novabank-step-up', userId, sessionId, STEP_UP_TTL_SECONDS);

export function verifyStepUpToken(token: string): Claims {
  try {
    return verifyToken('novabank-step-up', token);
  } catch {
    throw errors.forbidden('STEP_UP_REQUIRED', 'Confirm with your PIN or biometrics to continue.');
  }
}
