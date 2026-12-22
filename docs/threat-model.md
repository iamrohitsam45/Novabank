# Threat model

Scope: the iOS app, the API, PostgreSQL and Redis. Method: STRIDE over the assets below. The guidance used is OWASP MASVS and the OWASP API Security Top 10. Alignment is self-assessed, not certified.

**Assets:** account access, simulated money and ledger integrity, personal details, tokens, secrets.
**Trust boundaries:** phone to API, API to data stores, API to optional providers, app to widget container.
**Attackers considered:** someone with stolen credentials, a customer attacking other customers, a network attacker, someone holding an unlocked phone, a copied backup or database file.

| Threat | Example | Defences | Remaining risk |
|---|---|---|---|
| Password guessing | Credential stuffing | Argon2id, 5 tries then a 15-minute lock, IP limits, OTP on new devices, equal timing for unknown emails | Lockout can be used to annoy a known user |
| OTP guessing | Trying all codes | 5 attempts counted before checking, 5-minute life, bound to purpose, stored as HMAC | Demo mode shows the code to whoever knows the password |
| Access token theft | Leaked from a log | 15-minute life, checked against the session on each request, redacted logs, cannot make payments alone | Can read data until it expires or is revoked |
| Refresh token theft | Copied from a device | Keychain, this device only, single use. A second use revokes the session | Thief wins until the owner's app next refreshes |
| Unauthorised account access | Changing an ID in a URL | Owner is part of every query, others get 404, tests try it on each resource type | |
| Payment without consent | Unlocked phone, or a modified app | Fresh PIN or Secure Enclave signature for each payment, checked by the server, single use, bound to the session | Someone who also knows the PIN |
| Duplicate transfer | Double tap, retry after timeout | Unique key inserted in the payment's own transaction, app keeps the key while the outcome is unknown | Keys expire after 24 hours |
| Race conditions | Twelve parallel transfers | Row locks in fixed order, checks after locking, `CHECK` constraints, balance trigger | |
| Ledger tampering | A bug edits history | Append-only triggers, deferred balance check, verification script | A database superuser can disable triggers |
| Injection | SQL in the search box | Zod on every input, parameterised queries only | |
| Data leakage on the phone | App switcher, widgets, clipboard, Lock Screen | Privacy shield, amounts off by default in widgets, one-minute local clipboard, generic push text, AES-GCM cache | iOS has no public API to block a still screenshot |
| Data leakage from the API | Verbose errors, shared caches | Generic 500 with request ID, `no-store`, redaction, IDs masked in app logs | |
| Malicious links | `novabank://` from a web page | Links only navigate, IDs must be UUIDs, nothing opens before unlock, no link can fill in a payment | |
| Denial of service | Request floods | Limits per IP and user, 32 KB bodies, page size caps. If Redis fails, limits continue in memory and payments stop | No protection against large distributed attacks |
| AI data exposure | Personal data sent to a provider | Off by default, opt-in, monthly category totals only, key stays on the server | Totals are still financial information |
| Repudiation | "I did not send that" | Append-only audit log with request ID and IP | Not cryptographically chained |
