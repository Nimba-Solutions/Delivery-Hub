# Security Policy

## Reporting a Vulnerability

If you discover a security vulnerability in Delivery Hub, please report it
responsibly. **Do not open a public GitHub issue.**

Email: **security@cloudnimbusllc.com**

Include as much detail as possible:

- Description of the vulnerability
- Steps to reproduce
- Affected component (Apex, LWC, REST API, sync engine, document signing,
  audit chain, etc.)
- Potential impact

We will acknowledge receipt within 48 hours and provide an initial assessment
within 5 business days.

## How it protects data

This describes the code on `main`. Some protections are off until you turn them on.

### Activity trail

- Each new `ActivityLog__c` row stores a SHA-256 hash that includes the hash of
  the row before it. See `DeliveryAuditChainService.setHashOnInsert()`.
- **Known limit:** the built-in check of that chain (`validateChain` and
  `validateChainForRecord`) can report good rows as broken. The hash is made
  before the row has an ID, but the check includes the ID. Do not rely on the
  check, or on `hashChainVerified` in the API, as proof.
- A row with `LegalHoldDateTime__c` filled in cannot be deleted.

### Documents and signing

- A generated document keeps a JSON snapshot. Later changes to hours or rates do
  not change it. Generating again makes a new version, linked by
  `PreviousVersionLookup__c`, and marks the old one Superseded.
- Signing saves the consent, name, time, address and browser of the signer.
- Each signer has their own token. It is cleared when they sign. The row is
  locked while signing, so one slot cannot be signed twice.
- Signing by an administrator inside the org is off until
  `EnableAdminSigningDateTime__c` is set.
- Treat document links and signing links as secrets. Anyone who has one can use it.
- We make no claim that this meets a specific law or standard.

### API access

- **Public API:** needs an `X-Api-Key` that matches a connected
  `NetworkEntity__c`. Most routes return only that company's data. These cover
  the whole org: the feature routes, the scratch-org routes, and
  `GET /api/board-summary`, which summarizes the active work of **every**
  client. Do not give a client a key that can reach it if you have more than one
  client and an OpenAI key set. See the [API guide](docs/PUBLIC_API_GUIDE.md).
- **Rate limits are off by default.** Set `PublicApiRateLimitNumber__c` and
  `SyncApiRateLimitNumber__c` to turn them on.
- **Sync API:** no longer offered, kept for existing connections. Its key check
  and `X-Signature` signing (`HmacSecretTxt__c`) are optional.
- API and background classes run `without sharing` with `WITH SYSTEM_MODE` on
  purpose. They check access in code, not through sharing rules.

### Public Salesforce Site

The package does not include a Site. If you create one, for outside signing or
the API, you choose its clickjack and guest settings. Give its guest user only
the `DeliveryHubGuestUser` permission set.

### Secrets

- The OpenAI key is a text field, `OpenAIApiKeyTxt__c`, on the
  `DeliveryHubSettings__c` custom setting. It is not encrypted, and other code in
  your org can read it. Use a key with a spending limit.
- API keys and signing secrets are text fields on `NetworkEntity__c`. Limit who
  can see them with field-level security.
- Do not log secrets or commit them to a repository.

### What leaves your org

Your work stays in your org unless you use one of these:

- **Quickstart Connection** sends your org's name, its ID and a new key to the
  publisher. You do not need it. Skip it.
- **AI features** send work item text to OpenAI, with your own key.
- **Slack, webhooks, email and existing sync connections** send what you set them
  up to send.

## Scope

The following areas are in scope for security reports:

- **Apex controllers and services** — SOQL injection, CRUD/FLS bypass,
  unauthorized data access, Apex sharing bypass
- **LWC components** — XSS, insecure data handling, exposed secrets in
  `@track` fields, missing output escaping
- **REST API endpoints** — authentication bypass, authorization flaws,
  injection attacks, rate limit bypass, CORS misconfiguration
- **Cross-org sync engine** — data leakage between tenants, replay attacks,
  echo suppression bypass, HMAC signature forgery
- **Document signing** — token reuse after completion, double-sign races,
  signature forgery, hash chain tampering, consent capture bypass,
  IP/user-agent spoofing
- **Audit chain** — hash chain tampering, legal hold bypass, activity log
  deletion with legal hold enabled
- **Custom Metadata and configuration** — privilege escalation via metadata
  manipulation, stage gate bypass, approval bypass

## Out of Scope

- Salesforce platform vulnerabilities (report those to Salesforce directly)
- Social engineering attacks
- Denial of service against Salesforce infrastructure (rate limiting is
  configurable — see above)
- Issues only exploitable by a user with full System Administrator access
  to the target org

## Disclosure

We follow coordinated disclosure. Once a fix is released, we will credit the
reporter (unless anonymity is requested) and publish a summary in the
[release notes](https://github.com/Nimba-Solutions/Delivery-Hub/releases).
