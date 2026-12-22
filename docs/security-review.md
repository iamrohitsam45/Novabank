# Security review

A self-review of version 1.0.0, December 2026. It is not an independent audit or penetration test.

## Checked, with evidence
| Control | Evidence |
|---|---|
| Hashing: Argon2id, 19 MiB, 2 passes | `security/crypto.ts`, test "stores only hashes" |
| Token rules: expired, unsigned, wrong key, wrong purpose | `auth.test.ts` |
| Rotation, reuse detection, parallel refresh | `auth.test.ts`, `NetworkingTests.swift` |
| Object-level access | Tests on accounts, statements, transactions, receipts, goals, notifications |
| Single-use, session-bound payment confirmation | `transfers.test.ts` |
| Exactly-once and no overdraft under concurrency | `transfers.test.ts` |
| Rollback after a mid-payment failure | `transfers.test.ts` |
| Production dependencies | `npm audit --omit=dev`: 0 known vulnerabilities on 22 December 2026 |
| No secrets in the repository | `.env` ignored, Gitleaks in CI |

## Found and fixed during development
1. **Deadlock between declined payments and transfers.** Foreign-key checks took locks in a different order. Some requests failed with a 500, though no money was lost. Fixed with `FOR NO KEY UPDATE` and a regression test.
2. **Requests waiting on a shared token refresh got the wrong error.** When the refresh was rejected, only the first caller was told the session had ended. Fixed in `SessionStore`.
3. **Two vulnerable indirect dependencies** (`mysql2`, `effect`) came with the Prisma CLI. Pinned to patched versions through `overrides`.

## Accepted for a portfolio project
| Gap | What a real bank would do |
|---|---|
| OTP codes appear in API responses | SMS, email or authenticator delivery |
| Registration reveals whether an email is taken | Same answer for all, then an email |
| One signing key, no rotation | Asymmetric keys with key IDs, in an HSM or KMS |
| No certificate pinning | Pin the public key, with a rotation plan |
| No jailbreak detection or app attestation | App Attest, server-side risk scoring |
| Personal data is not encrypted per column | Field-level encryption |
| Audit log is append-only but not chained | Write-once storage or hash chaining |
| API docs are public | Restrict to staff networks |

## Not verified yet
The code that uses the Secure Enclave, Keychain, Face ID, the privacy shield and screen-recording detection has not been run on a device. Work through "On a real iPhone" in the [testing guide](testing.md) before relying on it.
