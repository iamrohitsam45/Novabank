import { createServer } from 'node:http';
import type { AddressInfo } from 'node:net';
import request from 'supertest';
import { io as connect } from 'socket.io-client';
import { db } from '../../src/config/db';
import { redis } from '../../src/config/redis';
import { purgeExpired, sendGoalReminders } from '../../src/jobs/scheduler';
import { billService } from '../../src/services/bill.service';
import { monthKey } from '../../src/utils/time';
import { startRealtime } from '../../src/websocket/realtime';
import { app, closeAll, createUser, expectLedgerConsistent, PASSWORD, resetState, type TestUser, toNumber } from '../helpers';

const OPENING = 10_000_00;
let user: TestUser;
beforeEach(async () => {
  await resetState();
  user = await createUser('Asha Rao');
});
afterEach(expectLedgerConsistent);
afterAll(closeAll);

const newCard = async () => (await user.call('post', '/cards', { accountId: user.accountId }).expect(201)).body;
const purchase = (id: string, over = {}) => user.money(`/cards/${id}/simulate-purchase`, { merchant: 'Demo Cafe', amountMinor: 200_00, category: 'FOOD', channel: 'ONLINE', ...over });

describe('accounts', () => {
  it('limits open accounts and closes only empty ones', async () => {
    const ids: string[] = [];
    for (let i = 0; i < 4; i += 1) ids.push((await user.call('post', '/accounts', { type: 'SAVINGS', nickname: `S${i}` }).expect(201)).body.id);
    await user.call('post', '/accounts', { type: 'SAVINGS', nickname: 'Sixth' }).expect(422);
    expect((await user.call('patch', `/accounts/${user.accountId}`, { status: 'CLOSED' })).body.error.code).toBe('BALANCE_NOT_ZERO');
    await user.call('patch', `/accounts/${ids[0]}`, { status: 'CLOSED' }).expect(200);
    await user.call('patch', `/accounts/${ids[0]}`, { status: 'ACTIVE' }).expect(409);
    expect((await user.call('get', '/accounts')).body.items).toHaveLength(4);
  });

  it('masks the holder name on lookup', async () => {
    const { body } = await user.call('get', `/accounts/lookup?accountNumber=${user.accountNumber}`).expect(200);
    expect(body.name).toBe('Asha R.');
  });

  it('builds a statement whose running balance reconciles', async () => {
    const card = await newCard();
    await purchase(card.id);
    await purchase(card.id, { amountMinor: 50_00 });
    const { body } = await user.call('get', `/accounts/${user.accountId}/statement?month=${monthKey()}`).expect(200);
    expect(body).toMatchObject({ openingMinor: 0, totalCreditsMinor: OPENING, totalDebitsMinor: 250_00, closingMinor: OPENING - 250_00 });
    expect(body.lines.at(-1).balanceMinor).toBe(body.closingMinor);
    const pdf = await user.call('get', `/accounts/${user.accountId}/statement?month=${monthKey()}&format=pdf`).buffer(true).parse((res, done) => {
      const chunks: Buffer[] = [];
      res.on('data', (c: Buffer) => chunks.push(c));
      res.on('end', () => done(null, Buffer.concat(chunks)));
    });
    expect(pdf.headers['content-type']).toBe('application/pdf');
    expect((pdf.body as Buffer).subarray(0, 5).toString()).toBe('%PDF-');
    await user.call('get', `/accounts/${user.accountId}/statement`).expect(400);
    await user.call('get', `/accounts/${user.accountId}/statement?from=2024-01-01&to=2026-01-01`).expect(400);
  });
});

describe('transactions', () => {
  it('paginates without gaps or repeats, and filters', async () => {
    const card = await newCard();
    for (let i = 1; i <= 5; i += 1) await purchase(card.id, { amountMinor: i * 100, merchant: `Shop ${i}`, category: i % 2 ? 'SHOPPING' : 'FOOD' });
    const seen: string[] = [];
    let cursor = '';
    do {
      const { body } = await user.call('get', `/transactions?limit=2${cursor && `&cursor=${cursor}`}`).expect(200);
      seen.push(...body.items.map((t: { id: string }) => t.id));
      cursor = body.nextCursor ?? '';
    } while (cursor);
    expect(seen).toHaveLength(6);
    expect(new Set(seen).size).toBe(6);
    const count = async (query: string) => (await user.call('get', `/transactions?${query}`).expect(200)).body.items.length;
    expect(await count('direction=CREDIT')).toBe(1);
    expect(await count('direction=DEBIT&category=FOOD')).toBe(2);
    expect(await count(`cardId=${card.id}`)).toBe(5);
    expect(await count('search=shop%203')).toBe(1);
    expect(await count('from=2020-01-01&to=2020-01-31')).toBe(0);
    const [first] = (await user.call('get', '/transactions?limit=1')).body.items;
    expect(await count(`search=${first.reference}`)).toBe(1);
    await user.call('get', `/transactions/${first.id}/receipt?format=pdf`).expect('content-type', 'application/pdf').expect(200);
    await user.call('get', '/transactions?limit=1000').expect(400);
  });
});

describe('virtual cards', () => {
  it('never exposes or stores card numbers or CVVs', async () => {
    const card = await newCard();
    expect(card.maskedNumber).toMatch(/^DEMO •••• •••• \d{4}$/);
    expect(JSON.stringify(card).toLowerCase()).not.toMatch(/cvv|pan"/);
    await user.call('post', '/cards', { accountId: user.accountId }).expect(409);
  });

  it('applies freeze, controls and limits to purchases', async () => {
    const card = await newCard();
    await user.call('patch', `/cards/${card.id}/freeze`).expect(200);
    expect((await purchase(card.id)).body.error.code).toBe('CARD_NOT_ACTIVE');
    await user.call('patch', `/cards/${card.id}/unfreeze`).expect(200);
    await user.call('patch', `/cards/${card.id}/controls`, { onlineEnabled: false }).expect(200);
    expect((await purchase(card.id)).body.error.code).toBe('ONLINE_DISABLED');
    expect((await purchase(card.id, { channel: 'IN_STORE', international: true })).body.error.code).toBe('INTERNATIONAL_DISABLED');
    await user.call('patch', `/cards/${card.id}/limits`, { perTransactionLimitMinor: 300_00, monthlyLimitMinor: 100_00 }).expect(400);
    await user.call('patch', `/cards/${card.id}/limits`, { perTransactionLimitMinor: 300_00, monthlyLimitMinor: 500_00 }).expect(200);
    expect((await purchase(card.id, { channel: 'IN_STORE', amountMinor: 300_01 })).body.error.code).toBe('CARD_LIMIT_EXCEEDED');
    expect((await purchase(card.id, { channel: 'IN_STORE', amountMinor: 300_00 })).status).toBe(201);
    expect((await purchase(card.id, { channel: 'IN_STORE', amountMinor: 200_01 })).body.error.code).toBe('CARD_LIMIT_EXCEEDED');
    expect((await user.call('get', '/notifications')).body.items.map((n: { title: string }) => n.title)).toEqual(expect.arrayContaining(['Card frozen', 'Card active again']));
  });

  it('replaces a card, keeps its limits and disables the old one', async () => {
    const card = await newCard();
    const replacement = (await user.call('post', `/cards/${card.id}/replace`).expect(201)).body;
    expect(replacement.id).not.toBe(card.id);
    expect((await purchase(card.id)).body.error.code).toBe('CARD_NOT_ACTIVE');
    await user.call('post', `/cards/${card.id}/replace`).expect(409);
    await user.call('patch', `/cards/${card.id}/unfreeze`).expect(409);
  });
});

describe('savings goals', () => {
  it('contributes, completes, withdraws and closes through the ledger', async () => {
    const goal = (await user.call('post', '/goals', { name: 'Goa', kind: 'VACATION', targetMinor: 1_000_00, targetDate: '2099-01-01' }).expect(201)).body;
    const move = (action: string, amountMinor: number) => user.money(`/goals/${goal.id}/${action}`, { accountId: user.accountId, amountMinor });
    expect((await move('contribute', 400_00)).body).toMatchObject({ justCompleted: false, goal: { savedMinor: 400_00 } });
    expect((await move('contribute', 600_00)).body).toMatchObject({ justCompleted: true, goal: { status: 'COMPLETED', suggestedMonthlyMinor: 0 } });
    expect((await user.balance()).availableMinor).toBe(OPENING - 1_000_00);
    expect((await move('withdraw', 1_000_01)).body.error.code).toBe('INSUFFICIENT_GOAL_FUNDS');
    expect((await user.call('delete', `/goals/${goal.id}`)).body.error.code).toBe('GOAL_NOT_EMPTY');
    expect((await move('withdraw', 1_000_00)).body.goal).toMatchObject({ status: 'ACTIVE', savedMinor: 0 });
    expect((await user.balance()).availableMinor).toBe(OPENING);
    await user.call('patch', `/goals/${goal.id}`, { targetMinor: 2_000_00 }).expect(200);
    await user.call('delete', `/goals/${goal.id}`).expect(204);
    await user.call('get', `/goals/${goal.id}`).expect(404);
  });

  it('is private to its owner', async () => {
    const goal = (await user.call('post', '/goals', { name: 'Car', targetMinor: 1_000_00, targetDate: '2099-01-01' })).body;
    const other = await createUser();
    await other.call('get', `/goals/${goal.id}`).expect(404);
    expect((await other.money(`/goals/${goal.id}/withdraw`, { accountId: other.accountId, amountMinor: 1 })).status).toBe(404);
  });
});

describe('bills', () => {
  it('saves a biller, pays it, lists history and reminds once', async () => {
    const [biller] = (await user.call('get', '/billers?category=WATER').expect(200)).body.items;
    const saved = (await user.call('post', '/billers/saved', { billerId: biller.id, consumerNumber: 'DEMO-1234', nickname: 'Home water', dueDay: 10 }).expect(201)).body;
    const paid = await user.money('/bill-payments', { billerId: biller.id, savedBillerId: saved.id, consumerNumber: 'DEMO-1234', accountId: user.accountId, amountMinor: 450_00 });
    expect(paid.body).toMatchObject({ type: 'BILL_PAYMENT', category: 'BILLS', status: 'COMPLETED' });
    expect((await user.call('get', '/bill-payments')).body.items).toHaveLength(1);
    expect(await billService.sendReminders('2026-12-06')).toBe(0);
    expect(await billService.sendReminders('2026-12-08')).toBe(1);
    expect(await billService.sendReminders('2026-12-09')).toBe(0);
    expect(await billService.sendReminders('2027-01-08')).toBe(1);
    await user.call('delete', `/billers/saved/${saved.id}`).expect(204);
    expect((await user.call('get', '/billers/saved')).body.items).toHaveLength(0);
  });
});

describe('analytics, budgets, dashboard and insights', () => {
  it('totals spending, tracks budgets and refreshes caches after a payment', async () => {
    const card = await newCard();
    await user.call('put', '/budgets/FOOD', { limitMinor: 1_000_00 }).expect(200);
    await purchase(card.id, { amountMinor: 600_00 });
    const overview = async () => (await user.call('get', '/analytics/overview').expect(200)).body;
    expect(await overview()).toMatchObject({ incomeMinor: OPENING, expensesMinor: 600_00, savingsPercentage: 94, highestCategory: 'FOOD', budgets: [{ category: 'FOOD', percentage: 60 }] });
    await purchase(card.id, { amountMinor: 300_00, category: 'TRAVEL' });
    const second = await overview();
    expect(second.expensesMinor).toBe(900_00);
    expect(second.weekly.reduce((s: number, w: { amountMinor: number }) => s + w.amountMinor, 0)).toBe(900_00);
    const trend = (await user.call('get', '/analytics/trend?months=3')).body.items;
    expect(trend).toHaveLength(3);
    expect(trend[2]).toMatchObject({ month: monthKey(), expensesMinor: 900_00 });
    const dashboard = (await user.call('get', '/dashboard')).body;
    expect(dashboard).toMatchObject({ fullName: 'Asha Rao', totalAvailableMinor: OPENING - 900_00, currentMinor: OPENING - 900_00, savingsMinor: 0, card: { id: card.id } });
    const insights = (await user.call('get', '/insights')).body;
    expect(insights).toMatchObject({ source: 'LOCAL', narrative: null });
    expect(insights.insights.length).toBeGreaterThan(1);
    const search = (await user.call('post', '/insights/search', { query: 'food over 500 this month' }).expect(200)).body;
    expect(search.items).toHaveLength(1);
    await user.call('delete', '/budgets/FOOD').expect(204);
    await user.call('delete', '/budgets/FOOD').expect(404);
    await user.call('put', '/budgets/SALARY', { limitMinor: 1 }).expect(400);
  });
});

describe('notifications and preferences', () => {
  it('marks as read and respects alert preferences', async () => {
    const before = (await user.call('get', '/notifications')).body;
    expect(before.items[0].type).toBe('LOGIN_ALERT');
    await user.call('patch', `/notifications/${before.items[0].id}/read`).expect(200);
    await user.call('post', '/notifications/read-all').expect(200);
    expect((await user.call('get', '/notifications?unreadOnly=true')).body).toMatchObject({ items: [], unreadCount: 0 });
    await user.call('patch', '/profile', { transactionAlerts: false, theme: 'dark', city: 'Bengaluru' }).expect(200);
    await purchase((await newCard()).id);
    expect((await user.call('get', '/notifications')).body.unreadCount).toBe(0);
    await user.call('patch', '/profile', { theme: 'neon' }).expect(400);
    const other = await createUser();
    await other.call('patch', `/notifications/${before.items[0].id}/read`).expect(404);
  });
});

describe('account deletion', () => {
  it('erases personal data but keeps the books balanced', async () => {
    const other = await createUser('Other');
    await user.money('/transfers', { sourceAccountId: user.accountId, destination: toNumber(other.accountNumber), amountMinor: 100_00 });
    await user.call('post', '/profile/delete', { password: 'wrong' }).expect(403);
    await user.call('post', '/profile/delete', { password: PASSWORD }).expect(204);
    await user.call('get', '/profile').expect(401);
    const row = await db.user.findUniqueOrThrow({ where: { id: user.id }, include: { profile: true, sessions: true } });
    expect(row).toMatchObject({ status: 'DELETED', pinHash: null, sessions: [], profile: { fullName: 'Former customer' } });
    expect(row.email).not.toContain(user.email);
    expect((await other.call('get', '/transactions?direction=CREDIT')).body.items[0].counterpartyName).toBe('Former customer');
  });
});

describe('real-time events', () => {
  it('delivers events to the owner and refuses bad tokens', async () => {
    const server = createServer(app);
    const io = startRealtime(server);
    await new Promise<void>((resolve) => server.listen(0, resolve));
    const url = `http://localhost:${(server.address() as AddressInfo).port}`;
    const bad = connect(url, { transports: ['websocket'], auth: { token: 'nope' }, reconnection: false });
    expect((await new Promise<Error>((resolve) => bad.on('connect_error', resolve))).message).toBe('UNAUTHORIZED');
    const socket = connect(url, { transports: ['websocket'], auth: { token: user.token }, reconnection: false });
    await new Promise<void>((resolve) => socket.on('connect', resolve));
    const event = new Promise<{ id: string }>((resolve) => socket.on('notification.created', resolve));
    await purchase((await newCard()).id);
    expect((await event).id).toBeTruthy();
    const closed = new Promise((resolve) => socket.on('disconnect', resolve));
    await user.call('post', '/auth/logout').expect(204);
    await closed;
    await io.close();
  });
});

describe('platform', () => {
  it('reports health, hides internals and sends security headers', async () => {
    await request(app).get('/api/v1/health').expect(200);
    expect((await request(app).get('/api/v1/health/ready').expect(200)).body).toEqual({ status: 'ready', database: 'up', redis: 'up' });
    const missing = await user.call('get', '/nope').expect(404);
    expect(missing.headers['x-powered-by']).toBeUndefined();
    expect(missing.headers['x-content-type-options']).toBe('nosniff');
    expect(missing.headers['strict-transport-security']).toBeDefined();
    expect((await user.call('get', '/accounts')).headers['cache-control']).toBe('no-store');
    const malformed = await request(app).post('/api/v1/auth/login').set('Content-Type', 'application/json').send('{bad');
    expect([malformed.status, malformed.body.error.code]).toEqual([400, 'MALFORMED_JSON']);
    await request(app).post('/api/v1/auth/login').send({ email: 'x'.repeat(40_000) }).expect(413);
  });

  it('treats injection attempts as plain text', async () => {
    const { body } = await user.call('get', `/transactions?search=${encodeURIComponent("' OR 1=1; DROP TABLE users;--")}`).expect(200);
    expect(body.items).toEqual([]);
    await user.call('get', "/accounts/1'%20OR%20'1'='1").expect(400);
  });

  it('serves complete API documentation', async () => {
    const { body } = await request(app).get('/openapi.json').expect(200);
    expect(body.openapi).toBe('3.1.0');
    expect(body.paths['/api/v1/transfers'].post.parameters.map((p: { name: string }) => p.name)).toEqual(['Idempotency-Key', 'X-Step-Up-Token']);
    await request(app).get('/docs/').expect(200);
    await request(app).get('/.well-known/apple-app-site-association').expect(200);
  });

  it('runs housekeeping jobs', async () => {
    await user.call('post', '/goals', { name: 'Car', targetMinor: 1_000_00, targetDate: '2099-01-01' }).expect(201);
    await sendGoalReminders();
    expect((await user.call('get', '/notifications')).body.items[0].title).toBe('Monthly savings check-in');
    await db.idempotencyKey.create({ data: { userId: user.id, key: 'old', scope: 'x', requestHash: 'x', expiresAt: new Date(0) } });
    await purgeExpired();
    expect(await db.idempotencyKey.count()).toBe(0);
  });

  it('keeps working from the database when the cache fails', async () => {
    const spy = jest.spyOn(redis, 'get').mockRejectedValue(new Error('redis down'));
    await user.call('get', '/dashboard').expect(200);
    spy.mockRestore();
  });
});
