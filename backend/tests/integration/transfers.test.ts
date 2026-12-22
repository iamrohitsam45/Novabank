import { randomUUID } from 'node:crypto';
import { db } from '../../src/config/db';
import * as ledger from '../../src/services/ledger.service';
import { transferService } from '../../src/services/transfer.service';
import { closeAll, createUser, expectLedgerConsistent, resetState, toNumber, type TestUser } from '../helpers';

// A plain copy of the module, so single functions can be made to fail.
jest.mock('../../src/services/ledger.service', () => ({ __esModule: true, ...jest.requireActual<object>('../../src/services/ledger.service') }));

const OPENING = 10_000_00;
let alice: TestUser;
let bob: TestUser;

beforeEach(async () => {
  await resetState();
  alice = await createUser('Alice Rao');
  bob = await createUser('Bob Iyer');
});
afterEach(expectLedgerConsistent);
afterAll(closeAll);

const toBob = (amountMinor: number, extra = {}) => ({ sourceAccountId: alice.accountId, destination: toNumber(bob.accountNumber), amountMinor, ...extra });
/** Gives an account more simulated money, through the ledger. */
async function fund(user: TestUser, amountMinor: number) {
  await db.$transaction(async (tx) => {
    const account = await tx.bankAccount.findUniqueOrThrow({ where: { id: user.accountId } });
    const t = await ledger.createCompleted(tx, { type: 'DEPOSIT', category: 'OTHERS', amountMinor: BigInt(amountMinor), description: 'Test funding', initiatorId: user.id, destinationAccountId: account.id });
    await ledger.post(tx, t.id, { kind: 'system', code: 'SYS_FUNDING' }, { kind: 'account', id: account.id, ledgerAccountId: account.ledgerAccountId }, BigInt(amountMinor));
  });
}

describe('successful transfers', () => {
  it('moves money with one debit and one credit', async () => {
    const response = await alice.money('/transfers', toBob(2_500_50, { remarks: 'Rent share' }));
    expect(response.status).toBe(201);
    expect(response.body).toMatchObject({ status: 'COMPLETED', direction: 'DEBIT', amountMinor: 2_500_50, counterpartyName: 'Bob Iyer', remarks: 'Rent share' });
    expect(response.body.reference).toMatch(/^NB\d{6}-[A-Z0-9]{10}$/);
    expect((await alice.balance()).availableMinor).toBe(OPENING - 2_500_50);
    expect((await bob.balance()).availableMinor).toBe(OPENING + 2_500_50);
    const entries = await db.ledgerEntry.findMany({ where: { transactionId: response.body.id } });
    expect(entries.map((e) => e.direction).sort()).toEqual(['CREDIT', 'DEBIT']);
    const received = await bob.call('get', `/transfers/${response.body.id}`).expect(200);
    expect(received.body).toMatchObject({ direction: 'CREDIT', counterpartyName: 'Alice Rao', sourceAccountId: null });
    expect(await db.auditLog.count({ where: { action: 'transfer.create', entityId: response.body.id, outcome: 'SUCCESS' } })).toBe(1);
  });

  it('transfers between own accounts without counting as spending', async () => {
    const savings = (await alice.call('post', '/accounts', { type: 'SAVINGS', nickname: 'Savings' })).body;
    const { body } = await alice.money('/transfers', { sourceAccountId: alice.accountId, destination: { kind: 'OWN_ACCOUNT', accountId: savings.id }, amountMinor: 100_00 });
    expect(body.direction).toBe('INTERNAL');
    const overview = (await alice.call('get', '/analytics/overview')).body;
    expect(overview.expensesMinor).toBe(0);
  });

  it('pays a beneficiary and a money request, each request only once', async () => {
    const beneficiary = (await alice.call('post', '/beneficiaries', { accountNumber: bob.accountNumber }).expect(201)).body;
    await alice.call('post', '/beneficiaries', { accountNumber: bob.accountNumber }).expect(409);
    const asked = (await bob.call('post', '/money-requests', { payerAccountNumber: alice.accountNumber, accountId: bob.accountId, amountMinor: 700_00 }).expect(201)).body;
    const pay = { sourceAccountId: alice.accountId, destination: { kind: 'BENEFICIARY', beneficiaryId: beneficiary.id }, amountMinor: 700_00, moneyRequestId: asked.id };
    expect((await alice.money('/transfers', pay)).status).toBe(201);
    const again = await alice.money('/transfers', pay);
    expect([again.status, again.body.error.code]).toEqual([409, 'REQUEST_NOT_PAYABLE']);
    expect((await alice.balance()).availableMinor).toBe(OPENING - 700_00);
    expect((await alice.call('get', '/money-requests')).body.items[0]).toMatchObject({ status: 'PAID', direction: 'INCOMING' });
  });
});

describe('declined transfers', () => {
  it('declines insufficient funds, moves nothing and records the attempt', async () => {
    const { status, body } = await alice.money('/transfers', toBob(OPENING + 1));
    expect([status, body.error.code]).toEqual([422, 'INSUFFICIENT_FUNDS']);
    expect((await alice.balance()).availableMinor).toBe(OPENING);
    const failed = (await alice.call('get', '/transactions?status=FAILED')).body.items;
    expect(failed).toHaveLength(1);
    expect(failed[0]).toMatchObject({ failureCode: 'INSUFFICIENT_FUNDS', status: 'FAILED' });
    expect(await db.ledgerEntry.count({ where: { transactionId: failed[0].id } })).toBe(0);
    expect((await bob.call('get', '/transactions?status=FAILED')).body.items).toHaveLength(0);
    expect((await alice.call('get', '/notifications')).body.items[0].type).toBe('PAYMENT_FAILED');
  });

  it('enforces the daily limit across transfers', async () => {
    await alice.call('patch', `/accounts/${alice.accountId}`, { dailyTransferLimitMinor: 500_00 }).expect(200);
    expect((await alice.money('/transfers', toBob(400_00))).status).toBe(201);
    expect((await alice.money('/transfers', toBob(100_01))).body.error.code).toBe('DAILY_LIMIT_EXCEEDED');
    expect((await alice.money('/transfers', toBob(100_00))).status).toBe(201);
  });

  it('rejects frozen source accounts and transfers to the same account', async () => {
    await alice.call('patch', `/accounts/${alice.accountId}`, { status: 'FROZEN' }).expect(200);
    expect((await alice.money('/transfers', toBob(100))).body.error.code).toBe('ACCOUNT_NOT_ACTIVE');
    const self = await alice.money('/transfers', { ...toBob(100), destination: toNumber(alice.accountNumber) });
    expect(self.body.error.code).toBe('SAME_ACCOUNT');
  });

  it.each([[0], [-5], [10.5], ['100'], [Number.MAX_SAFE_INTEGER]])('rejects the amount %p', async (amountMinor) => {
    expect((await alice.money('/transfers', toBob(amountMinor as number))).status).toBe(400);
  });

  it('rejects a mistyped account number before any lookup', async () => {
    const last = Number(bob.accountNumber.slice(-1));
    const typo = bob.accountNumber.slice(0, -1) + ((last + 1) % 10);
    expect((await alice.money('/transfers', { ...toBob(100), destination: toNumber(typo) })).body.error.code).toBe('VALIDATION_ERROR');
  });
});

describe('authorization', () => {
  it('cannot spend from, or read, another customer\'s account', async () => {
    const theft = await bob.money('/transfers', toBob(100));
    expect(theft.status).toBe(404);
    for (const path of ['', '/balance', '/statement?month=2026-12']) await bob.call('get', `/accounts/${alice.accountId}${path}`).expect(404);
    await bob.call('patch', `/accounts/${alice.accountId}`, { nickname: 'Mine' }).expect(404);
    expect((await alice.balance()).availableMinor).toBe(OPENING);
  });

  it('hides unrelated transactions from third parties', async () => {
    const { body } = await alice.money('/transfers', toBob(100));
    const carol = await createUser('Carol');
    await carol.call('get', `/transactions/${body.id}`).expect(404);
    await carol.call('get', `/transactions/${body.id}/receipt?format=pdf`).expect(404);
  });

  it('needs an idempotency key and a fresh, own, single-use confirmation', async () => {
    const missingKey = await alice.call('post', '/transfers', toBob(100)).set('X-Step-Up-Token', await alice.stepUp());
    expect(missingKey.body.error.code).toBe('IDEMPOTENCY_KEY_REQUIRED');
    expect((await alice.money('/transfers', toBob(100), { stepUp: 'nonsense' })).body.error.code).toBe('STEP_UP_REQUIRED');
    expect((await alice.money('/transfers', toBob(100), { stepUp: alice.token })).body.error.code).toBe('STEP_UP_REQUIRED');
    expect((await alice.money('/transfers', toBob(100), { stepUp: await bob.stepUp() })).body.error.code).toBe('STEP_UP_REQUIRED');
    const stepUp = await alice.stepUp();
    expect((await alice.money('/transfers', toBob(100), { stepUp })).status).toBe(201);
    expect((await alice.money('/transfers', toBob(100), { stepUp })).body.error.code).toBe('STEP_UP_USED');
    expect((await alice.balance()).availableMinor).toBe(OPENING - 100);
  });
});

describe('duplicates and concurrency', () => {
  it('replays the stored response for a repeated key', async () => {
    const key = randomUUID();
    const first = await alice.money('/transfers', toBob(300_00), { key });
    const second = await alice.money('/transfers', toBob(300_00), { key });
    expect(second.body).toEqual(first.body);
    expect(second.headers['idempotent-replayed']).toBe('true');
    expect((await alice.balance()).availableMinor).toBe(OPENING - 300_00);
    expect((await alice.money('/transfers', toBob(301_00), { key })).body.error.code).toBe('IDEMPOTENCY_KEY_REUSED');
  });

  it('replays declines too', async () => {
    const key = randomUUID();
    const first = await alice.money('/transfers', toBob(OPENING * 2), { key });
    const second = await alice.money('/transfers', toBob(OPENING * 2), { key });
    expect([first.status, second.status]).toEqual([422, 422]);
    expect((await alice.call('get', '/transactions?status=FAILED')).body.items).toHaveLength(1);
  });

  it('executes ten simultaneous copies of one request exactly once', async () => {
    const [key, stepUp] = [randomUUID(), await alice.stepUp()];
    const responses = await Promise.all(Array.from({ length: 10 }, () => alice.money('/transfers', toBob(1_000_00), { key, stepUp })));
    expect(new Set(responses.map((r) => r.body.id)).size).toBe(1);
    expect(responses.every((r) => r.status === 201)).toBe(true);
    expect((await alice.balance()).availableMinor).toBe(OPENING - 1_000_00);
  });

  it('never overdraws when many different transfers race', async () => {
    const tokens = await Promise.all(Array.from({ length: 12 }, () => alice.stepUp()));
    const responses = await Promise.all(tokens.map((stepUp) => alice.money('/transfers', toBob(3_000_00), { stepUp })));
    expect(responses.map((r) => r.status).sort()).toEqual([...Array<number>(3).fill(201), ...Array<number>(9).fill(422)]);
    expect((await alice.balance()).availableMinor).toBe(1_000_00);
    expect((await bob.balance()).availableMinor).toBe(19_000_00);
  });

  it('does not deadlock when declines and transfers mix in both directions', async () => {
    // Regression: declines insert rows whose foreign-key checks lock accounts in column order.
    for (let round = 0; round < 3; round += 1) {
      const jobs = await Promise.all(Array.from({ length: 8 }, async (_, i) => {
        const [from, to] = i % 2 ? [alice, bob] : [bob, alice];
        return { from, to, stepUp: await from.stepUp(), amountMinor: i % 4 < 2 ? 1_00 : 90_000_00 };
      }));
      const responses = await Promise.all(jobs.map(({ from, to, stepUp, amountMinor }) =>
        from.money('/transfers', { sourceAccountId: from.accountId, destination: toNumber(to.accountNumber), amountMinor }, { stepUp })));
      expect(responses.map((r) => r.status).sort()).toEqual([201, 201, 201, 201, 422, 422, 422, 422]);
    }
  });

  it('does not deadlock on opposite transfers', async () => {
    const jobs = await Promise.all(Array.from({ length: 10 }, async (_, i) => ({ user: i % 2 ? alice : bob, other: i % 2 ? bob : alice, stepUp: await (i % 2 ? alice : bob).stepUp() })));
    const responses = await Promise.all(jobs.map(({ user, other, stepUp }) =>
      user.money('/transfers', { sourceAccountId: user.accountId, destination: toNumber(other.accountNumber), amountMinor: 100_00 }, { stepUp })));
    expect(responses.every((r) => r.status === 201)).toBe(true);
    expect((await alice.balance()).availableMinor).toBe(OPENING);
  });
});

describe('held transfers', () => {
  const LARGE = 50_000_00;
  const later = () => new Date(Date.now() + 60_000);
  beforeEach(() => fund(alice, 90_000_00));

  it('holds the money, hides it from the recipient, then settles once', async () => {
    const { body } = await alice.money('/transfers', toBob(LARGE));
    expect(body).toMatchObject({ status: 'PENDING', completedAt: null });
    expect(await alice.balance()).toMatchObject({ availableMinor: 50_000_00, ledgerMinor: 100_000_00, heldMinor: LARGE });
    await bob.call('get', `/transfers/${body.id}`).expect(404);
    expect(await transferService.settleDue()).toBe(0);
    const runs = await Promise.all([transferService.settleDue(later()), transferService.settleDue(later())]);
    expect(runs[0] + runs[1]).toBe(1);
    expect(await alice.balance()).toMatchObject({ availableMinor: 50_000_00, ledgerMinor: 50_000_00, heldMinor: 0 });
    expect((await bob.balance()).availableMinor).toBe(OPENING + LARGE);
  });

  it('returns the money if the recipient account was frozen meanwhile', async () => {
    const { body } = await alice.money('/transfers', toBob(LARGE));
    await bob.call('patch', `/accounts/${bob.accountId}`, { status: 'FROZEN' }).expect(200);
    await transferService.settleDue(later());
    expect((await alice.call('get', `/transfers/${body.id}`)).body).toMatchObject({ status: 'FAILED', failureCode: 'RECIPIENT_NOT_ACTIVE' });
    expect((await alice.balance()).availableMinor).toBe(100_000_00);
  });
});

describe('database guarantees', () => {
  it('rolls everything back if the server fails after posting', async () => {
    const before = await db.transaction.count();
    const { post } = jest.requireActual<typeof ledger>('../../src/services/ledger.service');
    const spy = jest.spyOn(ledger, 'post').mockImplementationOnce(async (...args) => {
      await post(...args);
      throw new Error('disk on fire');
    });
    const key = randomUUID();
    const response = await alice.money('/transfers', toBob(100_00), { key });
    spy.mockRestore();
    expect(response.status).toBe(500);
    expect(response.body.error.message).not.toContain('disk');
    expect(await db.transaction.count()).toBe(before);
    expect((await alice.balance()).availableMinor).toBe(OPENING);
    expect(await db.idempotencyKey.count({ where: { key } })).toBe(0);
    expect((await alice.money('/transfers', toBob(100_00), { key })).status).toBe(201);
  });

  it('refuses unbalanced, edited or deleted ledger entries', async () => {
    const entry = await db.ledgerEntry.findFirstOrThrow();
    await expect(db.ledgerEntry.create({ data: { transactionId: entry.transactionId, ledgerAccountId: entry.ledgerAccountId, direction: 'CREDIT', amountMinor: 1n } })).rejects.toThrow(/Unbalanced/);
    await expect(db.ledgerEntry.update({ where: { id: entry.id }, data: { amountMinor: 1n } })).rejects.toThrow(/append-only/);
    await expect(db.ledgerEntry.delete({ where: { id: entry.id } })).rejects.toThrow(/append-only/);
    await expect(db.auditLog.deleteMany()).rejects.toThrow(/append-only/);
  });

  it('refuses a negative balance even if the application asks for one', async () => {
    await expect(db.bankAccount.update({ where: { id: alice.accountId }, data: { availableMinor: -1n } })).rejects.toThrow();
  });
});
