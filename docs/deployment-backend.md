# Deploy the backend to Render

**Status: not deployed.** The blueprint is ready but has not been run. You need a Render account and a GitHub copy of this repository. Free plans have limits (sleeping services, expiring databases) that change, so read what Render shows before confirming.

## Steps
1. Push the repository to GitHub (see [CONTRIBUTING](../CONTRIBUTING.md)).
2. In Render: **New > Blueprint**, choose the repository and the file `infrastructure/render.yaml`. It creates the Docker web service, PostgreSQL 16 and a Redis-compatible Key Value store, and generates both secrets.
3. Leave `AI_API_KEY` empty unless you want AI summaries.
4. Confirm. The container applies migrations, then starts.
5. If Render gives you a different address, update `PUBLIC_BASE_URL`, `Config/Release.xcconfig`, `Config/NovaBank-Full.entitlements` and `webHosts` in `App/DeepLink.swift`.
6. Load demo data once. In the service's **Shell**: `node dist/prisma/seed.js`. If your plan has no shell, run it from your computer with the database's external URL (add your IP to its allow list first, and remove it after).

## Verify
```bash
curl https://<your-service>.onrender.com/api/v1/health/ready
```
Expect `{"status":"ready","database":"up","redis":"up"}`. Then run the **Deployment check** workflow in GitHub Actions, sign in through `/docs`, and send a small transfer.

## Operations
- **HTTPS:** Render provides and renews certificates. The API sends HSTS. Release builds of the app refuse plain HTTP.
- **Health checks:** Render polls `/health` (process only), so a short database outage does not restart a healthy service. Point alerts at `/health/ready`.
- **Logs:** JSON lines with request IDs, tokens and passwords redacted. Every response carries `X-Request-Id`, and errors repeat it in the body: search for it in Render's log view.
- **Migrations:** they run on each start and take a lock. Make destructive changes in two releases: stop using the column, then drop it.
- **Roll back:** Render > Deploys > Rollback. Migrations are not reversed, which is why they should stay backward compatible.
- **Rotate secrets:** changing `JWT_ACCESS_SECRET` ends access tokens at once. Apps refresh by themselves.

## Backups
Paid databases on Render have managed backups: check the retention of your plan. In addition:
```bash
pg_dump "$DATABASE_URL" --format=custom --file=novabank-$(date +%F).dump
createdb restore_test && pg_restore --dbname=restore_test --no-owner novabank-<date>.dump
DATABASE_URL=postgresql://localhost/restore_test npm run ledger:verify
```
A backup counts only once a restore passes the ledger check. Test this monthly.
