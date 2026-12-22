# Environment variables

The API checks these at start and stops with a clear message if one is wrong. It never prints values.

| Variable | Required | Default | Purpose |
|---|---|---|---|
| `DATABASE_URL` | Yes | | PostgreSQL connection |
| `REDIS_URL` | Yes | | Rate limits, cache, single-use tokens |
| `JWT_ACCESS_SECRET` | Yes | | Signs tokens. 32+ characters |
| `OTP_HMAC_SECRET` | Yes | | Hashes one-time codes. Must differ from the JWT secret |
| `NODE_ENV` | | `development` | `production` on Render |
| `PORT` | | `4000` | |
| `PUBLIC_BASE_URL` | | `http://localhost:4000` | Shown in the API docs |
| `DEMO_MODE` | | `true` | Returns OTP codes in responses. If `false`, nobody receives a code |
| `ACCESS_TOKEN_TTL_SECONDS` | | `900` | |
| `REFRESH_TOKEN_TTL_DAYS` | | `7` | Sliding |
| `SESSION_ABSOLUTE_TTL_DAYS` | | `30` | Hard end of a session |
| `REVIEW_THRESHOLD_MINOR` | | `5000000` | Transfers from this amount are held first |
| `REVIEW_HOLD_SECONDS` | | `30` | |
| `CORS_ORIGINS` | | none | Browser origins, comma-separated. Not needed for the app |
| `TRUST_PROXY_HOPS` | | `0` | Proxies in front of the API. `1` on Render. Too high lets clients fake their IP |
| `AI_API_KEY`, `AI_MODEL` | | off | Optional AI summary through the Anthropic API |
| `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_BUNDLE_ID`, `APNS_PRIVATE_KEY`, `APNS_ENV` | | off | Optional push. Write line breaks in the key as `\n` |

Tests use `TEST_DATABASE_URL` and `TEST_REDIS_URL`, and refuse any database whose name does not end in `_test`. `SEED_PASSWORD` and `SEED_PIN` change the demo credentials.

## iOS
Set in `ios/NovaBank-iOS/Config`. Personal values go in `Local.xcconfig`, which is git-ignored.

| Setting | Purpose |
|---|---|
| `NOVABANK_API_BASE_URL` | API address. Write `//` as `/$()/`, because `//` starts a comment |
| `NOVABANK_BUNDLE_ID` | Your own bundle ID |
| `DEVELOPMENT_TEAM` | Your team ID |
| `NOVABANK_ENTITLEMENTS` | Use `Config/NovaBank-Full.entitlements` with a paid team |
