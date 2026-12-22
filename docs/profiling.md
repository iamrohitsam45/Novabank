# Profiling with Instruments

Profile a **Release** build on a real iPhone: Product > Profile (Command-I). Use a seeded backend so lists are long enough to matter.

## Leaks and allocations
1. Choose **Leaks**. Sign in, open and close Send money ten times, switch tabs, log out.
2. The Leaks track should stay green. For a leak, open Cycles & Roots.
3. In **Allocations**, press Mark Generation after each open and close. Growth should settle after the second round.
4. Filter for `Model` and `PaymentFlow`. After closing a screen, its count should return to the earlier value.

Look here first: `GoalsModel.moveFlow` (captures `self` weakly), `RealtimeClient.events` (must stop when the app locks), `AppDelegate.onOpenLink`.

## CPU
1. Choose **Time Profiler** and turn on Hide System Libraries.
2. Scroll the full transaction list. Unlock with the PIN.
3. PBKDF2 should run on a background thread and take well under a second. JSON decoding should not appear on the main thread.

## Smooth scrolling and responsiveness
1. Choose **Animation Hitches**, scroll Transactions and Spending quickly. Aim for under 5 ms of hitches per second.
2. Use the **SwiftUI** instrument to count body updates. Typing in search should not redraw every visible row.
3. **Hangs** should be empty above 250 ms.

## Concurrency
In **Swift Concurrency**, load Home with an expired access token. Many tasks should wait on one refresh.

## Launch, energy, network
**App Launch**: aim for a first frame under 400 ms. In Xcode's Energy gauge, the app should be idle on a still screen. In **Network**, returning to Home should not repeat calls without reason.

## Record results
| Date | Device, iOS | Measure | Result |
|---|---|---|---|
| | | | *Not measured yet* |

## Backend
```sql
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM transactions WHERE source_account_id = '<id>' ORDER BY created_at DESC, id DESC LIMIT 26;
```
Expect an index scan once the table is large. PostgreSQL correctly prefers a sequential scan on a tiny one.
