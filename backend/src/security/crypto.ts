import { createHash, createHmac, createPublicKey, randomBytes, timingSafeEqual, verify } from 'node:crypto';
import argon2 from 'argon2';
import { env } from '../config/env';

// OWASP baseline for Argon2id: 19 MiB, 2 iterations, 1 lane.
const ARGON = { type: argon2.argon2id, memoryCost: 19_456, timeCost: 2, parallelism: 1 } as const;

export const hashSecret = (plain: string) => argon2.hash(plain, ARGON);
export const verifySecret = (hash: string, plain: string) => argon2.verify(hash, plain);

let dummyHash: Promise<string> | undefined;
/** Spends the same time as a real check, so response time does not reveal which emails exist. */
export async function burnPasswordCheck(plain: string): Promise<void> {
  dummyHash ??= hashSecret(randomBytes(16).toString('hex'));
  await verifySecret(await dummyHash, plain);
}

export const sha256 = (value: string) => createHash('sha256').update(value).digest('hex');
export const newOpaqueToken = () => randomBytes(32).toString('base64url');

export const hashOtp = (challengeId: string, code: string) =>
  createHmac('sha256', env.OTP_HMAC_SECRET).update(`${challengeId}:${code}`).digest('hex');

export const safeEqual = (a: string, b: string) => {
  const [x, y] = [Buffer.from(a), Buffer.from(b)];
  return x.length === y.length && timingSafeEqual(x, y);
};

// DER header that turns a raw 65-byte P-256 point (CryptoKit x963Representation) into SPKI.
const P256_SPKI_PREFIX = Buffer.from('3059301306072a8648ce3d020106082a8648ce3d030107034200', 'hex');

function p256Key(x963Base64: string) {
  const raw = Buffer.from(x963Base64, 'base64');
  if (raw.length !== 65 || raw[0] !== 4) throw new Error('Not an uncompressed P-256 point');
  return createPublicKey({ key: Buffer.concat([P256_SPKI_PREFIX, raw]), format: 'der', type: 'spki' });
}

export function isValidP256PublicKey(x963Base64: string): boolean {
  try {
    p256Key(x963Base64);
    return true;
  } catch {
    return false;
  }
}

export function verifyDeviceSignature(publicKey: string, message: string, signatureBase64: string): boolean {
  try {
    return verify('sha256', Buffer.from(message), p256Key(publicKey), Buffer.from(signatureBase64, 'base64'));
  } catch {
    return false;
  }
}
