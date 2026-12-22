# Demonstration (about 8 minutes)

**Before:** start the stack, seed it, and open the app in two simulators, signed in as Aarav and Diya. Keep `/docs` open in a browser.

1. **Sign in.** Show the OTP for a new device. Mention that the refresh token is single use.
2. **Home.** Hide balances. Pull to refresh.
3. **Send ₹250 to Diya.** Enter a wrong PIN first: nothing is sent. Then the right one. Diya's screen updates by itself.
4. **Pay twice on purpose.** In Postman, send one transfer twice with the same `Idempotency-Key`. Show the same ID and `Idempotent-Replayed: true`.
5. **Send ₹50,000.** It goes into review: available balance drops, ledger balance does not. Lock the phone to show the Live Activity.
6. **Freeze the card**, then try a demo payment. It is declined and appears in history as failed, with no ledger entries.
7. **Spending.** Touch the charts, open Insights, and search "food over 500 last month".
8. **Airplane Mode.** Data stays, clearly labelled. Payments are refused, not queued.
9. **Prove the books.** Run `npm run ledger:verify`: every balance rebuilt from entries, all matching.
10. **End a session.** From Aarav's Signed-in devices, sign out another device and watch it lock out at once.

**If something fails:** run the app with `-demoServer`. Every step except 3's second phone, 4, 5, 9 and 10 still works.
