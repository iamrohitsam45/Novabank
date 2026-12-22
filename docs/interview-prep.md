# Interview preparation

## Thirty seconds
"NovaBank is a simulated bank I built to work on the hard parts of a finance app: what happens when the network drops during a payment, when two payments race, or when a token is stolen. The app is SwiftUI on Swift 6 with strict concurrency. The backend is TypeScript with a double-entry ledger in PostgreSQL."

Be ready to say how you built it, including where you used AI assistance, and to change any part of it live. Read the four files at the end until you can explain every line.

## iOS questions

**Why Clean Architecture for an app this size?** ViewModels and networking import no UI framework, so the logic tests run in about a second without a simulator. The cost is more files, plus DTOs and mappers.

**How do you stop several token refreshes at once?** `SessionStore` is an actor that keeps the running refresh as a `Task`. Later callers await the same task. It is unstructured, so cancelling the first request does not cancel it for the rest. It matters because the server treats a reused refresh token as theft. A test sends 20 parallel requests and expects one refresh.

**Actors are reentrant. Where does that matter here?** After `await task.result`, the state may have changed, for example the user signed out. So the code checks that `refreshTask` is still the same task before saving. Without that, a sign-out could be undone.

**What happens if the connection drops during a payment?** Nobody knows if it went through. `PaymentFlow` shows an "uncertain" state and keeps the same idempotency key, so trying again returns the original result. Only a clear answer creates a new key.

**Why not just trust Face ID?** `LAContext` returns a Boolean on the device, which a modified app can fake. For payments, Face ID unlocks a Secure Enclave key that signs a server nonce. `.biometryCurrentSet` makes the key unusable if someone adds their own face.

**`@Observable` or `ObservableObject`?** Observation tracks the properties a view reads, so fewer views update, and there is no `@Published`. It needs iOS 17, which is the minimum target.

**What did Swift 6 change for you?** Data races became compile errors. UI state is on the main actor, shared state is in actors, entities are `Sendable` structs.

**How is offline handled?** Reads are cached, encrypted with AES-GCM under a Keychain key, and labelled with their time. Payments are never queued, because the balance or the user's intent may have changed by the time they would run.

**What do you not claim?** iOS has no public way to block a screenshot. The app covers itself in the app switcher and during recording.

## Backend questions

**Why double-entry?** Every movement has two sides that must match, so an error shows up as an imbalance. Balances can be rebuilt from history.

**How do you prevent overdrafts under load?** Lock the account rows, then check the balance, then post, all in one transaction. A `CHECK` constraint is the last line. The test fires 12 transfers when only 3 can succeed.

**Tell me about a hard bug.** The race test failed now and then with a 500. Declined payments insert a row that references both accounts, and PostgreSQL checks foreign keys with a lock, in column order. My transfers locked in ID order with `FOR UPDATE`, which blocks those checks, so the two could deadlock. `FOR NO KEY UPDATE` protects balances without blocking them. I added a regression test that mixes declines and transfers.

**Why put the idempotency key in PostgreSQL?** It has to commit together with the payment. A duplicate that arrives in parallel waits on the unique index, then gets the stored response.

**JWTs are stateless. Why look up the session?** So signing out a device works immediately. It costs one primary-key read.

**How would it scale?** Read replicas for history, a Redis adapter for sockets, partitioned ledger entries, and a queue for notifications. The first bottleneck would be locks on one very busy account, which could be split into sub-accounts.

**What is missing for a real bank?** Licensing, KYC, fraud checks, real OTP delivery, key management in an HSM, an independent audit, reconciliation with outside systems, disaster recovery drills.

## Connect it to your experience
- MyTelenet Dashboard and Billing modules: compare how state, errors and stale data were handled there and here.
- Your VoiceOver work: show the spoken amounts, hidden-balance labels and chart descriptions.

## Know these files
1. `ios/NovaBank-iOS/Domain/UseCases/PaymentFlow.swift`
2. `ios/NovaBank-iOS/Core/Networking/SessionStore.swift`
3. `backend/src/services/money-operation.ts`
4. `backend/src/services/transfer.service.ts`

## CV wording
Use numbers you can reproduce in front of someone:
- Built a simulated banking app in SwiftUI and Swift 6 (MVVM, Clean Architecture) with a TypeScript and PostgreSQL backend.
- Designed exactly-once payments with idempotency keys and a double-entry ledger, tested with concurrent requests.
- Implemented refresh-token rotation with theft detection and biometric payment confirmation backed by the Secure Enclave.
