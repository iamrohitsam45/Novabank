# Database

The source of truth is [`schema.prisma`](../backend/prisma/schema.prisma). Amounts are `BIGINT` paise.

```mermaid
erDiagram
  USERS ||--|| USER_PROFILES : has
  USERS ||--o{ BANK_ACCOUNTS : owns
  USERS ||--o{ DEVICE_SESSIONS : "signs in on"
  DEVICE_SESSIONS ||--o{ REFRESH_TOKENS : rotates
  USERS ||--o{ OTP_CHALLENGES : receives
  USERS ||--o{ IDEMPOTENCY_KEYS : sends
  USERS ||--o{ AUDIT_LOGS : "is recorded in"
  USERS ||--o{ NOTIFICATIONS : gets
  USERS ||--o{ BUDGETS : sets
  USERS ||--o{ BENEFICIARIES : saves
  BANK_ACCOUNTS ||--o{ BENEFICIARIES : "is saved as"
  BANK_ACCOUNTS ||--|| LEDGER_ACCOUNTS : "is backed by"
  SAVINGS_GOALS ||--|| LEDGER_ACCOUNTS : "is backed by"
  USERS ||--o{ SAVINGS_GOALS : plans
  LEDGER_ACCOUNTS ||--o{ LEDGER_ENTRIES : contains
  TRANSACTIONS ||--o{ LEDGER_ENTRIES : posts
  BANK_ACCOUNTS |o--o{ TRANSACTIONS : "source of"
  BANK_ACCOUNTS |o--o{ TRANSACTIONS : "destination of"
  BANK_ACCOUNTS ||--o{ VIRTUAL_CARDS : funds
  VIRTUAL_CARDS |o--o{ TRANSACTIONS : pays
  SAVINGS_GOALS |o--o{ TRANSACTIONS : receives
  BILLERS ||--o{ SAVED_BILLERS : "is saved as"
  BILLERS ||--o{ BILL_PAYMENTS : receives
  SAVED_BILLERS |o--o{ BILL_PAYMENTS : "repeats as"
  TRANSACTIONS ||--o| BILL_PAYMENTS : settles
  USERS ||--o{ MONEY_REQUESTS : "asks or pays"

  BANK_ACCOUNTS {
    uuid id PK
    uuid user_id FK
    text account_number UK
    bigint available_minor
    bigint ledger_minor
  }
  TRANSACTIONS {
    uuid id PK
    text reference UK
    enum status
    bigint amount_minor
    timestamptz settles_at
  }
  LEDGER_ENTRIES {
    uuid id PK
    uuid transaction_id FK
    uuid ledger_account_id FK
    enum direction
    bigint amount_minor
  }
  IDEMPOTENCY_KEYS {
    uuid user_id FK
    text key
    text request_hash
    json response_body
  }
```

## How entries work
Customer accounts and goals are liabilities of the simulated bank, so a `CREDIT` raises them and a `DEBIT` lowers them. The other side of salaries, bills and card payments is a system account: `SYS_FUNDING`, `SYS_BILLERS` or `SYS_MERCHANTS`.

| Event | Debit | Credit |
|---|---|---|
| Transfer | Sender | Recipient |
| Bill | Payer | `SYS_BILLERS` |
| Card payment | Card account | `SYS_MERCHANTS` |
| Goal contribution | Account | Goal |
| Salary, welcome deposit | `SYS_FUNDING` | Account |

## Rules the database itself enforces
- Debits equal credits for every transaction, checked at commit.
- Ledger entries and audit logs cannot be updated or deleted.
- Available balance is never negative and never above the ledger balance.
- Amounts are positive, and a transfer cannot have the same source and destination.
- `(user_id, key)` is unique for idempotency keys.

## Working with it
```bash
npm run db:migrate      # apply migrations
npm run db:seed         # demo data, only into an empty database
npm run ledger:verify   # rebuild balances from entries and compare
npx prisma migrate dev --name add_something   # new migration after editing the schema
```
Two tables go beyond the original list: `money_requests` for the request-money feature, and `saved_billers` so one biller can be saved with different consumer numbers.

History queries use the composite indexes on account, time and ID, with cursor pagination, so page 100 costs the same as page 1.
