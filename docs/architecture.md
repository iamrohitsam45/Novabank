# Architecture

## Overview

```mermaid
flowchart LR
  subgraph Phone["iPhone"]
    V[SwiftUI views] --> VM[ViewModels]
    VM --> UC[Use cases and entities]
    VM --> RP[Repository protocols]
    RP -.implemented by.-> RI[Remote repositories]
    RI --> API[APIClient]
    RI --> OC[Encrypted SwiftData cache]
    API --> SS[SessionStore actor]
    SS --> KC[(Keychain)]
    W[Widgets and Live Activity] --> AG[(App Group snapshot)]
  end
  API -- HTTPS --> EX[Express routes]
  RT[RealtimeClient] -- WebSocket --> IO[Socket.IO]
  subgraph Server["Backend"]
    EX --> CT[Controllers] --> SV[Services]
    SV --> RE[Repositories]
    JB[Jobs] --> SV
    SV --> IO
  end
  RE --> PG[(PostgreSQL)]
  SV --> RD[(Redis)]
  SV -. optional .-> AP[APNs]
  SV -. optional, totals only .-> AI[AI provider]
```

## iOS layers

| Layer | Folder | Rule |
|---|---|---|
| Presentation | `Features`, `DesignSystem`, `App` | Views hold no logic. ViewModels are `@MainActor @Observable` and import no UI framework, so they run in `swift test` |
| Domain | `Domain` | Entities, repository protocols, validation and the payment flow. Depends on nothing else |
| Data | `Data`, `Core` | DTOs, mappers, endpoints, networking, Keychain, cache |

`AppContainer` is the only place that picks concrete types. `AppCoordinator` owns navigation: views push a `Route`, and `RouteView` maps routes to screens. Combine is not used, because Observation and `AsyncStream` cover every case here with less code.

## Sign-in

```mermaid
sequenceDiagram
  actor U as User
  participant A as App
  participant S as API
  participant D as PostgreSQL
  U->>A: Email and password
  A->>S: POST /auth/login with device ID
  S->>D: Check Argon2id hash and lockout
  alt New device
    S-->>A: OTP_REQUIRED and challenge ID
    U->>A: One-time code
    A->>S: POST /auth/verify-otp
  end
  S->>D: Create device session, store refresh token hash
  S-->>A: Access token (15 min) and refresh token (7 days)
  A->>A: Save tokens in Keychain, set up local PIN
  Note over A,S: Later, when the access token expires
  par Many requests at once
    A->>S: Request
    S-->>A: 401 TOKEN_EXPIRED
  end
  A->>S: One POST /auth/refresh (SessionStore actor)
  S->>D: Mark old token used, store new hash
  S-->>A: New token pair, waiting requests continue
  Note over S,D: If a used token is presented again, the whole session is revoked
```

## Money transfer

```mermaid
sequenceDiagram
  actor U as User
  participant A as App
  participant S as API
  participant R as Redis
  participant D as PostgreSQL
  U->>A: Review, then PIN or Face ID
  alt PIN
    A->>S: POST /auth/step-up with PIN
  else Biometrics
    A->>S: POST /auth/step-up/challenge
    S-->>A: Nonce
    A->>A: Secure Enclave signs the nonce after Face ID
    A->>S: POST /auth/step-up with signature
  end
  S-->>A: Step-up token (2 min, single use)
  A->>S: POST /transfers with Idempotency-Key and X-Step-Up-Token
  S->>D: BEGIN, insert idempotency key
  Note over S,D: A concurrent duplicate waits on the unique index
  S->>R: Consume step-up token
  S->>D: Lock both accounts in ID order
  S->>D: Check owner, status, balance, daily limit
  S->>D: Insert transaction, DEBIT and CREDIT entries, update balances
  S->>D: Store response and audit log, COMMIT
  Note over D: Trigger rejects the commit unless debits equal credits
  S-->>A: 201 and transaction
  S--)A: Socket event, app refreshes
```

Transfers of ₹50,000 or more to another person are held for 30 seconds first. The money leaves *available* but not *ledger* balance, and a job posts or returns it. This is what gives the Live Activity something real to show.

## Decisions and trade-offs

**The ledger is the truth, balances are projections.** Balances are stored on the account row for speed and updated in the same transaction. `npm run ledger:verify` rebuilds them from entries. The cost is a second place to keep correct, which is why the check exists and runs after every relevant test.

**Idempotency key in the same database transaction.** Storing it in Redis would be faster, but a crash between the two stores could pay twice or lose the record. One commit cannot.

**`FOR NO KEY UPDATE`, not `FOR UPDATE`.** Plain `FOR UPDATE` also blocks foreign-key checks. Under load, declined payments (which insert rows referencing both accounts) deadlocked with transfers. A stress test found it, and a regression test covers it.

**Pessimistic locks over serializable isolation.** Transfers on one account queue for a few milliseconds instead of failing and retrying. The cost is lower throughput on a single very busy account.

**The app decides whether an outcome is known.** After a timeout nobody knows if money moved. `PaymentFlow` keeps the same key in that case and says so, and creates a new key only after a clear answer.

**Biometrics never travel as "true".** Face ID unlocks a private key in the Secure Enclave, and the server checks its signature on a fresh nonce. A modified app cannot simply claim that Face ID passed.

**A database read on every request.** Checking the session row costs one primary-key lookup, and makes "sign out that device" immediate instead of up to 15 minutes late.

**One route table.** `route({...})` holds path, schema, access rules and handler. The router, OpenAPI file and Postman collection come from it, and the example responses are captured from the running API.

**No third-party iOS packages.** The Socket.IO messages the app needs are about 70 lines on `URLSessionWebSocketTask`. That avoids a dependency that is not ready for strict concurrency, at the cost of supporting only the packets used.

**A Swift package beside the Xcode project.** It compiles the same files, so logic tests run in under a second without a simulator, on Linux too.

**Money in JSON is an integer number.** Values stay far below 2^53, and the API refuses to serialise anything larger.
