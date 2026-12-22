import { generateKeyPairSync, sign } from 'node:crypto';
import jwt from 'jsonwebtoken';
import request from 'supertest';
import { db } from '../../src/config/db';
import { RATE_LIMITS } from '../../src/middleware/rate-limit';
import { app, closeAll, createUser, device, PASSWORD, PIN, resetState, signIn } from '../helpers';

const post = (path: string, body: object) => request(app).post(`/api/v1${path}`).send(body);
beforeEach(resetState);
afterAll(closeAll);

describe('registration and OTP', () => {
  const input = { fullName: 'Asha Rao', email: 'Asha@Example.com', password: PASSWORD, device: device() };

  it('registers, verifies the OTP and signs in', async () => {
    const { body } = await post('/auth/register', input).expect(201);
    expect(body.status).toBe('OTP_REQUIRED');
    const verified = await post('/auth/verify-otp', { challengeId: body.challenge.challengeId, code: body.challenge.demoCode, device: device() }).expect(200);
    expect(verified.body.user).toMatchObject({ email: 'asha@example.com', fullName: 'Asha Rao', hasPin: false });
    await post('/auth/register', input).expect(409);
  });

  it('stores only hashes', async () => {
    const { body } = await post('/auth/register', input).expect(201);
    const user = await db.user.findUniqueOrThrow({ where: { email: 'asha@example.com' }, include: { otpChallenges: true } });
    expect(user.passwordHash).toMatch(/^\$argon2id\$/);
    expect(user.otpChallenges[0]?.codeHash).not.toContain(body.challenge.demoCode);
  });

  it('allows an OTP once and stops after five wrong attempts', async () => {
    const first = (await post('/auth/register', input)).body.challenge;
    const good = { challengeId: first.challengeId, code: first.demoCode, device: device() };
    await post('/auth/verify-otp', good).expect(200);
    await post('/auth/verify-otp', good).expect(400);

    const second = (await post('/auth/login', { email: input.email, password: PASSWORD, device: device('new-device') })).body.challenge;
    const wrong = second.demoCode === '000000' ? '111111' : '000000';
    for (let i = 0; i < 5; i += 1) await post('/auth/verify-otp', { challengeId: second.challengeId, code: wrong, device: device() }).expect(400);
    await post('/auth/verify-otp', { challengeId: second.challengeId, code: second.demoCode, device: device() }).expect(400);
  });

  it('rejects an expired OTP', async () => {
    const { challenge } = (await post('/auth/register', input)).body;
    await db.otpChallenge.update({ where: { id: challenge.challengeId }, data: { expiresAt: new Date(Date.now() - 1000) } });
    await post('/auth/verify-otp', { challengeId: challenge.challengeId, code: challenge.demoCode, device: device() }).expect(400);
  });

  it('reports each invalid field', async () => {
    const { body } = await post('/auth/register', { ...input, email: 'nope', password: 'short' }).expect(400);
    expect(body.error.code).toBe('VALIDATION_ERROR');
    expect(body.error.details.map((d: { field: string }) => d.field)).toEqual(expect.arrayContaining(['email', 'password']));
  });
});

describe('login protection', () => {
  it('asks a known device for no OTP and a new device for one', async () => {
    const user = await createUser();
    const known = await post('/auth/login', { email: user.email, password: PASSWORD, device: device() }).expect(200);
    expect(known.body.status).toBe('AUTHENTICATED');
    const unknown = await post('/auth/login', { email: user.email, password: PASSWORD, device: device('other') }).expect(200);
    expect(unknown.body.status).toBe('OTP_REQUIRED');
  });

  it('gives the same answer for a wrong password and an unknown email', async () => {
    const user = await createUser();
    const wrong = await post('/auth/login', { email: user.email, password: 'nope', device: device() }).expect(401);
    const unknown = await post('/auth/login', { email: 'nobody@example.com', password: 'nope', device: device() }).expect(401);
    expect(wrong.body.error.message).toBe(unknown.body.error.message);
  });

  it('locks the account after five failures', async () => {
    const user = await createUser();
    for (let i = 0; i < 5; i += 1) await post('/auth/login', { email: user.email, password: 'nope', device: device() }).expect(401);
    const { body } = await post('/auth/login', { email: user.email, password: PASSWORD, device: device() }).expect(423);
    expect(body.error.code).toBe('ACCOUNT_LOCKED');
  });

  it('rate limits by IP', async () => {
    const statuses: number[] = [];
    for (let i = 0; i <= RATE_LIMITS.auth.points; i += 1) statuses.push((await post('/auth/refresh', { refreshToken: 'x'.repeat(40) })).status);
    expect(statuses.at(-2)).toBe(401);
    expect(statuses.at(-1)).toBe(429);
  });
});

describe('tokens and sessions', () => {
  it('rotates refresh tokens and revokes the session on reuse', async () => {
    const user = await createUser();
    const rotated = await post('/auth/refresh', { refreshToken: user.refreshToken }).expect(200);
    expect(rotated.body.refreshToken).not.toBe(user.refreshToken);
    await post('/auth/refresh', { refreshToken: user.refreshToken }).expect(401);
    // The legitimate newer token dies with the session.
    await post('/auth/refresh', { refreshToken: rotated.body.refreshToken }).expect(401);
    const { body } = await user.call('get', '/accounts').expect(401);
    expect(body.error.code).toBe('SESSION_REVOKED');
    expect(await db.auditLog.count({ where: { action: 'auth.refresh.reuse_detected' } })).toBe(1);
  });

  it('lets only one of two parallel refreshes win', async () => {
    const user = await createUser();
    const results = await Promise.all([1, 2].map(() => post('/auth/refresh', { refreshToken: user.refreshToken })));
    expect(results.map((r) => r.status).sort()).toEqual([200, 401]);
  });

  it('rejects expired, unsigned, wrongly signed and wrong-purpose tokens', async () => {
    const user = await createUser();
    const claims = { sid: user.sessionId };
    const options = { issuer: 'novabank', audience: 'novabank-api', subject: user.id, jwtid: 'x' };
    const secret = process.env.JWT_ACCESS_SECRET!;
    const call = (token: string) => request(app).get('/api/v1/accounts').auth(token, { type: 'bearer' });
    expect((await call(jwt.sign(claims, secret, { ...options, expiresIn: -1 }))).body.error.code).toBe('TOKEN_EXPIRED');
    await call(jwt.sign(claims, '', { ...options, algorithm: 'none' })).expect(401);
    await call(jwt.sign(claims, 'another-secret-another-secret-12', options)).expect(401);
    await call(await user.stepUp()).expect(401);
    await request(app).get('/api/v1/accounts').expect(401);
  });

  it('logs out on the server', async () => {
    const user = await createUser();
    await user.call('post', '/auth/logout').expect(204);
    await user.call('get', '/accounts').expect(401);
    await post('/auth/refresh', { refreshToken: user.refreshToken }).expect(401);
  });

  it('lists and revokes device sessions', async () => {
    const user = await createUser();
    const other = await signIn(user.email, 'device-b');
    const { body } = await user.call('get', '/sessions').expect(200);
    expect(body.items).toHaveLength(2);
    await user.call('delete', `/sessions/${other.sessionId}`).expect(204);
    await other.call('get', '/accounts').expect(401);
    const third = await signIn(user.email, 'device-c');
    expect((await user.call('post', '/sessions/revoke-others').expect(200)).body.revoked).toBe(1);
    await third.call('get', '/accounts').expect(401);
    await user.call('get', '/accounts').expect(200);
  });
});

describe('password and PIN', () => {
  it('resets the password and ends every session', async () => {
    const user = await createUser();
    const { challenge } = (await post('/auth/forgot-password', { email: user.email }).expect(200)).body;
    await post('/auth/reset-password', { challengeId: challenge.challengeId, code: challenge.demoCode, newPassword: 'BrandNew2026' }).expect(204);
    await user.call('get', '/accounts').expect(401);
    await post('/auth/login', { email: user.email, password: PASSWORD, device: device() }).expect(401);
    await post('/auth/login', { email: user.email, password: 'BrandNew2026', device: device() }).expect(200);
  });

  it('does not reveal unknown emails and does not accept their codes', async () => {
    const { challenge } = (await post('/auth/forgot-password', { email: 'nobody@example.com' }).expect(200)).body;
    expect(Object.keys(challenge).sort()).toEqual(['challengeId', 'demoCode', 'expiresAt']);
    await post('/auth/reset-password', { challengeId: challenge.challengeId, code: challenge.demoCode, newPassword: 'BrandNew2026' }).expect(400);
  });

  it('cannot use a password-reset code to sign in', async () => {
    const user = await createUser();
    const { challenge } = (await post('/auth/forgot-password', { email: user.email })).body;
    await post('/auth/verify-otp', { challengeId: challenge.challengeId, code: challenge.demoCode, device: device() }).expect(400);
  });

  it('changes the password, keeps this device and signs out others', async () => {
    const user = await createUser();
    const other = await signIn(user.email, 'device-b');
    await user.call('post', '/profile/password', { currentPassword: 'wrong', newPassword: 'BrandNew2026' }).expect(403);
    await user.call('post', '/profile/password', { currentPassword: PASSWORD, newPassword: 'BrandNew2026' }).expect(204);
    await other.call('get', '/accounts').expect(401);
    await user.call('get', '/accounts').expect(200);
  });

  it('refuses weak PINs and locks after five wrong ones', async () => {
    const user = await createUser();
    for (const pin of ['111111', '123456', '987654', '12345']) await user.call('put', '/profile/pin', { password: PASSWORD, pin }).expect(400);
    for (let i = 0; i < 5; i += 1) await user.call('post', '/auth/step-up', { method: 'PIN', pin: '000000' }).expect(403);
    await user.call('post', '/auth/step-up', { method: 'PIN', pin: PIN }).expect(423);
  });
});

describe('biometric step-up with a device key', () => {
  const keys = generateKeyPairSync('ec', { namedCurve: 'P-256' });
  // CryptoKit exports the last 65 bytes of the SPKI structure (x963).
  const publicKey = keys.publicKey.export({ format: 'der', type: 'spki' }).subarray(-65).toString('base64');
  const signature = (challenge: string) => sign('sha256', Buffer.from(challenge), keys.privateKey).toString('base64');

  it('accepts a signed nonce once', async () => {
    const user = await createUser();
    await user.call('put', '/auth/device-key', { publicKey, pin: PIN }).expect(204);
    const { challenge } = (await user.call('post', '/auth/step-up/challenge').expect(200)).body;
    const body = { method: 'BIOMETRIC', challenge, signature: signature(challenge) };
    expect((await user.call('post', '/auth/step-up', body).expect(200)).body.stepUpToken).toBeTruthy();
    await user.call('post', '/auth/step-up', body).expect(403);
  });

  it('rejects a bad signature, an unenrolled device and a malformed key', async () => {
    const user = await createUser();
    const nonce = async () => (await user.call('post', '/auth/step-up/challenge')).body.challenge as string;
    let challenge = await nonce();
    await user.call('post', '/auth/step-up', { method: 'BIOMETRIC', challenge, signature: signature(challenge) }).expect(403);
    await user.call('put', '/auth/device-key', { publicKey: 'AAAA', pin: PIN }).expect(400);
    await user.call('put', '/auth/device-key', { publicKey, pin: PIN }).expect(204);
    challenge = await nonce();
    await user.call('post', '/auth/step-up', { method: 'BIOMETRIC', challenge, signature: signature('something else') }).expect(403);
    await user.call('delete', '/auth/device-key').expect(204);
    challenge = await nonce();
    await user.call('post', '/auth/step-up', { method: 'BIOMETRIC', challenge, signature: signature(challenge) }).expect(403);
  });
});
