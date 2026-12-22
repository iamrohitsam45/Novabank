## What and why

## How it was tested

## Checklist
- [ ] Title follows Conventional Commits, for example `feat(cards): add limits`
- [ ] Tests cover the change, including failure cases
- [ ] No secrets, personal data or real bank details
- [ ] Amounts are integer paise; money moves only through `ledger.service.ts`
- [ ] New queries include the owner's `userId`
- [ ] Money endpoints are declared `money: true`
- [ ] UI checked with VoiceOver, the largest text size and dark mode
- [ ] Docs updated (`npm run docs:generate` for API changes)
