# Architecture

Delivery Hub is an unlocked Salesforce package in the `delivery` namespace. Everything runs in the org it is installed in. That org is the source of truth.

This page describes the code on `main`. Parts that are not in release 0.302.0.2 are marked. Older, longer descriptions are in the [archive](archive/architecture/).

---

## The parts

The package grew in layers. The first one is the product. The rest are optional.

| Layer | What it does | Main objects | Main classes |
|---|---|---|---|
| Core work | Items, requests, hours, comments, invoices | `WorkItem__c`, `WorkRequest__c`, `WorkLog__c`, `WorkItemComment__c`, `WorkItemDependency__c`, `DeliveryDocument__c`, `DeliveryTransaction__c` | `DeliveryTriageController`, `DeliveryWorkApprovalService`, `DeliveryTimeLoggerController`, `DeliveryDocGenerationService` |
| Integration | Email, Slack, webhooks, and sync for existing connections | `NetworkEntity__c`, `SyncItem__c` | `DeliveryInboundEmailHandler`, `DeliverySlackService`, `DeliveryWebhookReceiverApi`, `DeliverySyncEngine` |
| Observability | Activity trail and a daily digest | `ActivityLog__c`, `WatcherDigest__c` | `DeliveryAuditChainService`, `DeliveryFieldTrackingService`, `DeliveryWatcherService` |
| Feature catalog | A list of features to turn on or off | `Feature__c`, `FeatureDependency__c` | `DeliveryFeatureCatalogController`, `DeliveryFeatureGraphService` |
| Onboarding tracks | Lessons to finish before turning on a feature | `OnboardingProgress__c` | `DeliveryOnboardingService` |
| Dev-loop mirror | A record for each scratch org | `ScratchOrgInstance__c` | `DeliveryPublicApiService` |
| Sample data | Templates for loading sample records | `DatasetTemplate__c`, `DatasetTemplateAssignment__c` | `DeliveryDatasetController` |
| Feature approvals | Ask someone to turn a feature on | `FeatureToggleRequest__c`, `FeatureToggleApproval__c` | `DeliveryFeatureApprovalService` |

There are two kinds of approval, on purpose. Feature approvals decide whether a feature is turned on. Work approvals decide whether work goes ahead, and the decision is saved on the `WorkRequest__c`.

---

## Core objects

| Object | What one record is | Fields worth knowing |
|---|---|---|
| `NetworkEntity__c` | A company: a client, or your own company as the vendor | `EntityTypePk__c`, `StatusPk__c`, `DefaultHourlyRateCurrency__c`, `ContactEmailTxt__c`, `AddressTxt__c` |
| `WorkItem__c` | A piece of work | `BriefDescriptionTxt__c`, `StageNamePk__c`, `ClientNetworkEntityLookup__c`, `EstimatedHoursNumber__c`, `ClientPreApprovedHoursNumber__c`, `ActivatedDateTime__c`, `WorkflowTypeTxt__c` |
| `WorkRequest__c` | An offer to do that work for some hours, and the decision on it | `WorkItemId__c`, `DeliveryEntityLookup__c`, `StatusPk__c`, `QuotedHoursNumber__c`, `PreApprovedHoursNumber__c`, `HourlyRateCurrency__c`, `ApproverUserLookup__c`, `DecisionDateTime__c`, `StandDownReasonTxt__c` |
| `WorkLog__c` | Hours worked on a date | `RequestId__c`, `WorkItemLookup__c`, `HoursLoggedNumber__c`, `WorkDateDate__c`, `StatusPk__c` |
| `WorkItemComment__c` | A comment | `WorkItemId__c`, `BodyTxt__c`, `AuthorTxt__c`, `SourcePk__c` |
| `WorkItemDependency__c` | One item waits for another | `BlockingWorkItemLookup__c`, `BlockedWorkItemLookup__c` |
| `DeliveryDocument__c` | An invoice, agreement or report | `NetworkEntityId__c`, `TemplatePk__c`, `StatusPk__c`, `SnapshotTxt__c`, `TotalHoursNumber__c`, `TotalCurrency__c`, `VersionNumber__c`, `PreviousVersionLookup__c` |
| `DocumentAction__c` | One signature slot on a document | `DocumentId__c`, `SignerNameTxt__c`, `SignerTokenTxt__c`, `StatusPk__c` |
| `DeliveryTransaction__c` | A payment or other amount against a document | `DocumentId__c`, `TypePk__c`, `AmountCurrency__c`, `TransactionDateDate__c` |
| `ActivityLog__c` | Something that happened | `ActionTypePk__c`, `RecordIdTxt__c`, `ContextDataTxt__c`, `HashChainTxt__c` |

Field names follow [FIELD_NAMING.md](FIELD_NAMING.md).

On `main`, not in 0.302.0.2: `DraftItem__c`, a proposed item drafted from a note and waiting for a person to accept it.

---

## Work approval

```
Draft  ->  Offer Sent  ->  Accepted    (approve)
                       ->  Inactive    (decline, or move to backlog)
```

- `DeliveryWorkApprovalService` makes the decisions. It is `global`, so scripts in your org can call it.
- Approving sets `ClientPreApprovedHoursNumber__c` on the item. Approving extra hours adds to it.
- The approver comes from `ApproverUserIdTxt__c` on `DeliveryHubSettings__c`. `ApproverBackupUserIdTxt__c` names a stand-in.
- `DiscretionaryThresholdHoursNumber__c` and `DiscretionaryMonthlyCapHoursNumber__c` let small requests through without a decision, through `submitForApproval`. Blank means every request waits for a person.

### Hours over the approved amount

`DeliveryWorkCapEnforcementService` runs when hours are saved.

- By default the hours are saved. The request moves to Budget Hold and the approver is told.
- With `EnforceApprovalCapDateTime__c` set, the hours are refused.
- An item with no approved hours has no limit.

---

## Documents and invoices

`DeliveryDocumentController` is the entry point. The work is split between:

| Class | Job |
|---|---|
| `DeliveryDocGenerationService` | Collects the data, saves it as a JSON snapshot, works out the total, keeps versions |
| `DeliveryDocQueryService` | Reads documents |
| `DeliveryDocEmailService` | Sends, previews and schedules the email with the PDF |
| `DeliveryDocPaymentService` | Payments and what is still owed |
| `DeliveryDocApprovalService` | Approve or dispute a document by its public link |
| `DeliveryDocActionService` | Signature slots and signing |

An invoice counts work logs dated in the period, on items whose `ClientNetworkEntityLookup__c` is that client, where the log is Approved or has no status. The rate is `HourlyRateCurrency__c` on the request, then `BillableRateCurrency__c` on the item, then `DefaultHourlyRateCurrency__c` on the client.

The company named on the document is the oldest `NetworkEntity__c` of type Vendor or Both.

Templates that ship: Invoice, Status Report, Client Agreement, Contractor Agreement and Security Audit (`DocumentTemplate__mdt`). For signing, see [DOCUMENT_ACTIONING_FEATURE.md](DOCUMENT_ACTIONING_FEATURE.md).

---

## Workflows

The board reads its stages from custom metadata.

| Type | What it holds |
|---|---|
| `WorkflowType__mdt` | A workflow. Seven ship: Software Delivery, Loan Approval, Change Management, Implementation Project, Onboarding Checklist, Operations, Support Triage |
| `WorkflowStage__mdt` | A stage: name, colors, order and allowed moves |
| `WorkflowPersonaView__mdt` | Which stages each kind of user sees as columns |
| `WorkflowStageRequirement__mdt` | Fields to fill in before a stage |
| `WorkflowEscalationRule__mdt` | What to do when an item stays too long |

`DeliveryWorkflowConfigService` reads them. The steps in the user guide are written for Software Delivery.

---

## Background work

Once an administrator has started it, `DeliveryHubScheduler` runs every 15 minutes, as four scheduled jobs named "Delivery Hub Sync". Each run checks many small tasks: escalations, recurring items, invoices, reminders, digests and sync. Most stop at once unless their setting is on.

Settings live in `DeliveryHubSettings__c`, a hierarchy custom setting. A field ending in `DateTime__c` is a switch. A date means on. Blank means off.

---

## APIs

All paths start with `/services/apexrest/delivery`.

| Path | Class | For |
|---|---|---|
| `/deliveryhub/v1/api/*` | `DeliveryPublicApiService` | Websites and other systems. See the [API guide](PUBLIC_API_GUIDE.md) |
| `/deliveryhub/v1/tasks/*` | `DeliveryTaskAPI` | Build tools and agents |
| `/deliveryhub/v1/bounties/*` | `DeliveryBountyApiService` | Fixed-price work. See the [bounty guide](BOUNTY_API_GUIDE.md) |
| `/deliveryhub/v1/webhook/*` | `DeliveryWebhookReceiverApi` | Incoming webhooks, such as Slack |
| `/sign/*` | `DeliveryDocActionRestApi` | Signing a document |
| `/deliveryhub/v1/sync/*` | `DeliveryHubSyncService` | No longer offered. Kept for existing connections. See the [archived guide](archive/sync/SYNC_API_GUIDE.md) |

Platform events for other systems: `DeliveryDocEvent__e`, `DeliveryEscalation__e` and `DeliverySync__e`. `DeliveryWorkItemChange__e` refreshes open screens.

---

## Permissions

| Permission set | For |
|---|---|
| `DeliveryHubApp` | Everyone who works with items |
| `DeliveryHubAdmin_App` | Administrators |
| `DeliveryHubGuestUser` | The guest user of a public Salesforce Site |
| `Delivery_Hub_Gantt_Fullscreen` | The full-screen timeline |

The groups `DeliveryHubUser` and `DeliveryHubAdmin` bundle them. `DeliveryUserTriggerHandler` assigns the first two to active standard users, following `UserAutoAssignConfig__mdt`.

Many services run `without sharing` and use `WITH SYSTEM_MODE`. That is deliberate for API and background code. Those classes check access themselves. `DeliveryAccessService` holds the checks for approvers and administrators.

For audit and security details, see [SECURITY.md](../SECURITY.md).

---

## Triggers

One trigger per object. Each hands over to a handler or service class. The triggers are in `force-app/main/default/triggers`. The ones that matter most:

| Trigger | What it does |
|---|---|
| `DeliveryWorkItemTrigger` | Default values, stage times, live screen updates, history |
| `DeliveryWorkRequestTrigger` | Request changes and roll-ups |
| `DeliveryWorkLogTrigger` | Approval status and the approved-hours check |
| `DeliveryDocumentTrigger` | Document lifecycle |
| `DeliveryTransactionTrigger` | Records changes to payments |
| `DeliveryActivityLogTrigger` | Hash on new log rows, and blocks deleting rows on legal hold |
| `DeliveryUserTrigger` | Gives permission sets to new users |
