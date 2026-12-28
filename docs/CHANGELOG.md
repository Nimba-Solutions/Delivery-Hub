# Changelog

**This list stops at 0.276.** For later versions see [GitHub Releases](https://github.com/Nimba-Solutions/Delivery-Hub/releases).

All notable changes to the Delivery Hub package are documented here. Versions match the CumulusCI unlocked package release number (e.g. `release/0.200`). PR numbers reference https://github.com/Nimba-Solutions/Delivery-Hub/pull/N.

---

## [0.272 — 0.276] — 2026-06-11 → 2026-06-12 (work-approval queue arc)

The work-approval queue shipped end-to-end across five production promotions in ~36 hours (release tags map to merges via the beta timestamps; PR descriptions on GitHub stay authoritative):

- **0.272.0.1 (6/11 morning)** — Work-approval queue PR1–PR3: schema + `DeliveryWorkApprovalService` decision engine (#891 — decision lives ON `WorkRequest__c`, discretionary auto-approve gate, budget-increase requests), `deliveryApprovalQueue` pending-approval LWC on DH Home (#892), approval reports + `deliveryApprovalSummaryCard` agenda card + Deploy-to-Prod ship report & ping (#893). Plus #894 (scope-test alignment with 0.269 leaf-only counting — unblocked the beta).
- **0.273.0.2 (6/11 afternoon, PROMOTED + pinned)** — NimbusGantt 0.204.0 two-bundle adoption (#895 — pace-aware auto-schedule, unified click-through, search + axis fixes), six untracked working docs committed (#896), de-cluttered default Pacing view (#897 — measure/mode/breakout pill groups suppressed).
- **0.274.0.3 (6/11 evening)** — Approval pings (#899 — submit notifies the approver, decisions notify the dev; `DeliveryNotificationService.notifyWorkApprovalSubmitted`/`notifyWorkApprovalDecided`), **WorkLog cap enforcement** (#900 — `DeliveryWorkCapEnforcementService`: over-cap logs flag by default → newest Accepted request to `Budget Hold` + bell pings; hard-block via `EnforceApprovalCapDateTime__c`), NG 0.204.1 app bundle (#901 — empty-state for zero-result view filters).
- **0.275.0.2 (6/11 night)** — `deliveryCartBuilder` placed on AdminHome + subscriber org-sync deploy bundle (#902), audit quick fixes (#903 — debug `console.log` stripped from timeline, token-first sObjectType resolution).
- **0.276.0.2 (6/12, PROMOTED — `04tQr000000VyeDIAS`)** — Approval polish (#904 — approved-vs-total **pitch stat** on the agenda card (`totalActiveEstimatedHours`/`totalApprovedHours`, zero-guarded), backup approver via `ApproverBackupUserIdTxt__c`, `DeliveryWorkApprovalService` + DTOs made **global** for subscriber-org scripting / future MCP automation). Item 8 (#905 — **ETA write-back**: `commitGanttPatches` stamps `CalculatedETADate__c` on committed endDate moves; **approved-green cohort**: greenlit forecast tier membership = `ClientPreApprovedHoursNumber__c > 0`, not priority lane; divergence alerts when logged pace implies blowing the committed ETA or the approved cap).

Per-PR detail intentionally not back-filled — PR descriptions on GitHub stay authoritative. (0.251 — 0.271, the forecast-credibility arc, is documented in the GitHub release tags.)

---

## [0.240 — 0.250] — 2026-05-15 → 2026-05-26 (per-PR detail not back-filled)

The strategic plan (`wild-roaming-rocket.md`) Phase 0 closed at 0.240 and the 50h DH Cockpit plan ran end-to-end across 0.243 → 0.245. Phase 2 Watcher v1 landed at 0.246. The "subscriber-ready first impression" cheap-wins bundle landed at 0.247. The audit-driven UX-gap fan-out closed across 0.248 → 0.250. Major themes that shipped in this stretch:

- **0.240 (5/15)** — Slack bidirectional sync PR #782 PMD + test fix. Strategic plan locked.
- **0.241.0.3 (5/17)** — Bug 4 PermissionSetGroup namespace fix (#784, `isAdminUser` IN clause), Slack activation runbook + Site Guest perm fix (#785), page-field audit backlog closure (#786, 9 admin fields across SyncItem/NetworkEntity/ActivityLog/PortalAccess).
- **0.242.0.4 (5/18)** — TestDataFactory Phase 1 (#787, @IsTest-only helper class), CLAUDE.md picklist-trigger correction (#788), dead-code cleanup (#789 -4,323 LOC / -48 files), `DeliveryDocumentController` ApexDoc sweep (#791, 40→0 violations).
- **0.243.0.1 (5/20 early AM)** — Feature Catalog scaffold (#793, PR 1 of the 10-PR Cockpit plan): `Feature__c` + `FeatureDefinition__mdt` schema, 6 seed mdt records, install-handler seed, read-only `deliveryFeatureCockpit` LWC.
- **0.244.0.2 (5/20 evening)** — Cockpit PRs 2-5-3-7-4 cumulative: Feature↔Settings sync (#795, admin toggle + ActivityLog audit row per flip), FeatureDependency + cascade preview (#794), Onboarding Tracks MVP (#796), Approval framework single-step (#799), Onboarding gate enforcement (#798). Plus #797 + #800 namespace-safe describeSettingsFields hotfixes ([[namespace-safe-typed-sobject-describe]]).
- **0.245.0.4 (5/21 early AM)** — Cockpit plan COMPLETE. PRs 6-8-10-9: Cascade enforcement (#801), multi-step approvals + REST (#802), Layer 7 dataset templates (#803), Layer 6 dev-loop mirror (#804). Plus #805 + #806 packaging-org context assertion hotfixes.
- **0.246.0.4 (5/21 ~4:45 PM)** — **Phase 2 Watcher v1 SHIPPED.** PR-A schema (#807): `WatcherDigest__c` + 14 `DeliveryHubSettings__c` fields + 2 GVS. PR-B orchestrator (#809): scheduler tick + Signal 1 SLA Breach + 4 stub query services + Slack post. PR-C Signals 2+3 (#810): Stuck Stage + A/R Aging + multi-section formatter. Plus #808 (2 testSuite gaps + 4 repo-wide audit reports).
- **0.247.0.6 (5/22 ~2:30 AM)** — "Subscriber-ready first impression" cheap-wins bundle: REST hardening (#813, rate-limit PATCH + idempotency on toggle POST + pagination envelope on list GET), LWC polish (#814, icon alt-text + DatasetTemplates subscriber flag + modal ESC), security caller-is-approver guard (#815), Admin UX bundle (#816, 9 layouts + 4 tabs + app-menu entries + permset tab visibility). Plus #812 (`DeliveryDocGenerationServiceTest` — only untested service with billing DML).
- **0.248.0.3 (5/25)** — Wave 1 of the e2e-walkthrough UX-gap fan-out: approval submission UI (#818, `deliveryFeatureApprovalSubmit` + cockpit modal entry-point), audit-trail viewer LWCs (#820, `deliveryActivityLog` + `deliveryWatcherDigestHistory` + `deliveryOnboardingHistory`), FeatureDependency editor on Feature__c record page (#819). Plus #821 PSG-calc test hotfix ([[psg-must-be-calculated-before-assignment-in-test]]).
- **0.249.0.2 (5/26 ~midday)** — Wave 2 + audit reports: notification layer (#822, `DeliveryNotificationService` + queueable + 5 invoke sites on toggle/submit/grant/reject/onboarding-complete), approver auto-assignment (#823, `ApprovalRouting__mdt` + before-insert handler). Plus README/architecture/contributing/flow-reference doc refresh (#824/#825), 4 audit reports refreshed (#826 dead-code+PMD baseline, #827 code-quality compliance — confirmed ZERO P0/P1 violations).
- **0.250.0.x (5/26 evening)** — Cleanup + polish bundle: 7 cockpit __mdt descriptions (#828), ApexCRUDViolation hardening on `DeliveryWorkItemController` (#829, `WITH SYSTEM_MODE` ×3 fixes — not suppressions), PMD sweep (#830, 49 violations cleared, 83→34), Watcher admin setup LWC (#831, `deliveryWatcherSetup` form for enable + recipients + Slack), onboarding external evaluators wired (#832, SoqlQuery/RestCall/WebhookReceived — were silently passing as Manual before), example GitHub Action workflows for POST + PATCH `/scratch-orgs` (#833), cockpit catalog cards link to record pages + onboarding-gate toast action link (#834), getName() per-callsite discretion review (#835, 10 of 13 migrated, 3 kept load-bearing), `DeliveryActivityLogCleanup` wire-or-delete decision memo (#836), 40-LWC `@description` sweep (#837), Watcher Slack delivery-status capture (#838, real bug: `StatusPk__c=Success` was recorded even on 4xx/5xx Slack responses).

Per-PR detail intentionally not back-filled — PR descriptions on GitHub stay authoritative.

---

## [0.227 — 0.239] — 2026-05-10 → 2026-05-15 (per-PR detail not back-filled)

Per-PR detail lives in the GitHub PR descriptions; the themes that shipped in this stretch:

- **Auto-Schedule modal** (#779) — two-stage Gantt auto-schedule. Stage 1 collects scope (all visible / project subtree), anchor date, direction (forward/backward), lock policy ("Treat manually-edited starts as Must Start On"), working calendar (7-day vs M-F), hours/day, and leveling algorithm (Serial priority / Parallel forward-pack / None). Stage 2 renders a per-task delta checklist tagged Schedule / Leveling / Both with critical-path flag, violations, and resource-conflict panels. **Run Preview** is pure client-side via `window.NimbusGantt.computeSchedule` + `serialLevel` / `parallelLevel` — no server call. **Apply Selected** pushes each row into the gantt's audit-pass `pendingBuffer` (the existing pipeline since #749); the existing **Submit** button drains via `commitGanttPatches`. New LWC `deliveryGanttAutoScheduleModal` + titlebar button + dispatcher wired into `deliveryProFormaTimeline`. A walkthrough lives on the web prototype.
- **TZ regression fix** (#780) — `testScanDateStampedEvenWhenNoneFired` now compares against GMT date after the GMT-stamp change in #778.
- **Runtime audit bug closeout** (#778) — 7 runtime bugs: SOQL fan-out, silent catches, TZ slip, ORDER BY gaps.
- **Namespace-safe LWC nav** (#777) — `[WorkItem__c]` vs `[delivery__WorkItem__c]` resolved at runtime via package-namespace detection.
- **Layout field-coverage closeout** (#776) — WorkLog / WorkItem / DeliveryDocument / DeliveryTransaction page layouts + dynamic page for `WorkItemDependency__c`.
- **Forecast alerts + child rollup wiring** (#773, #775) — FlexiPage placement for forecast/velocity LWCs + pills + audit chain + child-WI rollup test fix.
- **Depth-charge recursive cross-org probe** (#769, #772) — follow-on to #760: receiver handler + `WorkItemId__c` in `buildRootSegment` SELECT.
- **Forecast burn-up + projection (Phase 3)** (#768) — velocity-based burn-up + projected completion charts on the deliveryHubWorkspace.
- **Monthly hours LWC (Phase 2A)** (#767) — `deliveryProjectMonthlyHours` LWC + analytics controller, the PM-friendly per-project view.
- **NG 0.190.2 / 0.191.0 bundle bumps** (#765) — visibility sweep + core bundle bump that exports `AutoSchedulePlugin` from `core/index.ts` (the one-line gap surfaced in the 5/9 capability audit).
- **Gantt right-click dep delete** (#766) — `depId` param + optimistic local update on dependency-arrow Delete.
- **Hard-delete refusal on gantt-critical fields** (#763) — `handleBeforeUpdate` refuses non-null → null transitions on `EstimatedStartDevDate__c`/`EstimatedEndDevDate__c`/`SortOrderNumber__c` to stop the Joe-era WI-vanish recurrence.

Per-PR detail is intentionally not back-filled — PR descriptions on GitHub stay authoritative.

---

## [0.201 — 0.226] — 2026-04-23 → 2026-05-10 (per-PR detail not back-filled)

The release cadence accelerated past the per-PR changelog format starting in late April 2026. The per-version manifest lives in the GitHub release tags (`release/0.201.x` … `release/0.226.x`); per-PR detail lives in `git log --oneline` and the GitHub PR descriptions. The themes that shipped in this stretch:

- **Sync resilience triangle** (#742, #744, #745, #746) — namespace-tolerant payload field lookup, Failed-Inbound auto-recovery when the parent eventually crosses, sender-side empty-payload guard, WL Push-mode fan-out via Vendor WorkRequest bridge.
- **Predecisional gate** (#747, #748) — receiver-side `WorkItem__c.MarkedPredecisionalDateTime__c` + per-org `EnablePredecisionalIngestDateTime__c` opt-in. Sandbox proposal-staging stops crossing into prod when the receiver hasn't opted in. Validated pattern for any future cross-org content-class gating.
- **Gantt audit-pass + UX** (#749, #750, #751, #754, #756) — `BypassAuditPassDateTime__c` + `commitGanttPatches` Apex + `batchMode: true` LWC, NG bundle bumped 0.190.0 → 0.190.1 → 0.190.2, tooltip-on-hover + DetailPanel-on-click + ContextMenuPlugin wire-up.
- **WorkItem Status default fix** (#752, #753) — field-level default flipped `New` → `Active`, plus install-time backfill for stale `Status=New` rows. Closed the invisible-WI gap where new WIs created via UI/data-loader/sync-without-Status were excluded from the gantt's Active filter.
- **Live-event awareness** (#731, #732, #733, #734, #741) — three more LWCs subscribe to `DeliveryWorkItemChange__e` (board metrics, dependencies, activity timeline) on the existing rails. Activity Feed gets real values + fallback context, suppressed description-only and no-op events.
- **Cross-org real-time** (PR #731, #738) — front-end live-update awareness on existing `DeliveryWorkItemChange__e` channel; gantt right-click ContextMenuPlugin. Subscribers: `deliveryProFormaTimeline`, `deliveryRecordLiveRefresh` (headless), board, dependency LWCs, activity timeline. Gated by `DeliveryHubSettings__c.EnableLiveGanttEventsDateTime__c`.
- **Sync chain debugging arc** (#737, #739, #740) — ingestor strip + Pending queue, Comment fallback to `WorkItemId__c`, outbound payload carries `WorkItemId__c`. Lesson: pull stuck `PayloadTxt__c` first; receiver-side fixes don't help when outbound payload is missing the field.
- **Zero-touch tenant install** (#722) — `DeliveryHubInstallHandler.onInstall()` now schedules all background jobs and auto-assigns the installer to `DeliveryHubAdmin` permission-set group. Closes the "I installed and nothing's running" gap.
- **Stripe payment webhook** (#724) — generic `IntegrationProvider__mdt`-driven inbound webhook receiver. Stripe is the first wire-up; the framework supports more. HMAC verification, idempotency, returns 401 on every call until admin sets `SignatureSecretTxt__c` AND `EnabledDateTime__c`.
- **Health dashboard** (#725, #730) — `deliveryHubHealthDashboard` LWC + admin home placement. Self-assessment + one-click repairs.
- **Metadata-driven mothership/sync fields** (#726) — `CloudNimbusGlobalSettings__mdt.MothershipEntityNameTxt__c` and `SyncFieldsJsonTxt__c` replace hardcoded brand + field allowlist. Forks become viable.
- **Custom-object cap recovery** (#727) — deleted `DeliveryTeam__mdt` + `ApprovalStep__mdt` + their orphan service/test classes (37→35). Both were unused frameworks; subscriber upgrades clean up via `destructiveChanges`.
- **Dashboard hours visibility** (#755) — PM-friendly matrix report + 2 new tiles + click-to-drill + info-popover. `DashboardCard__mdt` gains `DrillReportTxt__c` / `DrillListViewTxt__c` / `InfoTextTxt__c` so future tiles configure without LWC edits.
- **Cross-path GlobalSourceId dedup** (#757) — `DeliverySyncItemIngestor.processInboundItem` pre-INSERT check stops dh-prod CREATE duplicates when the same record arrives via two paths. See [ARCHITECTURE.md § Cross-Path GlobalSourceId Dedup](archive/architecture/ARCHITECTURE-2026-06.md).
- **Dual-FK Pending queue extension** (#758) — `WorkItemDependency__c` cross-org sync stashes Pending until BOTH parents resolve. Same Pending pattern as the WorkLog race; harder shape.
- **Soft-delete normalize + isSyncContext relay** (#759) — soft-delete payloads stay soft-deletes across the chain instead of looking like fresh INSERTs; `isSyncContext` survives across chained Queueables.
- **Depth-charge audit scaffold** (#760) — `SyncItem__c.ChangeTypeTxt__c` + `NetworkEntity__c.RevealFulfillmentDepthPk__c` + `JurisdictionTxt__c` + `DeliveryDepthProbeService`. Local-segment chain assembly today; recursive cross-org probe is a follow-on PR. See [depth-charge-architecture.md](archive/architecture/depth-charge-architecture.md).

Per-PR detail is intentionally not back-filled here — the PR descriptions on GitHub stay authoritative. The summary above is a reading guide, not a replacement.

---

## [0.200] — 2026-04-22

Release bundle targeting April invoicing + the two most active production paper cuts. Renumbered from the in-flight `0.99` branch label to `0.200` so the package version monotonically advances past the already-installed `0.199`.

### Upgrade Notes

- **Standalone invoice generator now works.** Before v0.200, opening `deliveryDocumentViewer` anywhere other than a NetworkEntity record page and clicking **Generate** threw `"Please select a client before generating a document"` with no way to satisfy the check. v0.200 adds the required Client picker. If you had the viewer on the admin home page and it was unusable, it should now work.
- **SyncItem__c.StatusPk__c has a new `Pending` picklist value and a new `ParentRefTxt__c` field.** Restricted picklist — the package install adds the value; no manual work required. Existing SyncItem rows are unaffected.
- **DeliveryDocument__c is still org-local.** Invoices, status reports, and agreements do not sync across orgs. Only WorkItem, WorkItemComment, WorkLog, and ContentVersion participate in cross-org sync. Nothing changed here in v0.200 — calling it out because the Pending-queue work touched surrounding sync code.

### Fixes

#### Invoice generator: Client picker on Generate Document form
End users can now generate invoices, status reports, or any document from any page — not just a NetworkEntity record page.

- `deliveryDocumentViewer` LWC gains a required Client `lightning-combobox` between Template and Period Start. Drives a non-null `entityId` into `DeliveryDocGenerationService.generateDocument`, eliminating the "Please select a client before generating a document" throw when the viewer isn't already scoped to a NetworkEntity record page.
- New `DeliveryDocumentController.getAvailableClients()` → `DeliveryDocQueryService.getAvailableClients()` returns active NetworkEntity rows with `EntityTypePk__c IN ('Client','Both')`, ordered by Name, as `{label, value}` maps. Vendor-only and Inactive entities are excluded.
- Form prefills `genClientId` from the effective entity context when the viewer is embedded on a record page, so one-click invoice generation from a NetworkEntity still works with zero extra clicks.
- Tests in `DeliveryDocumentControllerTest`: filter contract (Vendor-only excluded, Inactive excluded) + alphabetical ordering.

#### WorkLog sync race condition → Pending queue (auto-drains)
Hours logged on a recently-created WorkItem previously failed to replicate across orgs when the WorkLog payload landed before its parent WorkItem's sync payload. The ingestor would hard-throw and the WorkLog stuck as Failed. v0.200 turns that into a self-healing Pending queue.

- `DeliverySyncItemIngestor` no longer throws `SyncException` when a WorkLog payload arrives before its parent WorkItem. Instead it inserts an inbound `SyncItem__c` with `StatusPk__c = 'Pending'`, stashes the raw payload + parent ref, and enqueues a resolver. Cleared the ~165-row stuck-WorkLog backlog on nimba on first deploy.
- New `SyncItem__c.StatusPk__c` picklist value: `Pending`. New field `SyncItem__c.ParentRefTxt__c` (Text 255) carries the parent's remote identifier for the resolver to query on.
- New `DeliverySyncItemPendingResolver` Queueable: sweeps Pending rows scoped to one parent ref (inline path) or everything (scheduler path). Replays resolved payloads via the new `DeliverySyncItemIngestor.replayPendingPayload` entry point. Rows that can't resolve after `DEFAULT_MAX_RETRIES` (10) flip to `Failed` with a descriptive `ErrorLogTxt__c` — matching the existing retry-ceiling behavior.
- `DeliveryHubScheduler.requeuePendingItems()` added to the tick so the Pending backlog self-heals every 15 minutes without manual intervention. No admin action required after install.
- Tests in new `DeliverySyncItemPendingResolverTest`: parent-arrives-late → Synced + record inserted, parent-never-arrives → Failed at ceiling, idempotent re-delivery, scheduler wiring.

#### Blank WorkItem creates rejected at the REST + sync ingestors
Defense-in-depth after a Slack approval handler bug on cloudnimbusllc.com created ~40 blank WorkItems via empty `suggestedWorkRequest` POSTs. The client was patched; DH now enforces the rule server-side as the final arbiter so no future client-side regression can poison the board.

- `DeliveryPublicApiService.postWorkItem`: HTTP 400 when both `title` and `description` are blank. Clear error message.
- `DeliverySyncItemIngestor.processInboundItem`: inbound WorkItem INSERT payloads without `BriefDescriptionTxt__c` and without `Name` throw `DeliverySyncEngine.SyncException`. Sparse UPDATE payloads (existing record, fewer fields) remain allowed — the guard is insert-only so cross-org field updates are unaffected.
- Tests in `DeliveryPublicApiServiceTest` (omitted keys, empty-string values) and `DeliverySyncItemIngestorTest` (blank insert rejected, sparse update still works).

### Roadmap — Not in v0.200

- **Auditable accounting service methods.** The `DeliveryTransaction__c.TypePk__c` picklist already has `Credit`, `Refund`, `Adjustment`, and `Write-Off` values beyond the Payment/Approval paths the service layer uses today. A post-v0.200 track will wire dedicated service methods for each type, add void/reversal support, and render a transaction-history section in the PDF. Combined with the existing SHA-256 audit chain and immutable JSON snapshots, this gets the DeliveryDocument + DeliveryTransaction model to CPA-grade A/R.

---

## [0.153.0] — 2026-04-07

### Security & Quality

#### PR #597 — Phase A P0 fixes + portal HIGH gaps
- **Clickjacking** — `Delivery_Hub.site-meta.xml` `AllowAllFraming` changed to `SameOriginOnly`
- **FLS leak** — removed `DocumentAction__c.SignerTokenTxt__c` from `DeliveryHubGuestUser` permission set (service layer still reads it via `SYSTEM_MODE`)
- **Hardcoded issuer branding** — document renderer now sources issuer name/url/address from the configured vendor `NetworkEntity__c` instead of the hardcoded Cloud Nimbus literal
- **Escalation test fixes (16)** — `DeliveryEscalationServiceTest` + `DeliveryEscalationJobTest` now set `ActivatedDateTime__c`/`StageEnteredDateTime__c` explicitly in `@TestSetup` to work around the namespaced-packaging trigger-mutation gotcha (same pattern as #595)
- **`loadPendingAction` race** — added `FOR UPDATE` so two concurrent signers cannot double-sign the same slot
- **classAccesses gap** — `DeliveryGanttController` and `DeliveryDocActionController` added to both `DeliveryHubAdmin_App` and `DeliveryHubApp` permission sets (both are `public`, not `global`, so they need explicit class access)
- **Canvas signature persistence in REST API** — `DeliveryDocActionRestApi` POST now reads `signatureType`/`signatureData`/`drawnSignature` from the body and routes canvas PNG bytes through the existing image-handling path instead of silently dropping them. Also picks up `X-Forwarded-For` for end-to-end client IP capture and `portalSessionEmail` for tamper-evident portal-session attribution.
- **`signingRequired`/`signingComplete`/`signingSlots` on `getDocumentByToken`** — new `buildSigningStatusBlock` helper in `DeliveryDocQueryService` returns signing slot metadata and a `hashChainVerified` flag. Automatically surfaced on `GET /api/documents/<token>`.

#### PR #596 — Revert all 8 Master-Detail field renames (unblock prod install)
- Reverted PR #590's Master-Detail renames. Salesforce does not permit Master-Detail field rename via package upgrade (the platform refuses to delete the old MD field while child records reference it and refuses to create the new MD field while the old one still exists).
- All 8 MD fields stay on the legacy `*Id__c` suffix forever: `BountyClaim__c.WorkItemId__c`, `DeliveryDocument__c.NetworkEntityId__c`, `DeliveryTransaction__c.DocumentId__c`, `DocumentAction__c.DocumentId__c`, `PortalAccess__c.NetworkEntityId__c`, `WorkItemComment__c.WorkItemId__c`, `WorkLog__c.RequestId__c`, `WorkRequest__c.WorkItemId__c`.
- `MasterDetailFieldNamingConvention` PMD rule disabled in `category/xml/default.xml`; `LookupFieldNamingConvention` still enforced.
- See [FIELD_NAMING.md](FIELD_NAMING.md) for the full exception rationale.

### Features — Document Actioning + Signatures

#### PR #593 — Phase 5: drawn signature pad (canvas)
- New `deliverySignaturePad` LWC — HTML5 canvas pad with mouse + touch + Apple Pencil support, ported from a client project with Flow code stripped
- DocuSign-parity drawn signatures: signer drags in the box, preview renders, signature persists as a ContentVersion attached to the `DocumentAction__c` row
- `DeliveryDocActionService` accepts `signatureType = 'Image'` with the base64 PNG in `drawnSignature`; normalizes legacy `Drawn` spelling to `Image`
- Public portal signing LWC wires the pad into the signing modal alongside the existing text-stamp mode

#### PR #592 — Phase 4: hash chain materialization + Certificate of Completion
- `DeliveryDocActionService.applySignatureToAction` now materializes the SHA-256 chain parent hash from the latest `ActivityLog__c.HashChainTxt__c` at sign time, stamping `DocumentAction__c.PriorHashTxt__c` for tamper evidence
- Re-queries `ActivityLog__c` after insert so the trigger-computed `PriorHashTxt__c` materializes (see #595 for the follow-up fix)
- `Certificate_Of_Completion` DocumentTemplate and `DeliveryDocCertificateService` — auto-generates an ESIGN/UETA-compliant audit certificate listing every signer, IP, user-agent, consent timestamp, and hash chain entry
- `scripts/backfill-document-hashes.apex` — one-shot script to populate hashes on pre-existing signed documents

#### PR #591 — Admin Copy Signer Link button + token rotation
- `deliveryDocumentViewer` admin view gains a "Copy Signer Link" button per signer slot — one click copies the public `/portal/documents/<token>` URL with the signer token pre-filled
- Tokens rotate to null on sign completion (defense in depth); non-null tokens indicate the slot is still pending
- Admins can force a token rotation to invalidate a previously-sent signer link
- See [DOCUMENT_ACTIONING_FEATURE.md](DOCUMENT_ACTIONING_FEATURE.md) for the full phase map

#### PR #590 — Enforce strict field naming convention across all custom fields
- **NOTE**: Fully reverted by PR #596 for the 8 Master-Detail fields. Lookup renames stayed.
- Original intent: rename 44 fields to enforce type-suffix conventions package-wide

#### PR #589 — Phase 3: public portal signing (lease-signing demo)
- New `deliveryDocumentSignPortal` LWC — guest-context signing UX that loads a document by signer token, shows a consent checkbox, and writes a signature via the text-stamp mode
- `DeliveryDocActionRestApi` exposes `POST /services/apexrest/sign/<token>` for the portal LWC to post the signature (captures `X-Salesforce-SIP` / `X-Forwarded-For` IP and `User-Agent`)
- `DeliveryDocApprovalService` auto-transitions `Sent → Awaiting_Signatures` when the document is signed and signing is still incomplete
- `DeliveryHubGuestUser` permission set widened for the new flow (read on `DocumentAction__c` fields required by the portal, explicit class access for the REST resource)
- **The lease-signing demo is fully demoable at the end of this PR** — full lease-signing flow works end-to-end

#### PR #586 — Native multi-party document actioning + signatures (Phase 1 + 2)
- New `DocumentAction__c` object (master-detail child of `DeliveryDocument__c`) holds one record per signer slot with signer name/email, status, signature type, signature data, signer token, prior hash, IP address, user agent, and electronic consent timestamp
- New `DocumentTemplateSlot__mdt` CMT defines signer slots per template (4 records ship: Client_Agreement × Consultant/Client, Contractor_Agreement × Company/Contractor)
- New `DeliveryDocActionService` with `createSlotsForTemplate`, `signActionByToken`, `getDocumentBundleForSignerToken`, `templateRequiresSigning`, `formatTextSignatureStamp`, `generateSignerToken`
- New `DeliveryDocActionController` and `DeliveryDocActionControllerTest`
- New `deliveryDocumentSignatureBlock` child LWC shared by admin viewer and public portal
- New `DeliveryHubSettings__c.EnableAdminSigningDateTime__c` feature flag gates admin-side signing UI
- `DeliveryDocument__c` gains `DocumentHashTxt__c` and `RequiresSigningCheckbox__c`; `StatusPk__c` gains `Awaiting_Signatures` value
- `DocumentTemplate__mdt` gains `RequiresSigningCheckbox__c` and `ElectronicConsentTextTxt__c`
- `Client_Agreement` and `Contractor_Agreement` CMT records set to require signing
- Phase 1 (data model + slot creation) and Phase 2 (text-stamp admin signing) ship in this PR

### Features

#### PR #585 — Introduce Delivery Hub design system for hero components
- New `deliveryDesignTokens` static resource — CSS variables for color, spacing, typography, shadow
- `deliveryHubBoard`, `deliveryClientDashboard`, and `deliveryDocumentViewer` updated to consume design tokens
- Consistent look across hero components

#### PR #581 — Add CMT-driven Executive Dashboard framework
- New `DashboardCard__mdt` CMT defines card configuration (title, metric query, size, target app)
- New `DeliveryExecutiveDashboardController` resolves card metrics at runtime
- Admin-only `deliveryExecutiveDashboard` LWC placed on the admin home flexipage
- First-cut cards: active work items, hours this period, open invoices, rate-limit breaches

#### PR #580 — Add coverage for 11 untested service classes (91 methods)
- Closes the coverage gap on `DeliveryApprovalChainService`, `DeliveryArchivalService`, `DeliveryAuditChainService`, `DeliveryCryptoService`, `DeliveryNotificationPreferenceService`, `DeliveryRateLimitService`, `DeliverySLAService`, `DeliveryTeamPermissionService`, `DeliveryWorkItemQueryService`, and the decomposed document/escalation services

#### PR #579 — Operations workflow type (9 stages, 3 personas)
- New `Operations` workflow type via CMT: 9 stages (Backlog → Scheduled → In Progress → Waiting on Parts → Work Complete → Documentation → Quality Check → Signed Off → Closed) and 3 personas (Technician, Supervisor, Customer)

#### PR #578 — Change Management workflow type (12 stages, 3 personas)
- New `Change_Management` workflow type via CMT: 12 stages covering Request → Approve → Implement → Post-Implementation Review lifecycle; 3 personas (Requester, CAB, Implementer)

#### PR #577 — Wire Permission Analyzer to Security Report document generation
- `deliveryPermissionAnalyzer` LWC gains a "Generate Security Report" button
- Renders as a `Security_Audit` DocumentTemplate — PDF + email delivery via the Document Engine
- Executives get a plain-English permission audit without running SOQL

#### PR #576 — Expose Gantt/timeline fields in portal work-items API
- `GET /api/work-items` and `GET /api/work-items/{id}` now include `estimatedStartDate`, `estimatedEndDate`, `calculatedETADate`, and `stageEnteredDateTime`
- Portal Gantt at cloudnimbusllc.com/portal can render the Nimbus Gantt directly from the REST payload

### Fixes

#### PR #595 — Re-query ActivityLog after insert so PriorHashTxt__c materializes
- Trigger-computed `PriorHashTxt__c` was not visible to the same transaction without a re-query
- `DeliveryDocActionService.applySignatureToAction` now re-queries the inserted `ActivityLog__c` row before stamping the parent hash onto the `DocumentAction__c`

#### PR #594 — Unbreak beta_create: fix CustomSite Apex page reference
- `CustomSite` metadata was referencing a renamed Apex page using the `%%%NAMESPACED_ORG%%%` token, which does not resolve in subscriber orgs
- Swapped to `%%%NAMESPACE%%%` so the reference resolves correctly in both scratch and subscriber contexts
- Unblocks the `beta_create` job

#### PR #588 — Skip unsized work items in ETA simulation
- `DeliveryWorkItemETAService` was including work items with null `EstimatedHoursNumber__c` in the Monte Carlo ETA projection, producing NaN dates
- Now skipped with a debug log

#### PR #587 — Run scratch-org tests on all PRs, not just feature/* branches
- `.github/workflows/feature_test.yml` trigger changed from `branches: ['feature/**']` to `branches: ['**']`
- Closes the gap where PRs not prefixed with `feature/` were skipping the scratch-org feature-test job
- Deserves its own PR so every downstream PR gets real CI coverage

#### PR #584 — Resolve beta build #503 errors
- Triaged the beta build #503 failures: permission set XML ordering, CMT references to deleted fields, and a missing field path in `DeliveryRateLimitService`

#### PR #583 — Make DashboardCardController global for package visibility
- `@AuraEnabled` methods on a `public` controller are invisible to subscriber-org LWCs in an unlocked package — had to be `global`

#### PR #582 — Add Executive Dashboard to home page flexipage
- `deliveryExecutiveDashboard` LWC placed on the admin home flexipage region

### Chore

#### Debug-statement hygiene sweep
- Removed leftover `System.debug` / `console.log` dev tracing from `DeliveryContentDocLinkTriggerHandler`, `DeliveryWorkItemController`, and `deliveryHubBoard` ahead of the marketing push. Error-path logging retained.

---

## [0.152.0] — 2026-04-06

### Refactoring

#### PR #574 — Enforce naming conventions on 11 custom fields
- Renamed 11 fields across 6 objects to include type suffix (e.g., `Developer__c` → `DeveloperLookupId__c`, `Epic__c` → `EpicTxt__c`, `Tags__c` → `TagsTxt__c`, `WorkflowType__c` → `WorkflowTypeMdtId__c`, `IconName__c` → `IconNameTxt__c`)
- Platform event fields and `TrackedField__mdt` fields also renamed
- Added 8 enterprise guide sections; fixed demo data script (339 files)

#### PR #572 — Rename Num__c fields to Number__c and fix RequireWorkLogApprovalDate to DateTime
- Renamed 5 `Num__c` fields to `Number__c` suffix per PMD naming convention
- Converted `RequireWorkLogApprovalDate__c` from Date to DateTime (43 files)

#### PR #565 — Rename 10 unprefixed Apex classes with Delivery prefix
- Enforced `Delivery` prefix naming convention on 10 Apex classes

#### PR #564 — Eliminate 40 PMD suppressions
- Final PMD cleanup pass (Phase 8)

### Features

#### PR #566 — Gantt ResizeObserver + enterprise settings UI
- Added responsive ResizeObserver to Gantt chart
- Rate limiting opt-in and enterprise settings exposed in admin UI

### Fixes

#### PR #573 — Guard ResizeObserver for Lightning Locker
- Wrapped ResizeObserver in try/catch for Lightning Locker compatibility
- Gantt initializes without auto-resize on incompatible environments

#### PR #571 — Use window.NimbusGantt in static resource for Lightning Locker compatibility
- Changed IIFE from `var` to `window` assignment for Locker-safe global access

#### PR #570 — Add Gantt info popover registry entry
- Added `deliveryNimbusGantt` to info popover registry

#### PR #568 — Remove platformEventSubscribePermissions from permission sets
- Element not supported in API v52.0; supersedes #567

#### PR #567 — Correct permission set element ordering for platformEventSubscribePermissions
- Attempted ordering fix (superseded by #568)

### Docs

#### PR #569 — Update README, CHANGELOG, and API guides for enterprise readiness
- Updated README, CHANGELOG, PUBLIC_API_GUIDE, SYNC_API_GUIDE, and BOUNTY_API_GUIDE for PRs #549–#566

---

## [0.151.0] — 2026-04-05

### Architecture — Enterprise Readiness (Phases 0-8)

#### PR #549 — Bool field elimination
- Replaced all remaining Boolean/Checkbox custom fields with DateTime stamps across the entire schema (357 files touched)
- Zero Boolean custom fields remain in the codebase
- All Apex, LWC, metadata, and test references updated to use the `DateTime__c` pattern (null = off, non-null = on + when)
- Custom Metadata records updated from `true`/`false` to DateTime values

#### PR #551 — Document controller decomposition
- Decomposed monolithic `DeliveryDocumentController` into five focused services: `DocumentApprovalService`, `DocumentEmailService`, `DocumentGenerationService`, `DocumentPaymentService`, `DocumentQueryService`
- Controller now delegates to services; no behavioral change

#### PR #552 — Escalation service decomposition
- Split `DeliveryEscalationService` into `EscalationRuleEvaluator`, `EscalationActionExecutor`, `EscalationNotificationService`, and `EscalationContext`
- Each class has a single responsibility; no behavioral change

#### PR #554 — WorkItemQueryService extraction
- Extracted shared work item query logic into `WorkItemQueryService`
- Eliminates duplicated SOQL patterns across controllers

### Enterprise Security

#### PR #555 — Rate limiting + audit chain
- New `DeliveryRateLimitService`: opt-in per-entity request throttle for Public API and Sync API
- `PublicApiRateLimitNumber__c` (default 100 req/hr) and `SyncApiRateLimitNumber__c` (default 60 req/hr) on `DeliveryHubSettings__c`
- HTTP 429 response with `Retry-After: 3600` header when limit exceeded
- Disabled by default (null = unlimited)
- New `DeliveryAuditChainService`: SHA-256 hash chain on `ActivityLog__c` records
- Each record stores its hash and parent hash for tamper-evident audit trail
- `LegalHoldEnabledDateTime__c` on settings prevents deletion of chain records

#### PR #564 — Rate limit refinements
- Hardened rate limit enforcement edge cases and added test coverage

#### PR #560 — HMAC signing + data archival
- New `DeliveryCryptoService`: HMAC-SHA256 request signing for outbound sync payloads
- `HmacSecretTxt__c` on `NetworkEntity__c` holds the shared secret
- `X-Signature` header added to outbound callouts when secret is configured
- Receiving org validates signature against request body; backward compatible (no secret = no validation)
- New `DeliveryArchivalService`: automated archival of completed work items and related records
- `ArchivalRetentionDaysNumber__c` (default 365 days) controls retention period
- Archived records excluded from board queries and API responses

#### PR #559 — Approval workflows
- New `DeliveryApprovalChainService`: multi-step approval workflows for stage transitions
- Configurable approvers and approval order via Custom Metadata
- Approval events tracked with timestamps, approver identity, and comments
- Integrates with existing stage gate enforcement

### Enterprise Features

#### PR #557 — SLA business hours + notification preferences
- `DeliverySLAService` now supports business-hours calculations via `BusinessHoursId` on `SLARule__mdt`
- SLA clocks pause outside configured business hours, weekends, and holidays
- New `DeliveryNotificationPreferenceService`: per-event notification channel configuration
- Users configure email, platform event, both, or none per event type
- Preferences respected by escalation engine, digest service, and stage-change alerts

#### PR #556 — Team visibility
- New `DeliveryTeamPermissionService`: record-level board scoping by team membership
- Work items visible only to members of the assigned team (defined on `NetworkEntity__c`)
- Admins retain full visibility
- Opt-in via `TeamVisibilityEnabledDateTime__c` on `DeliveryHubSettings__c`

### Settings UI

#### PR #565 — Enterprise settings surface
- Admin settings page updated with new enterprise feature cards
- Rate limiting, audit chain, HMAC signing, team visibility, archival, and notification preferences all configurable from the Settings tab
- DateTime toggle pattern used consistently for all new feature flags

### Fixes

#### PR #553 — PMD cleanup (document classes)
- PMD compliance for decomposed document service classes

#### PR #558 — PMD cleanup (enterprise services)
- PMD compliance for enterprise security and feature classes

#### PR #561 — PMD cleanup (escalation classes)
- PMD compliance for decomposed escalation service classes

#### PR #562 — PMD cleanup (query service)
- PMD compliance for WorkItemQueryService

#### PR #563 — PMD cleanup (rate limit + crypto)
- PMD compliance for rate limit and crypto service classes

#### PR #566 — Gantt permissions fix
- Fixed Gantt chart permission checks for non-admin users

---

## [0.150.0] — 2026-03-24

### PR #443 — Package upload fixes

- Rename DeliveryDocument__e to DeliveryDocEvent__e to avoid name conflict with DeliveryDocument__c custom object
- Set enableStreamingApi=true on DeliverySavedFilter__c
- Fix missing closing brace on testSupersededExcludedFromPriorBalance (broken merge)
- Merge duplicate @SuppressWarnings annotations on DeliveryEmailService and DeliveryInboundEmailHandler

### PR #442 — Inbound email handler for work item comments

- New `DeliveryInboundEmailHandler` (implements `Messaging.InboundEmailHandler`) parses work item numbers from To address or Subject line and creates WorkItemComment__c records
- New `DeliveryEmailService` sends outbound comment notification emails with reply-to routing back through the inbound handler for email-based collaboration
- Supported patterns: `workitem-T0039`, `T-0039`, `T0039`
- Reply quote text automatically stripped for clean comment bodies
- Feature gated by `EnableEmailNotificationsDateTime__c` user-level setting
- New "Email" picklist value on `WorkItemComment__c.SourcePk__c`

### PR #441 — Timeline View LWC

- New `DeliveryTimelineController` returns active work items with date ranges grouped by NetworkEntity
- New `deliveryTimelineView` LWC: CSS Grid-based horizontal Gantt chart with zoom (week/month/quarter), scroll controls, today-line marker, stage colors from workflow config, click-to-navigate
- New **Delivery Timeline** tab added to both Lightning apps
- Tab visibility added to both permission sets
- 7 test methods covering filters, fallback dates, empty states, unassigned entities

### PR #440 — Saved board filters

- New `DeliverySavedFilter__c` custom object with Private sharing model (LabelTxt__c, FilterJsonTxt__c, DefaultSetDateTime__c, WorkflowTypeTxt__c)
- New `DeliverySavedFilterController` with getSavedFilters, saveBoardFilter, deleteSavedFilter methods
- Dropdown menu in board filter toolbar for loading saved filters
- Save modal for naming and setting default filters
- Default filters auto-apply on board load
- Up to 50 filters per user per workflow type

### PR #439 — Document versioning

- Regenerating a document for the same entity+period+template now creates a new version instead of overwriting
- Old document status set to **Superseded**
- New document gets incremented `VersionNumber__c` and links to old via `PreviousVersionId__c` (self-lookup)
- Superseded documents excluded from A/R prior balance calculations
- 5 new test methods covering version chain, independence, and balance exclusion

### PR #438 — Client-facing invoice approval flow

- New `approveDocumentByToken` and `disputeDocumentByToken` methods on DeliveryDocumentController
- New Public API endpoints: `POST /api/document-approve`, `POST /api/document-dispute`, `GET /api/documents/{token}`
- New field: `DeliveryDocument__c.DisputeReasonTxt__c` (LongTextArea 5000)
- New picklist values: "Approved" on StatusPk__c, "Approval" on TypePk__c, "Document_Action" on ActionTypePk__c
- Permission set updates: DisputeReasonTxt__c on Guest + Admin sets
- 9 new test methods across controller + API service

### PR #437 — Custom app icon + stage gate relaxation

- DeliveryHubLogo SVG static resource (package box with checkmark in Salesforce blue)
- Logo wired to both Delivery Hub and Delivery Hub Admin Lightning apps for App Launcher visibility
- Gate 3 (developer assignment check) relaxed to trigger at In Development only, removing premature block at Ready for Development

### PR #436 — Platform events for sync, escalation, and documents

- New `DeliverySync__e` platform event published by DeliverySyncItemProcessor on every sync completion
- New `DeliveryEscalation__e` platform event published by DeliveryEscalationService when rules fire
- New `DeliveryDocEvent__e` platform event published by DeliveryDocumentController on document lifecycle events
- All three are HighVolume events enabling external systems to subscribe without polling

### PR #435 — Enhanced portal time entry

- `GET /api/work-logs` now accepts optional `workItemId` query parameter for filtering
- `POST /api/log-hours` validates work item belongs to authenticated entity (403 if cross-entity)
- Portal time entries now create ActivityLog__c records for audit
- 3 new test methods: cross-entity blocking, activity log creation, workItemId filter

### PR #434 — Hide empty columns toggle + In Flight list view

- New "Hide Empty Columns" toggle in board toolbar
- In Flight list view updated with: Number, Sort Order, ETA, Description, Stage, Budget Variance, Logged Hours, Est Hours, Created Date

### PR #433 — Demo org flow

- New CCI flow: `cci flow run demo_org --org dev`
- Creates scratch org, deploys package, assigns permissions
- Loads realistic sample data: 2 entities, 10 work items across 8 stages, 7 work requests, 21 work logs (108h), 4 comments, 1 draft invoice
- Configures org defaults (activity logging, field tracking, board metrics)
- Schedules all background jobs (poller, cleanup, digest, reconciliation)

### PR #432 — Copy public link LockerService fix

- `navigator.clipboard.writeText()` is blocked by Lightning LockerService
- Switched to hidden textarea + `execCommand('copy')` fallback that works in all contexts

### PR #431 — Task API versioned URL

- Moved DeliveryTaskAPI to `/deliveryhub/v1/tasks/*` (from `/delivery/tasks/*`)
- Aligns with URL convention used by sync, public API, and bounty endpoints
- **Breaking change**: External integrations must update their base URL

### PR #430 — Settings runtime behavior tests

- New test methods verifying configurable settings control runtime behavior:
  - ActivityLogRetentionDaysNumber__c (30 days vs default 90)
  - EscalationCooldownHoursNumber__c (1h and 72h vs default 24h)
  - SyncRetryLimitNumber__c (1 vs default 3)
  - ReconciliationHourNumber__c (non-matching hour suppresses reconciler)

### PR #429 — Documentation update for PRs #424-#428

- README, GETTING_STARTED, ARCHITECTURE, CHANGELOG, PUBLIC_API_GUIDE updated for configurable settings, dynamic forms, PDF hyperlinks, record page assignments, zero-hour filtering, and settings page overhaul

### PR #428 — Configurable settings wired into Apex + admin dynamic forms + PDF hyperlinks

- **Configurable settings**: Four operational parameters previously hardcoded in Apex are now read from `DeliveryHubSettings__c` at runtime:
  - `ReconciliationHourNumber__c` (default 6) — controls the GMT hour for daily sync reconciliation
  - `SyncRetryLimitNumber__c` (default 3) — max retry attempts for failed sync items
  - `ActivityLogRetentionDaysNumber__c` (default 90) — activity log purge threshold
  - `EscalationCooldownHoursNumber__c` (default 24) — minimum hours between re-escalating the same work item
- **Dynamic Forms**: WorkItem Admin record page converted from page layout to Dynamic Forms with field-level conditional visibility
- **PDF hyperlinks**: Work item names in invoice PDFs are now clickable links to their Salesforce records (both work items table and time log detail table)
- **PMD compliance**: Non-final static fields renamed to camelCase

### PR #427 — LWC placements on record pages

- `deliveryScore` placed on WorkItem record page sidebar
- `deliveryDocumentViewer` placed on Document record page (Preview tab)
- `deliverySyncRetryPanel` placed on NetworkEntity record page sidebar

### PR #426 — Settings page overhaul

- DateTime activation toggles replace boolean switches for feature flags (e.g., Work Log Approval records the exact activation timestamp)
- Four new configurable settings exposed in the Settings UI: reconciliation hour, sync retry limit, activity log retention days, escalation cooldown hours
- Settings container redesigned with grouped cards

### PR #425 — Zero-hour invoice filtering

- Work items with zero logged hours in the billing period are automatically excluded from generated invoices

### PR #424 — Record page assignments + VF URL fix + PDF page-break fix

- Record page assignments added for all Lightning apps (Delivery Hub + Delivery Hub Admin)
- Visualforce `DeliveryDocumentPdf.page` uses runtime namespace detection instead of `%%%NAMESPACE_PREFIX%%%` merge tokens
- PDF page-break CSS fix for multi-page documents
- Invoice footer now includes a cloudnimbusllc.com hyperlink

---

## [0.149.0] — 2026-03-17

### PR #423 — Final PMD compliance

- Zero PMD violations across the entire codebase

### PR #422 — DashboardController PMD + record page guide

- DashboardController PMD compliance
- Record page assignment documentation
