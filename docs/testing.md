# Testing

## Backend
Tests need PostgreSQL and Redis. `docker compose up -d postgres redis` provides both and creates `novabank_test`.
```bash
cd backend && npm ci && npx prisma generate
DATABASE_URL=postgresql://novabank:novabank_local@localhost:5432/novabank_test npx prisma migrate deploy
npm run test:coverage
```
The database is real, not mocked, because locks, constraints and rollbacks are the things under test. After each payment and feature test, the ledger is rebuilt and compared with stored balances.

| File | Covers |
|---|---|
| `auth.test.ts` | OTP, lockout, rate limits, token rules, rotation, sessions, PIN, device-key signatures |
| `transfers.test.ts` | Ledger, declines, limits, authorization, idempotency, races, holds, rollback, database rules |
| `features.test.ts` | Accounts, statements, cards, goals, bills, analytics, notifications, deletion, sockets, jobs |
| `unit/` | Money, calendar, goal maths, identifiers, insights, search parsing |

## iOS logic
```bash
cd ios && swift test
```
Runs the domain, networking, repositories and every ViewModel in about a second. To run the app's real networking against your seeded local backend as well:
```bash
NOVABANK_API=http://localhost:4000 swift test --filter LiveServer
```

## iOS in the simulator
Press Command-U in Xcode, or:
```bash
xcodebuild test -project ios/NovaBank-iOS/NovaBank.xcodeproj -scheme NovaBank -destination 'platform=iOS Simulator,name=iPhone 16 Pro'
```
- **UI tests** use the in-app demo server and cover sign-in, registration, navigation, transfer, filtering, card freeze and log out.
- **Snapshot tests** record missing references on the first run and fail on purpose. Look at the images in `NovaBankTests/App/__Snapshots__`, run again, then commit them.
- **README screenshots:** `ios/scripts/capture_screenshots.sh`

## On a real iPhone
The simulator cannot prove these:
- [ ] Turn on Face ID in Security, lock the app, unlock with Face ID
- [ ] Confirm a payment with Face ID
- [ ] Add another face in Settings: biometric payment must stop working and the PIN must still work
- [ ] Start a screen recording: accounts must be covered
- [ ] Open the app switcher: the shield must show
- [ ] Send ₹50,000 to another person: the Live Activity counts down and finishes
- [ ] Widgets show no amounts until allowed, and hide them on the Lock Screen
- [ ] Turn on Airplane Mode: cached data is labelled and payments are refused
- [ ] VoiceOver and the largest text size on Home, Send money and Spending
