# Contributing to Delivery Hub

Thank you for wanting to help. The code is public under the [Business Source License 1.1](LICENSE.md). Each release becomes Apache 2.0 after four years.

This is the only contributor guide. If it disagrees with [CLAUDE.md](CLAUDE.md), follow `CLAUDE.md`.

---

## Get started

1. Fork the repository and clone your fork.
2. Install [CumulusCI](https://cumulusci.readthedocs.io/) and the Salesforce CLI. You need a Dev Hub that can create scratch orgs.
3. Create a scratch org:

   ```bash
   cci flow run dev_org --org dev
   cci org browser dev
   ```

On Windows, read the [test org playbook](docs/DELIVERY-HUB-PLAYBOOK.md) first. Some commands report success there when they failed.

---

## Branches and pull requests

- Start a branch from `main`. Name it `feat/<topic>`, `fix/<topic>`, `chore/<topic>`, `docs/<topic>` or `refactor/<topic>`.
- Never push to `main`. A direct push skips the checks.
- Write PR titles like `feat(board): ...` or `fix(invoice): ...`.
- One concern per PR. Each PR uses scratch orgs, so put related fixes together, but keep unrelated work apart.
- Fill in the PR template.
- **This repository is public.** No client names, people's names, rates, org addresses or record IDs, in code, docs, tests or commit messages. Use "Acme".
- Merging a change to `force-app/`, `unpackaged/` or `datasets/` builds a new beta package. Only a maintainer merges.

---

## What CI checks

| Check | What must pass |
|---|---|
| `feature-test` | The package deploys to a namespaced scratch org. The `DH` test suite passes, with at least 75% coverage |
| `apex-scan` | No PMD findings at severity 1 to 4. The rules start at `pmd-rules.xml`. `AvoidDebugStatements` is strictly enforced |

- **Add every new test class to the `DH` suite**, in `unpackaged/post/testSuites/DH.testSuite-meta.xml`. CI does not run a test that is not listed there.
- LWC lint and LWC tests run on your machine, not in CI. Use `npm run test:lwc`. Put lint settings in the config file, not in inline comments.
- Do not leave `console.log` in LWC code.
- Do not break public APIs, field API names, REST paths or metadata names.
- `UNABLE_TO_LOCK_ROW` failures come from the scratch org. Run the job again.
- `install-beta` is known to fail on a `DeliveryHubSite` error. It does not block a release when `upload-beta` passes.

---

## Apex

- Production classes start with `Delivery`. A test class is the class name plus `Test`.
- Names can have 40 characters at most, so keep production classes to 36.
- End names with `Service`, `Controller` or `TriggerHandler`, by what they do.
- When a class is `global`, every inner class it returns or accepts must be `global` too.
- Use `WITH SYSTEM_MODE`. `WITH USER_MODE` fails in the namespaced package tests.
- Use `getLocalName()`, not `getName()`, for field and object names.
- Use `Foo__c.SObjectType.getDescribe()`, not `Schema.getGlobalDescribe().get('Foo__c')`. The second returns null in the package.
- When you look up a permission set group by name, accept both forms: `'DeliveryHubAdmin'` and `'delivery__DeliveryHubAdmin'`.
- Never check the text of `AuraHandledException.getMessage()` in a test. It is generic in the package.
- Write ApexDoc with `@param` and `@return` on every `global` and `@AuraEnabled` method.

## LWC

- Component names start with `delivery`.
- Templates cannot use ternary expressions. Use a getter.
- A boolean `@api` property cannot default to `true`. Turn the name around, for example `disableX`.
- Add a short `@description` at the top of the `.js` file.

## Fields and metadata

- Read [docs/FIELD_NAMING.md](docs/FIELD_NAMING.md) before you name a field. PMD checks names.
- No new checkbox fields. Use a date and time field: a date means on, blank means off.
- Picklists on `__c` objects use a global value set from the first day. Picklists on `__mdt` types use an inline list. See [docs/PICKLIST_INTEGRITY.md](docs/PICKLIST_INTEGRITY.md).
- `<fieldManageability>` belongs only on `__mdt` fields.
- Custom settings cannot hold long text, picklists or lookups.
- A new settings field needs both a description and help text.
- On a new object, set `enableSharing`, `enableBulkApi` and `enableStreamingApi` to the same value.

## Permissions

- New fields and objects get no access by default. Add them to `DeliveryHubAdmin_App`, and to `DeliveryHubApp` if users need them.
- Put permissions in the permission sets, not in the groups.
- Add a new tab to the tab list of each app that should show it.

## Tests

- Build test data with `TestDataFactory`.
- Call `Test.calculatePermissionSetGroup()` before you check membership of a group.
- `WorkLog__c.RequestId__c` is required on insert.
- Use `Date.today()` in date tests, not fixed dates.
- Never use realistic money or client data. Use clear placeholders.

---

## Documentation

- A new object: update [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
- A new REST path: update [docs/PUBLIC_API_GUIDE.md](docs/PUBLIC_API_GUIDE.md).
- A changed screen or button: update the [user guide](docs/flow/confirmed-happy-path.md). Say so when a change is not released yet.
- [Design principles](docs/DESIGN_PRINCIPLES.md) explains why these patterns exist.

---

## Report a problem

Open a [GitHub issue](https://github.com/Nimba-Solutions/Delivery-Hub/issues) with the steps, what you expected and what happened.

For security problems, follow [SECURITY.md](SECURITY.md). Do not open a public issue.
