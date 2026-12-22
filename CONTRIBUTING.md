# Contributing

## Set up
Install Git (`xcode-select --install` on macOS, or [git-scm.com](https://git-scm.com/downloads)), then follow the quick start in the README.

## Branches
- `main` is always releasable. Changes arrive only through pull requests with green checks.
- Branch from `main`: `feat/card-limits`, `fix/transfer-deadlock`, `docs/threat-model`. Keep branches short-lived and squash or rebase them.
- Use a `develop` branch only if several people need a shared staging branch.

## Commits
[Conventional Commits](https://www.conventionalcommits.org): `type(scope): summary`. Types: `feat`, `fix`, `docs`, `test`, `refactor`, `perf`, `build`, `ci`, `chore`. Commit each completed module separately.

## Before you push
```bash
cd backend && npm run lint && npm run typecheck && npm run test:coverage
cd ../ios && swift test
```
After changing an endpoint, run `npm run docs:generate`. After adding iOS files outside Xcode, run `python3 ios/scripts/generate_xcodeproj.py`.

## Review checklist
1. Is the change correct when two requests arrive at once, or the network fails half way?
2. Does every query include the owner's `userId`?
3. Does money move only through `post()` in `ledger.service.ts`, in integer paise?
4. Could a log line, error, notification or widget show something private?
5. Do tests fail without the change?
6. Does the screen work with VoiceOver, the largest text size and dark mode?

## Create the GitHub repository
```bash
gh auth login
gh repo create NovaBank --private --source . --push
```
Then in Settings: protect `main`, require the Backend, iOS and Security checks, and turn on secret scanning and private vulnerability reporting.

## Secrets
Never commit `.env`, `.p8`, `.p12` or `Local.xcconfig`; they are git-ignored. Production secrets live in Render. The workflows need no repository secrets. If a secret is ever committed, revoke it first and clean the history second.

## Releases
Versions follow [SemVer](https://semver.org). Update `MARKETING_VERSION` in `ios/NovaBank-iOS/Config/Shared.xcconfig`, then:
```bash
git tag -a v1.0.0 -m "NovaBank 1.0.0" && git push origin v1.0.0
```
