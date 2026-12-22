/**
 * Fictional demo data. Every amount is posted through the real ledger service, so seeded
 * balances reconcile exactly like live ones. Refuses to run on a database that has users.
 */
import type { BankAccount, Category } from '@prisma/client';
import { db, type Tx } from '../src/config/db';
import { redis } from '../src/config/redis';
import { hashSecret } from '../src/security/crypto';
import { openAccount } from '../src/services/account.service';
import { issueCard } from '../src/services/card.service';
import { openGoal } from '../src/services/goal.service';
import { createCompleted, type NewTransaction, type Party, post, verifyLedger } from '../src/services/ledger.service';
import { luhnDigit } from '../src/utils/identifiers';
import { addMonths, monthKey, monthRange } from '../src/utils/time';

const PASSWORD = process.env.SEED_PASSWORD ?? 'DemoPass2026';
const PIN = process.env.SEED_PIN ?? '246810';
const PEOPLE = [
  { email: 'aarav@demo.novabank.app', name: 'Aarav Mehta', city: 'Bengaluru', salary: 95_000_00n },
  { email: 'diya@demo.novabank.app', name: 'Diya Sharma', city: 'Pune', salary: 82_000_00n },
  { email: 'kabir@demo.novabank.app', name: 'Kabir Nair', city: 'Kochi', salary: 68_000_00n },
];
const SPENDING: [day: number, merchant: string, category: Category, base: bigint][] = [
  [2, 'Fresh Basket Groceries', 'FOOD', 2_850_00n], [3, 'Metro Travel Card', 'TRAVEL', 1_000_00n], [5, 'StreamBox', 'ENTERTAINMENT', 499_00n],
  [7, 'Chai and Co', 'FOOD', 320_00n], [9, 'Urban Threads', 'SHOPPING', 3_499_00n], [12, 'Spice Route Kitchen', 'FOOD', 1_240_00n],
  [14, 'City Pharmacy', 'HEALTHCARE', 780_00n], [16, 'QuickCab', 'TRAVEL', 645_00n], [18, 'Fresh Basket Groceries', 'FOOD', 2_410_00n],
  [21, 'Galaxy Cinemas', 'ENTERTAINMENT', 900_00n], [24, 'Gadget Lane', 'SHOPPING', 5_299_00n], [26, 'Corner Bookshop', 'OTHERS', 650_00n],
];

let sequence = 100_000_000;
function demoAccountNumber(): string {
  const payload = String((sequence += 1));
  return `NOVA${payload}${luhnDigit(payload)}`;
}
const party = (a: BankAccount): Party => ({ kind: 'account', id: a.id, ledgerAccountId: a.ledgerAccountId });
const system = (code: 'SYS_FUNDING' | 'SYS_BILLERS' | 'SYS_MERCHANTS'): Party => ({ kind: 'system', code });

async function record(tx: Tx, data: NewTransaction, from: Party, to: Party, at: Date) {
  const t = await createCompleted(tx, data, at);
  await post(tx, t.id, from, to, data.amountMinor, { at });
  return t;
}

async function main() {
  if ((await db.user.count()) > 0) {
    console.log('Users already exist, so nothing was seeded.');
    return;
  }
  const [passwordHash, pinHash] = [await hashSecret(PASSWORD), await hashSecret(PIN)];
  const now = new Date();
  const months = [5, 4, 3, 2, 1, 0].map((n) => addMonths(monthKey(now), -n));
  const dayIn = (month: string, day: number) => new Date(monthRange(month).from.getTime() + ((day - 1) * 24 + 11) * 3_600_000);

  await db.$transaction(async (tx) => {
    const primaries: BankAccount[] = [];
    for (const [index, person] of PEOPLE.entries()) {
      const { id: userId } = await tx.user.create({
        data: { email: person.email, passwordHash, pinHash, status: 'ACTIVE', profile: { create: { fullName: person.name, city: person.city } } },
      });
      const current = await openAccount(tx, userId, 'CURRENT', 'Everyday', demoAccountNumber());
      const savings = await openAccount(tx, userId, 'SAVINGS', 'Savings', demoAccountNumber());
      primaries.push(current);
      const card = await issueCard(tx, userId, current.id);
      const started = new Date(monthRange(months[0]!).from.getTime() - 86_400_000);
      for (const [account, amountMinor] of [[current, 60_000_00n], [savings, 150_000_00n]] as const) {
        await record(tx, { type: 'DEPOSIT', category: 'OTHERS', amountMinor, description: 'Simulated opening balance', counterpartyName: 'NovaBank Demo', initiatorId: userId, destinationAccountId: account.id },
          system('SYS_FUNDING'), party(account), started);
      }
      const goals = [
        await openGoal(tx, userId, { name: 'Emergency fund', kind: 'EMERGENCY_FUND', targetMinor: 300_000_00, targetDate: `${addMonths(monthKey(now), 12)}-01` }),
        await openGoal(tx, userId, { name: 'Goa vacation', kind: 'VACATION', targetMinor: 60_000_00, targetDate: `${addMonths(monthKey(now), 5)}-15` }),
      ];
      for (const [m, month] of months.entries()) {
        const events: [Date, NewTransaction, Party, Party, (() => Promise<unknown>)?][] = [];
        const base = { initiatorId: userId };
        events.push([dayIn(month, 1), { ...base, type: 'DEPOSIT', category: 'SALARY', amountMinor: person.salary, description: 'Salary', counterpartyName: 'Demo Employer Pvt Ltd', destinationAccountId: current.id }, system('SYS_FUNDING'), party(current)]);
        for (const [day, merchant, category, amount] of SPENDING) {
          const amountMinor = (amount * BigInt(85 + ((m * 7 + day * 3 + index * 11) % 36))) / 100n;
          events.push([dayIn(month, day), { ...base, type: 'CARD_PURCHASE', category, amountMinor, description: merchant, counterpartyName: merchant, sourceAccountId: current.id, cardId: card.id }, party(current), system('SYS_MERCHANTS')]);
        }
        for (const goal of goals) {
          events.push([dayIn(month, 4), { ...base, type: 'GOAL_CONTRIBUTION', category: 'TRANSFERS', amountMinor: 5_000_00n, description: `Saved to ${goal.name}`, sourceAccountId: current.id, goalId: goal.id }, party(current), { kind: 'goal', id: goal.id, ledgerAccountId: goal.ledgerAccountId }]);
        }
        events.push([dayIn(month, 6), { ...base, type: 'TRANSFER', category: 'TRANSFERS', amountMinor: 10_000_00n, description: 'Transfer to Savings', sourceAccountId: current.id, destinationAccountId: savings.id }, party(current), party(savings)]);
        for (const [at, data, from, to] of events) if (at < now) await record(tx, data, from, to, at);

        const power = await tx.biller.findUniqueOrThrow({ where: { code: 'DEMO_POWER' } });
        const saved = await tx.savedBiller.upsert({
          where: { userId_billerId_consumerNumber: { userId, billerId: power.id, consumerNumber: `DEMO-77${index}812` } }, update: {},
          create: { userId, billerId: power.id, consumerNumber: `DEMO-77${index}812`, nickname: 'Home electricity', dueDay: 10, typicalAmountMinor: 1_850_00n },
        });
        const billAt = dayIn(month, 8);
        if (billAt < now) {
          const t = await record(tx, { ...base, type: 'BILL_PAYMENT', category: 'BILLS', amountMinor: 1_700_00n + BigInt(m * 73_00), description: power.name, counterpartyName: power.name, remarks: `Consumer ${saved.consumerNumber}`, sourceAccountId: current.id },
            party(current), system('SYS_BILLERS'), billAt);
          await tx.billPayment.create({ data: { userId, billerId: power.id, savedBillerId: saved.id, transactionId: t.id, consumerNumber: saved.consumerNumber, createdAt: billAt } });
        }
      }
      await tx.budget.createMany({ data: [{ userId, category: 'FOOD', limitMinor: 8_000_00n }, { userId, category: 'SHOPPING', limitMinor: 9_000_00n }, { userId, category: 'TRAVEL', limitMinor: 3_000_00n }] });
      await tx.notification.create({ data: { userId, type: 'SECURITY', title: 'Welcome to NovaBank', body: 'This is a simulated bank. No real money is involved.' } });
    }
    for (const [i, owner] of primaries.entries()) {
      for (const [j, other] of primaries.entries()) {
        if (i !== j) await tx.beneficiary.create({ data: { userId: owner.userId, bankAccountId: other.id, name: PEOPLE[j]!.name } });
      }
    }
    const [aarav, diya] = [primaries[0]!, primaries[1]!];
    const at = dayIn(months.at(-2)!, 19);
    await record(tx, { type: 'TRANSFER', category: 'TRANSFERS', amountMinor: 1_500_00n, description: 'Transfer to Diya Sharma', remarks: 'Dinner split', counterpartyName: 'Diya Sharma', initiatorId: aarav.userId, sourceAccountId: aarav.id, destinationAccountId: diya.id }, party(aarav), party(diya), at);
  }, { timeout: 120_000 });

  console.log('Seeded demo users:', PEOPLE.map((p) => p.email).join(', '));
  console.log('Ledger check:', await verifyLedger(db));
}

main()
  .catch((error: unknown) => {
    console.error(error);
    process.exitCode = 1;
  })
  .finally(async () => {
    await db.$disconnect();
    redis.disconnect();
  });
