# NovaBank

A simulated digital bank: a SwiftUI iPhone app, a Node.js API and a double-entry ledger in PostgreSQL.

> **This is a portfolio project, not a bank.** It holds no licence or certification, connects to no real bank and moves no real money. Do not enter real bank details or a password you use elsewhere.

## What it demonstrates

| Area | Highlights |
|---|---|
| Payments | Double-entry ledger, exactly-once transfers through idempotency keys, row locks tested with racing requests, balances rebuilt and checked from ledger entries |
| Security | Argon2id, 15-minute access tokens, refresh rotation with theft detection, single-use confirmation for each payment, biometric confirmation signed by the Secure Enclave |
| iOS | Swift 6 strict concurrency, MVVM with Clean Architecture, coordinator navigation, encrypted offline cache, widgets, Live Activity, App Intents |
| Quality | 91 backend tests on real PostgreSQL and Redis, 72 Swift tests (3 against a live backend), API docs generated from the route table |

## Quick start

You need Docker, Node.js 22.12 or later, and Xcode 16 or later.

```bash
# 1. Backend
cd backend
cp .env.example .env
# Put a different value in JWT_ACCESS_SECRET and OTP_HMAC_SECRET (run twice):
openssl rand -hex 32
docker compose up -d --build            # API on http://localhost:4000, docs on /docs
docker compose exec api node dist/prisma/seed.js

# 2. App
open ../ios/NovaBank-iOS/NovaBank.xcodeproj   # choose an iPhone simulator, press Run
```

No backend at hand? In Xcode, choose Product > Scheme > Edit Scheme > Run > Arguments and tick `-demoServer`. The app then uses a small in-memory server.

### Demo sign-in

| Email | Password | PIN |
|---|---|---|
| aarav@demo.novabank.app | `DemoPass2026` | `246810` |
| diya@demo.novabank.app | `DemoPass2026` | `246810` |
| kabir@demo.novabank.app | `DemoPass2026` | `246810` |

All three are fictional. The one-time code is shown in the app because no SMS provider is connected.

## Repository

```text
ios/                 iOS app, widget extension, Swift package for fast tests, scripts
backend/             Express API, Prisma schema, migrations, seed, tests, generated API docs
infrastructure/      Render blueprint
docs/                Guides below
.github/             CI workflows, issue and pull request templates
```

## Documentation

- [Architecture, diagrams and decisions](docs/architecture.md)
- [Database and ER diagram](docs/database.md)
- [API guide](docs/api.md), [OpenAPI](backend/docs/openapi.json), [Postman collection](backend/docs/NovaBank.postman_collection.json)
- [Threat model](docs/threat-model.md) and [security review](docs/security-review.md)
- [Testing](docs/testing.md) and [Instruments profiling](docs/profiling.md)
- [Deploy the backend to Render](docs/deployment-backend.md) and [the app to TestFlight](docs/deployment-ios.md)
- [Environment variables](docs/environment.md) and [troubleshooting](docs/troubleshooting.md)
- [Demonstration script](docs/demo.md) and [interview preparation](docs/interview-prep.md)
- [Progress, verification status and blockers](DEVELOPMENT_PROGRESS.md)

## Known limitations

- **Demo codes only.** OTPs are returned in API responses. Real delivery needs an SMS or email provider.
- **Push and universal links need a paid Apple team.** Without one, the app shows local notifications while connected and opens `novabank://` links.
- **Hindi is partial.** Navigation and common actions are translated. Longer text and server messages are English.
- **One currency.** Everything is INR, with months and days counted in Indian time.
- **Real-time events assume one API instance.** Several instances need the Socket.IO Redis adapter.
- **No certificate pinning.** See the security review for this and other accepted risks.

## Possible next steps

Scheduled and recurring payments, statement export as CSV, a Socket.IO Redis adapter, signing-key rotation, OpenTelemetry tracing, iPad layouts, full Hindi localisation.

## Licence

[MIT](LICENSE)
# Novabank
