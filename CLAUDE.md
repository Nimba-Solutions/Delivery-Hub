# Delivery Hub — Claude Code Rules

Unlocked Salesforce package, `delivery` namespace. Contributor rules: `CONTRIBUTING.md` and `docs/CONTRIBUTING.md`. Install, seed, and scratch-org path: `docs/DELIVERY-HUB-PLAYBOOK.md` (read it before creating or deploying to an org; the obvious commands report false success on Windows).

## Hard gates
- **Branch and PR always. Never commit or push directly to main.** A direct push also skips the PMD and Apex test checks. Checkouts may hold another session's uncommitted work, so start new work in a git worktree, and never run parallel git operations on one branch.
- **Never cut or ship a package without the maintainer's explicit go ("cut it" / "ship it").** Merging to main is cutting a package: `beta_create.yml` runs on every push to main that touches `force-app/`, `unpackaged/`, or `datasets/` and uploads a beta version. So do not merge a PR, and do not dispatch `beta_create.yml`, `beta_promote.yml` (production promote), or `package_install.yml` (installs into a real org), unless told to in this session. Opening a PR and getting CI green is the stopping point.
- **Never run DML against a production or subscriber org unless explicitly asked.** Sandbox or scratch org first. Confirm the org alias before every `sf` / `cci` command and pass `-o <alias>` explicitly.
- **This repository is public.** No client or company names, people's names, rates, org usernames, org URLs, or record IDs in code, comments, docs, test data, commit messages, PR text, or this file. Use neutral placeholders ("Acme", "the subscriber org").
- **Never fabricate realistic financial data, statistics, or quotes.** Use obviously placeholder values and flag them.

## Org Aliases
- `nimba` — subscriber sandbox; invoices are generated here, so treat its data as real.
- `dh-prod` — the Delivery Hub product org, separate from the sandbox. It is not a scratch-capable Dev Hub; the playbook says which Dev Hub alias to use.
- Production subscriber org aliases are local to the maintainer's machine (`sf alias list`) and are deliberately not recorded here.
- Namespace and prefix behavior differs across these orgs. Use the `delivery__` prefix when running anonymous Apex on a subscriber org.

## Salesforce Development Rules
- After any Apex change, run the related tests locally before pushing to CI when possible. LWC unit tests: `npm run test:lwc`.
- LWC templates do not support ternary expressions — use getters.
- `WITH USER_MODE` breaks in namespaced package test context — use `WITH SYSTEM_MODE`.
- `AuraHandledException.getMessage()` returns a generic message in a managed package — never assert on the message.
- Use `getLocalName()`, not `getName()`, for field/object API names in managed package context.
- LWC boolean `@api` props cannot default to `true` (LWC1503) — use an inverted prop name.
- When making an Apex class `global`, every inner class used as a return or parameter type must also be `global`.
- Use DateTime stamps, not Booleans, for feature toggles (`EnableXDateTime__c` pattern).
- When deploying LWC to scratch orgs, use `cci task run deploy` (handles namespace tokens), not raw `sf project deploy`.

## Picklists
- New picklist fields use a `GlobalValueSet` reference from day one (`<valueSetName>`), never an inline `<valueSetDefinition>`. Unlocked packages do not reliably propagate new values added to restricted inline picklists on subscriber upgrades (SF Known Issue `a028c00000qPzYUAA0`), and Salesforce blocks retrofitting a GVS onto an existing inline-defined field ("Cannot change which global value set this picklist uses").
- Existing inline-defined picklists stay `<restricted>false</restricted>`. That includes SyncItem `StatusPk__c` (unrestricted since 2026-04-23).
- There is no runtime picklist-allowlist enforcement. `DeliverySyncItemTriggerHandler.onBeforeInsertOrUpdate` is a documented no-op (deprecated 2026-04-26: GVS seed data was not reliably present across orgs and beta_create kept failing on empty-describe paths). Salesforce will accept any value, so Apex services must pass safe, known picklist values themselves; `TestDataFactory` defaults to compliant values for the same reason. Background: `docs/PICKLIST_INTEGRITY.md`.

## CI/CD Rules
- The CI scanner uses `engine: pmd` only (`pmd-rules.xml`) — ESLint engines ignore project config; LWC lint runs locally.
- Inline `/* eslint */` comments get stripped before commit — put ESLint settings in the config file (`force-app/main/default/lwc/.eslintrc.json`).
- The `install-beta` job is known to fail on a DeliveryHubSite error. It does not block: a beta is safe to promote when `upload-beta` passes.
- Do not manually trigger `beta_create.yml` — it runs automatically on merge to main.
- Each PR check and each manual trigger uses 2 scratch orgs. Batch related fixes into fewer PRs.
- `UNABLE_TO_LOCK_ROW` failures in CI are scratch-org contention — re-run the job.
- `sfdx-version` is pinned to the same value in `feature_test.yml`, `beta_create.yml`, and `beta_promote.yml`. Change all three together or not at all.

## Workflow Discipline
- Do not start building before the user confirms the approach.
- When the user shares content for review, read it first — do not immediately start coding.

## Report Metadata Patterns
- Use `$` not `.` for field references: `WorkLog__c$HoursLoggedNumber__c`
- Custom report types get a `__c` suffix
- `enableReports=true` is required on the custom object
- You cannot change `reportType` on an existing report — use a new DeveloperName
- The element is `criteriaItems` (not `criterias`), and `booleanFilter` goes before `criteriaItems`
