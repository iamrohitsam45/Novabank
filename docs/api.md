# API guide

Interactive docs run at `/docs` on any instance. The files [`openapi.json`](../backend/docs/openapi.json) and [`NovaBank.postman_collection.json`](../backend/docs/NovaBank.postman_collection.json) cover all 71 endpoints with validation rules, error codes and captured example responses.

## Conventions
- Base path `/api/v1`, JSON only. Amounts are integers in paise and end in `Minor`.
- `Authorization: Bearer <accessToken>` on everything except sign-in and health.
- Lists return `{ items, nextCursor }`. Pass `cursor` to get the next page.
- Another customer's object returns `404`, the same as a missing one.

Errors always look like this:
```json
{ "error": { "code": "INSUFFICIENT_FUNDS", "message": "There is not enough available balance.", "requestId": "0b0c9f0e-..." } }
```

| Status | Meaning |
|---|---|
| 400 | Invalid input. `details` lists each field |
| 401 | `TOKEN_EXPIRED`: refresh. Anything else: sign in again |
| 403 | Wrong PIN, or a payment without fresh confirmation |
| 404 | Missing or not yours |
| 409 | Conflict, such as a reused idempotency key |
| 422 | Understood but declined, such as insufficient funds |
| 423 | Locked after five failures, for 15 minutes |
| 429 | Too many requests, see `Retry-After` |

## Making a payment
```bash
API=http://localhost:4000/api/v1
STEP_UP=$(curl -s $API/auth/step-up -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  -d '{"method":"PIN","pin":"246810"}' | jq -r .stepUpToken)
curl $API/transfers -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  -H "Idempotency-Key: $(uuidgen | tr A-Z a-z)" -H "X-Step-Up-Token: $STEP_UP" \
  -d '{"sourceAccountId":"<id>","destination":{"kind":"ACCOUNT_NUMBER","accountNumber":"NOVA1000000032"},"amountMinor":25000}'
```
Send the same key again and you get the first response with `Idempotent-Replayed: true`. Send it with a different body and you get `409`.

## Real-time events
Connect Socket.IO with `auth: { token }`. Events are `transaction.updated`, `notification.created` and `session.revoked`. They carry only an ID.

## Updating the docs
```bash
npm run docs:generate               # rebuild from the route table
npm run docs:generate -- --capture  # also record fresh responses. Changes data: use a disposable seeded database
```
