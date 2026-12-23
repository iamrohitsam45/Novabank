# Development progress

Last updated: 23 December 2026

## Verification status
Only results that were actually observed are listed as passed.

| Check | Environment | Result |
|---|---|---|
| Backend type check and lint | Node 22 | Passed |
| Backend tests | PostgreSQL 16, Redis | **91 of 91 passed**, about 94% line coverage |
| Payment race tests, repeated 12 times | Same | Passed each time after the deadlock fix |
| Production build, seed, start, graceful stop | Same steps as the Dockerfile, without Docker | Passed |
| Production dependency audit | npm | 0 known vulnerabilities |
| Migration matches the Prisma schema | Prisma schema engine | Identical |
| Swift logic: domain, data, networking, all ViewModels | Swift 6.0.3 on Linux, strict concurrency | **73 of 73 passed**, 3 of them against the running backend |
| SwiftUI app and widget sources | Type-checked on Linux against hand-written stand-ins for Apple's frameworks | No errors |
| App in Xcode | iPhone 17 Pro simulator, demo server | Builds and runs. Sign-in, transfer, card freeze, spending and log out worked by hand on 23 December 2026 |
| Xcode project file | Parsed and cross-checked | Consistent |
| GitHub workflows | actionlint | Valid, never run |

## Not verified yet
| Item | Why | What to do |
|---|---|---|
| App against the real backend | Only the demo server was used in the simulator | Start Docker Compose, turn off `-demoServer`, sign in |
| `KeychainStore`, `PBKDF2Hasher`, `SecureEnclaveSigner`, `SwiftDataCache` | Compiled in Xcode, but their tests have not been run | Run `PlatformTests`, then the device checklist |
| UI and snapshot tests | Not run yet | Command-U in Xcode |
| Still screenshots | Not captured yet. The README has a recording | `ios/scripts/capture_screenshots.sh` |
| Real-time client | Packet parsing and the message exchange with the server are tested, but Swift on Linux cannot open WebSockets | Run the `LiveServer` tests on a Mac |
| Docker image and Compose | The image registry was not reachable | `docker compose up --build` |
| `prisma migrate deploy` | Its engine could not be downloaded. The SQL was applied with `psql` | Runs with Docker Compose or CI |
| Render, TestFlight, APNs, AI provider | Need your accounts or keys | See the deployment guides |

## Phases
| Phase | Status |
|---|---|
| 1 Environment and repository | Done |
| 2 Database and backend foundation | Done |
| 3 Authentication and security | Done. Biometric parts await a device |
| 4 iOS architecture and design system | Written, builds in Xcode |
| 5 Dashboard and accounts | Backend done, app runs in the simulator |
| 6 Transfers and ledger | Backend done, app runs in the simulator |
| 7 Transactions and cards | Backend done, app runs in the simulator |
| 8 Analytics, budgets, goals | Backend done, app runs in the simulator |
| 9 Bills and notifications | Backend done, app runs in the simulator. APNs needs a key |
| 10 Widgets, Live Activity, App Intents | Written, builds in Xcode. Not exercised yet |
| 11 Offline support and insights | Logic tested, app runs in the simulator |
| 12 Testing, security review, performance | Backend and logic done. Simulator tests and profiling open |
| 13 GitHub, CI/CD, deployment | Files ready, nothing pushed or deployed |
| 14 Documentation | Done, except still screenshots |

## Differences from the brief
- **Combine** is not used. Observation and `AsyncStream` cover its role.
- **Custom navigation bars** are a shared style on the system bar, which keeps the back gesture and accessibility.
- **Two extra tables**: `money_requests` and `saved_billers`.
- **Module commits** group finished files. They were made in one working session.
