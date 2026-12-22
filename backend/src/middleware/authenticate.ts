import type { RequestHandler } from 'express';
import { db } from '../config/db';
import { verifyAccessToken } from '../security/tokens';
import type { AuthContext } from '../types/context';
import { errors } from '../utils/errors';

/**
 * Verifies the JWT and then the session row. The lookup is one primary-key read and is
 * what makes "sign out that device" take effect immediately instead of at token expiry.
 */
export async function authenticateToken(token: string | undefined): Promise<AuthContext> {
  if (!token) throw errors.unauthorized();
  const claims = verifyAccessToken(token);
  const session = await db.deviceSession.findUnique({
    where: { id: claims.sid },
    select: { userId: true, revokedAt: true, lastSeenAt: true, user: { select: { status: true } } },
  });
  if (!session || session.revokedAt || session.userId !== claims.sub || session.user.status !== 'ACTIVE') {
    throw errors.unauthorized('SESSION_REVOKED', 'This session has ended. Please sign in again.');
  }
  if (Date.now() - session.lastSeenAt.getTime() > 60_000) {
    await db.deviceSession.update({ where: { id: claims.sid }, data: { lastSeenAt: new Date() } });
  }
  return { userId: claims.sub, sessionId: claims.sid };
}

export const authenticate: RequestHandler = async (req, _res, next) => {
  const [scheme, token] = (req.headers.authorization ?? '').split(' ');
  req.auth = await authenticateToken(scheme === 'Bearer' ? token : undefined);
  next();
};
