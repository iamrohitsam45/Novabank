# NovaBank

A simulated digital bank for iPhone, built with SwiftUI and Swift 6 on a TypeScript API and a double-entry PostgreSQL ledger. It focuses on the hard parts of a finance app: dropped connections, duplicate payments, racing requests and stolen tokens.

> **A portfolio project, not a bank.** No licence, no real accounts, no real money. Do not enter real bank details or a password you use elsewhere.

<p align="center">
  <img src="docs/media/novabank-demo.gif" width="270" alt="NovaBank in the iPhone simulator: sending money with a PIN, freezing a card, viewing spending charts and logging out">
</p>
<p align="center"><em>Sending money, freezing a card, browsing transactions and spending. Shown at double speed with the built-in demo server.</em></p>

## Features

- **Accounts:** savings and current accounts, hidden balances, PDF statements
- **Payments:** transfers, beneficiaries, money requests, bills and receipts, each confirmed with a PIN or Face ID
- **Cards:** fictional virtual cards with freeze, limits, and online and international controls
- **Planning:** spending charts, budgets, savings goals, insights and plain-language transaction search
- **Security:** one-time codes for new devices, automatic lock, signed-in device list, app-switcher privacy cover
- **Apple platform:** widgets, Live Activity for transfers in review, Siri Shortcuts, Spotlight, deep links, light and dark mode, VoiceOver support

## Engineering highlights

| Area | What it does |
|---|---|
| **Exactly-once payments** | The idempotency key commits in the same database transaction as the payment. After a lost response, the app retries with the same key |
| **Double-entry ledger** | Every payment is one debit and one credit. The database rejects unbalanced entries, and balances can be rebuilt from history |
| **Safe under load** | Row locks in a fixed order, tested with racing transfers that must never overdraw or deadlock |
| **Session security** | Argon2id, 15-minute access tokens, single-use refresh tokens with theft detection |
| **Biometric payments** | Face ID unlocks a Secure Enclave key that signs a server challenge, so the app cannot just claim success |
| **Offline reading** | Encrypted cache, clearly labelled as out of date. Payments are never queued |

## Tech stack

| | |
|---|---|
| **iOS** | Swift 6 strict concurrency, SwiftUI, Observation, SwiftData, Swift Charts, WidgetKit, ActivityKit, App Intents, CryptoKit. iOS 17+, no third-party packages |
| **Backend** | Node.js 22, Express 5, TypeScript, Prisma, PostgreSQL 16, Redis, Socket.IO, Zod |
| **Quality** | Jest, Supertest, Swift Testing, XCTest, GitHub Actions, Docker |

```mermaid
flowchart LR
  V[SwiftUI views] --> VM[ViewModels] --> R[Repositories] --> N[Networking]
  N -- HTTPS --> A[Express API]
  A --> P[(PostgreSQL ledger)]
  A --> C[(Redis)]
  A -. live events .-> N
```

## Run it

### App only
Needs Xcode 16 or later. No backend required.

1. Open `ios/NovaBank-iOS/NovaBank.xcodeproj`.
2. Go to **Product > Scheme > Edit Scheme > Run > Arguments** and tick `-demoServer`.
3. Choose an iPhone simulator and press **Cmd+R**.

### With the backend
Also needs Docker.

```bash
cd backend
cp .env.example .env
openssl rand -hex 32    # run twice: one value each for JWT_ACCESS_SECRET and OTP_HMAC_SECRET in .env
docker compose up -d --build
docker compose exec api node dist/prisma/seed.js
```

The API runs on `http://localhost:4000`, with interactive docs at `/docs`. Untick `-demoServer` and run the app again.

### Demo sign-in

| Email | Password | PIN |
|---|---|---|
| `aarav@demo.novabank.app` | `DemoPass2026` | `246810` |
| `diya@demo.novabank.app` (backend only) | `DemoPass2026` | `246810` |
| `kabir@demo.novabank.app` (backend only) | `DemoPass2026` | `246810` |

All three people are fictional. One-time codes appear in the app, because no SMS provider is connected.

## Tests

```bash
cd ios && swift test                      # 73 tests: domain, networking, ViewModels
cd backend && npm ci && npm run test:coverage   # 91 tests, needs PostgreSQL and Redis
```

Setup for the backend, simulator and device tests is in the [testing guide](docs/testing.md). [Development progress](DEVELOPMENT_PROGRESS.md) lists what has and has not been verified.

## Project structure

```text
ios/                 App, widgets, tests and a Swift package for fast logic tests
backend/             API, database schema, migrations, demo data, tests, generated API docs
infrastructure/      Render blueprint
docs/                Guides
.github/             CI workflows and templates
```

## Documentation

| Topic | Guides |
|---|---|
| **Design** | [Architecture and decisions](docs/architecture.md) · [Database](docs/database.md) · [API](docs/api.md) · [OpenAPI](backend/docs/openapi.json) · [Postman](backend/docs/NovaBank.postman_collection.json) |
| **Security** | [Threat model](docs/threat-model.md) · [Security review](docs/security-review.md) · [Policy](SECURITY.md) |
| **Quality** | [Testing](docs/testing.md) · [Profiling](docs/profiling.md) · [Troubleshooting](docs/troubleshooting.md) |
| **Shipping** | [Backend on Render](docs/deployment-backend.md) · [TestFlight](docs/deployment-ios.md) · [Environment variables](docs/environment.md) |
| **Taking part** | [Contributing](CONTRIBUTING.md) · [Demo script](docs/demo.md) |

## Known limitations

- Not deployed. One-time codes are demo only, returned by the API.
- Push notifications, universal links and TestFlight need a paid Apple developer account.
- Hindi covers navigation and common actions. Everything else is English.
- All amounts are in INR, and months follow Indian time.
- Live events assume one API instance, and there is no certificate pinning.

**Next:** scheduled payments, CSV statements, signing-key rotation, tracing, iPad layouts, full Hindi.

## Licence

[MIT](LICENSE)
