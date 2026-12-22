import http2 from 'node:http2';
import jwt from 'jsonwebtoken';
import { db } from '../config/db';
import { env } from '../config/env';
import { logger } from '../config/logger';

const { APNS_KEY_ID: keyId, APNS_TEAM_ID: teamId, APNS_BUNDLE_ID: bundleId, APNS_PRIVATE_KEY: privateKey } = env;
export const pushConfigured = Boolean(keyId && teamId && bundleId && privateKey);

let providerToken: { value: string; issuedAt: number } | undefined;

function getProviderToken(): string {
  // Apple wants this token reused for 20-60 minutes.
  if (!providerToken || Date.now() - providerToken.issuedAt > 45 * 60_000) {
    const value = jwt.sign({}, privateKey!, { algorithm: 'ES256', issuer: teamId, keyid: keyId });
    providerToken = { value, issuedAt: Date.now() };
  }
  return providerToken.value;
}

function send(client: http2.ClientHttp2Session, token: string, payload: string): Promise<number> {
  return new Promise((resolve, reject) => {
    const request = client.request({
      ':method': 'POST', ':path': `/3/device/${token}`, authorization: `bearer ${getProviderToken()}`,
      'apns-topic': bundleId!, 'apns-push-type': 'alert',
    });
    request.setTimeout(10_000, () => request.close(http2.constants.NGHTTP2_CANCEL));
    let status = 0;
    request.on('response', (headers) => (status = Number(headers[':status'])));
    request.on('end', () => resolve(status));
    request.on('error', reject);
    request.resume();
    request.end(payload);
  });
}

/** Lock-screen text is deliberately generic. Details appear only inside the unlocked app. */
export async function sendPush(userId: string, notification: { title: string; link: string | null }): Promise<void> {
  if (!pushConfigured) return;
  const sessions = await db.deviceSession.findMany({
    where: { userId, revokedAt: null, pushToken: { not: null } }, select: { id: true, pushToken: true },
  });
  if (sessions.length === 0) return;
  const host = env.APNS_ENV === 'production' ? 'https://api.push.apple.com' : 'https://api.sandbox.push.apple.com';
  const client = http2.connect(host);
  client.on('error', (error: Error) => logger.warn({ err: error.message }, 'APNs connection error'));
  const payload = JSON.stringify({
    aps: { alert: { title: notification.title, body: 'Open NovaBank to see the details.' }, sound: 'default' }, link: notification.link,
  });
  try {
    for (const session of sessions) {
      const status = await send(client, session.pushToken!, payload);
      if (status === 410) await db.deviceSession.update({ where: { id: session.id }, data: { pushToken: null } });
      else if (status !== 200) logger.warn({ status }, 'APNs rejected a notification');
    }
  } finally {
    client.close();
  }
}
