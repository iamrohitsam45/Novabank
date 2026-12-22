# Troubleshooting

| Problem | Cause and fix |
|---|---|
| `Invalid environment configuration` | A variable in `.env` is missing. The message names it. The two secrets must differ |
| Port 5432 or 6379 is in use | Another PostgreSQL or Redis is running. Stop it, or change the port in `docker-compose.yml` |
| `relation "users" does not exist` | Run `npm run db:migrate` |
| Tests: `Refusing to run tests against a non-test database` | The database name must end in `_test` |
| Seed says users already exist | It never overwrites. For a clean start: `docker compose down -v`, then start and seed again |
| `Cannot find module '.prisma/client'` or missing types | Run `npx prisma generate` |
| Money requests answer 503 | Redis is down. Payments stop on purpose, because a confirmation could otherwise be used twice |
| Always `429` | Wait a minute, or run `docker compose exec redis redis-cli flushall` locally |
| App says you are offline in the simulator | The backend is not running on port 4000. Check `curl localhost:4000/api/v1/health` |
| The same on a real iPhone | `localhost` is the phone itself. Set your Mac's address in `Local.xcconfig`, use the same Wi-Fi, allow Local Network |
| Signing: App Group is not available | The group name is taken. Choose your own (see the [iOS guide](deployment-ios.md)) |
| Signing: push or associated domains not supported | You are on a free team. Keep `Config/NovaBank.entitlements` |
| A new file does not compile into the app | Run `python3 ios/scripts/generate_xcodeproj.py`, then reopen the project |
| Snapshot tests fail the first time | They record references on the first run. Review the images and run again |
| Face ID option is missing | Simulator: Features > Face ID > Enrolled. Confirming payments with it needs a device with a Secure Enclave |
| Widgets say "Open NovaBank to start" | Open the app and unlock it once |
