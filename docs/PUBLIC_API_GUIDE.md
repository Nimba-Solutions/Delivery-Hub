# Delivery Hub Public API Guide

## Quick Start

Get your first API response in 3 steps:

**Step 1** -- Generate an API key and create a NetworkEntity:

```apex
delivery__NetworkEntity__c entity = new delivery__NetworkEntity__c(
    Name = 'My App',
    delivery__EntityTypePk__c = 'Client',
    delivery__StatusPk__c = 'Active',
    delivery__ApiKeyTxt__c = EncodingUtil.convertToHex(Crypto.generateAesKey(256)),
    delivery__ConnectionStatusPk__c = 'Connected'
);
insert entity;
System.debug('API Key: ' + entity.delivery__ApiKeyTxt__c);
```

**Step 2** -- Get your org's access token:

```bash
sf org display --target-org YOUR_ORG_ALIAS --json
```

**Step 3** -- Make your first call:

```bash
curl -s \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/dashboard" \
  | python -m json.tool
```

You should see a JSON response with `"success": true` and your dashboard data.

---

## Overview

The Public API allows non-Salesforce clients (websites, mobile apps, external platforms) to interact with Delivery Hub data. All requests are authenticated via API key. Routes for clients return only that company's data. The feature routes, the scratch-org routes and `/api/board-summary` are for your own tools.

**Endpoint base**: `/services/apexrest/delivery/deliveryhub/v1/api/`

**Authentication**: Every request must include an `X-Api-Key` header containing a valid API key associated with a Connected NetworkEntity record.

**Response format**: All responses return JSON with this envelope:

```json
{
    "success": true,
    "data": { ... }
}
```

Error responses:

```json
{
    "success": false,
    "error": "Error message describing what went wrong."
}
```

---

## Endpoints

### Portal & work items

| Method | Endpoint | Description |
|--------|----------|-------------|
| GET | `/api/dashboard` | Portal dashboard with counts and phase distribution |
| GET | `/api/work-items` | List work items, optionally filtered by status |
| GET | `/api/work-items/{id}` | Full detail for a single work item |
| POST | `/api/work-items` | Create a new work item request |
| POST | `/api/work-items/{id}/comments` | Add a comment to a work item |
| GET | `/api/activity-feed` | Unified timeline of comments, work logs, and changes |
| GET | `/api/conversations` | Comment threads for entity work items |
| GET | `/api/work-logs` | All work logs for the authenticated entity (filter: `?workItemId=`) |
| POST | `/api/log-hours` | Create a new work log entry |
| GET | `/api/pending-approvals` | Draft work logs awaiting approval |
| POST | `/api/approve-worklogs` | Batch approve draft work logs |
| POST | `/api/reject-worklogs` | Batch reject draft work logs |
| GET | `/api/board-summary` | **For your own tools.** AI-generated summary of active work (returns `summary: null` when AI is not configured or no data) |
| GET | `/api/files` | Files attached to the entity's work items |

### Portal-user (multi-entity) headers

**Access code.** When `RequirePortalCodeDateTime__c` is set in Delivery Hub settings (it is in new installs), every call that sends `X-Portal-User` must also send that person's access code in `X-Portal-Token`. Without it the answer is 403. Orgs that upgrade keep the old behavior until an admin sets it.

| Header | Description |
|--------|-------------|
| `X-Portal-User` | Email of the portal user (validated against `PortalAccess__c`) |
| `?entityId=<id>` query param | When `X-Portal-User` is present, selects which of the user's entities the request is scoped to |

| Method | Endpoint | Description |
|--------|----------|-------------|
| GET | `/api/my-entities` | Entities accessible by the portal user (requires `X-Portal-User`) |
| GET | `/api/portal-users` | Portal users for the active entity (requires `X-Portal-User`) |

### Documents & signing

| Method | Endpoint | Description |
|--------|----------|-------------|
| GET | `/api/documents` | Generated documents (invoices, statements) for the entity |
| GET | `/api/documents/{token}` | Document detail by public token — includes `signingRequired`, `signingComplete`, `signingSlots[]`, `hashChainVerified` for signing-required templates |
| POST | `/api/document-approve` | Approve a document by public token |
| POST | `/api/document-dispute` | Dispute a document with reason by public token |
| POST | `/sign/{signerToken}` | Public signing endpoint — accepts `Text` or `Image` (base64 PNG) signatures. No `X-Api-Key` required; signer token is the credential. See [DOCUMENT_ACTIONING_FEATURE.md](DOCUMENT_ACTIONING_FEATURE.md). |

### Feature cockpit (Layer 8 — approvals)

These routes are **org-wide, not entity-scoped**. Any caller with a valid `X-Api-Key` can read/submit feature requests; entity-scoping is not currently applied. Per-tenant feature scoping is on the v2 roadmap.

| Method | Endpoint | Description |
|--------|----------|-------------|
| POST | `/api/features/{name}/toggle` | Submit a `FeatureToggleRequest__c`. Body: `{ "action": "Enable" \| "Disable", "reason": "..." }`. **Idempotent** (PR #813) — submitting the same `(feature, action)` while a Pending or Granted row exists returns the existing requestId rather than inserting a duplicate. |
| GET | `/api/feature-toggle-requests` | Paginated list. Filters: `?status=Pending\|Granted\|Applied\|Rejected\|RolledBack`, `?feature=<name>`, `?pageOffset=<n>`. Returns `{data, offset, pageSize, hasMore}` envelope (PR #813). |
| POST | `/api/feature-toggle-approvals/{id}/grant` | Approver grants an approval step. Body: `{ "note": "..." }`. Caller is asserted to be the assigned approver (PR #815). |
| POST | `/api/feature-toggle-approvals/{id}/reject` | Approver rejects an approval step. Body: `{ "note": "..." }`. Caller-is-approver enforced. |

### Dev-loop mirror (Layer 6)

These routes are intentionally **tenant-less** (no portal-entity scoping). They're invoked by CI / GitHub Actions to record scratch-org provenance. The X-Api-Key check still authenticates the caller.

| Method | Endpoint | Description |
|--------|----------|-------------|
| POST | `/api/scratch-orgs` | Insert a `ScratchOrgInstance__c` row. Body: `{branch, orgId, loginUrl, cciFlow, workItemName (opt), expiresAt (opt ISO-8601), autoCreateWorkItem (opt bool)}`. Returns `{id, state: "Active", workItemId, workItemAutoCreated}`. |
| PATCH | `/api/scratch-orgs/{id}` | Update state on teardown. Body: `{state, lastSyncAt (opt)}`. State must match a `ScratchOrgState` GVS value. **Rate-limited** since PR #813 (previously bypassed the gate). |

### Monitoring & onboarding (read-only)

| Method | Endpoint | Description |
|--------|----------|-------------|
| GET | `/api/watcher-health` | **Entity-scoped.** Returns the caller's slice of the most recent Watcher digest run: `{lastRunAt, overallStatus, flaggedWorkItemCount, flaggedDocumentCount, flaggedWorkItems[], flaggedDocuments[]}`. The Watcher digest itself is org-wide; this endpoint filters the flagged-Id payloads down to records the calling entity owns — it never exposes another tenant's flagged items, the org-wide signal totals, the internal digest body, recipient list, or Slack payload. |
| GET | `/api/onboarding-progress` | **Subject-scoped via the `X-Portal-User` header.** Returns onboarding-track progress for the user that email resolves to: `[{track, startedAt, completedAt, isComplete, walkthroughScheduledAt, walkthroughCompletedAt, lessonsCompletedCount}]`. Optional `?track=<DeveloperName>` filters to one track. Quiz score/attempts are intentionally **omitted** (PII minimisation). An email that matches no active Salesforce User returns an empty list. |

---

### GET /api/dashboard

Returns a portal dashboard scoped to the authenticated NetworkEntity. Includes active/completed/attention counts, phase distribution, recently completed items, and a recent activity feed.

**Request**:

```bash
curl -s \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/dashboard"
```

**Response** (200):

```json
{
    "success": true,
    "data": {
        "entityName": "cloudnimbusllc.com",
        "activeCount": 12,
        "completedCount": 47,
        "attentionCount": 3,
        "phases": [
            { "label": "Planning", "count": 2 },
            { "label": "Approval", "count": 1 },
            { "label": "Development", "count": 5 },
            { "label": "Testing", "count": 2 },
            { "label": "UAT", "count": 1 },
            { "label": "Deployment", "count": 1 }
        ],
        "recentCompleted": [
            {
                "id": "a00xx0000000001AAA",
                "name": "WI-0042",
                "title": "Deploy analytics dashboard",
                "stage": "Done",
                "lastModified": "2026-03-08T14:30:00.000Z"
            }
        ],
        "recentActivity": [
            {
                "id": "a00xx0000000002AAA",
                "name": "WI-0043",
                "title": "Build login page",
                "stage": "In Development",
                "lastModified": "2026-03-09T09:15:00.000Z"
            }
        ]
    }
}
```

**Response fields**:

| Field | Type | Description |
|-------|------|-------------|
| `entityName` | String | Name of the authenticated NetworkEntity |
| `activeCount` | Integer | Work items not in a terminal stage |
| `completedCount` | Integer | Work items in a terminal stage (all time) |
| `attentionCount` | Integer | Work items in an attention stage (needs client input) |
| `phases` | Array | Distribution of active items across 6 delivery phases |
| `phases[].label` | String | Phase name: Planning, Approval, Development, Testing, UAT, Deployment |
| `phases[].count` | Integer | Number of active items in this phase |
| `recentCompleted` | Array | Last 5 completed work items |
| `recentActivity` | Array | Last 5 modified work items (any status) |

---

### GET /api/work-items

Returns work items for the authenticated entity, optionally filtered by status.

**Query parameters**:

| Parameter | Required | Values | Description |
|-----------|----------|--------|-------------|
| `status` | No | `active`, `completed`, `attention` | Filter by status group. Omit for all items. |

**Request**:

```bash
# All items
curl -s \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/work-items"

# Filtered by status
curl -s \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/work-items?status=active"
```

**Response** (200):

```json
{
    "success": true,
    "data": [
        {
            "id": "a00xx0000000001AAA",
            "name": "WI-0001",
            "title": "Build login page",
            "stage": "In Development",
            "lastModified": "2026-03-09T09:15:00.000Z",
            "priority": "High",
            "eta": "2026-03-15",
            "descriptionPreview": "Create a responsive login page with OAuth support...",
            "requestType": "Internal"
        }
    ]
}
```

**Response fields per item**:

| Field | Type | Description |
|-------|------|-------------|
| `id` | String | Salesforce record ID |
| `name` | String | Auto-number (e.g., WI-0001) |
| `title` | String | Brief description / title |
| `stage` | String | Current workflow stage |
| `lastModified` | DateTime | Last modification timestamp |
| `priority` | String | Priority level (Critical, High, Medium, Low) |
| `eta` | Date | Calculated estimated completion date (may be null) |
| `descriptionPreview` | String | First 150 chars of description, HTML stripped |
| `requestType` | String | Request type (Internal, External, Bug, Enhancement, etc.) |

**Limit**: Returns up to 100 items per request.

---

### GET /api/work-items/{id}

Returns full detail for a single work item including comments, file count, and the stage pipeline.

**Request**:

```bash
curl -s \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/work-items/a00xx0000000001AAA"
```

**Response** (200):

```json
{
    "success": true,
    "data": {
        "id": "a00xx0000000001AAA",
        "name": "WI-0001",
        "title": "Build login page",
        "stage": "In Development",
        "priority": "High",
        "lastModified": "2026-03-09T09:15:00.000Z",
        "eta": "2026-03-15",
        "description": "Create a responsive login page with OAuth support.",
        "requestType": "Internal",
        "createdDate": "2026-03-01T10:00:00.000Z",
        "networkEntityId": "a01xx0000000001AAA",
        "estimatedDays": 3.0,
        "estimatedHours": 24.0,
        "loggedHours": 8.5,
        "comments": [
            {
                "id": "a02xx0000000001AAA",
                "body": "Started working on the OAuth integration.",
                "author": "Developer",
                "createdDate": "2026-03-02T14:00:00.000Z",
                "source": "Salesforce"
            }
        ],
        "fileCount": 2,
        "stages": [
            "Backlog", "Scoping In Progress", "Ready for Sizing",
            "Ready for Development", "In Development", "Ready for QA",
            "QA In Progress", "Ready for Client UAT", "In Client UAT",
            "Ready for Deployment", "Deploying", "Done"
        ]
    }
}
```

**Response fields**:

| Field | Type | Description |
|-------|------|-------------|
| `id` | String | Salesforce record ID |
| `name` | String | Auto-number |
| `title` | String | Brief description / title |
| `stage` | String | Current workflow stage |
| `priority` | String | Priority level |
| `lastModified` | DateTime | Last modification timestamp |
| `eta` | Date | Calculated estimated completion date |
| `description` | String | Full description (may contain HTML) |
| `requestType` | String | Request type |
| `createdDate` | DateTime | Record creation timestamp |
| `networkEntityId` | String | Owning NetworkEntity ID |
| `estimatedDays` | Decimal | Developer-day size estimate |
| `estimatedHours` | Decimal | Estimated hours |
| `loggedHours` | Decimal | Total logged hours |
| `comments` | Array | All comments (up to 200), ordered by creation date ascending |
| `comments[].id` | String | Comment record ID |
| `comments[].body` | String | Comment text |
| `comments[].author` | String | Author name (defaults to "System" if blank) |
| `comments[].createdDate` | DateTime | Comment creation timestamp |
| `comments[].source` | String | Origin: Salesforce, Client, Sync, Portal |
| `fileCount` | Integer | Number of files attached to this work item |
| `stages` | Array | Ordered list of major stage labels for rendering a progress bar |

**Errors**:

| Code | Condition |
|------|-----------|
| 403 | Work item exists but belongs to a different NetworkEntity |
| 500 | Work item ID not found or invalid |

---

### POST /api/work-items

Creates a new work item request associated with the authenticated entity.

**Request**:

```bash
curl -s -X POST \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "title": "Add dark mode",
    "description": "Users want a dark theme option for the dashboard.",
    "priority": "Medium",
    "type": "Enhancement"
  }' \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/work-items"
```

**Request body**:

| Field | Required | Type | Description |
|-------|----------|------|-------------|
| `title` | Yes | String | Brief description of the request. Prefixed with `[Portal]` automatically. |
| `description` | No | String | Detailed description |
| `priority` | No | String | Priority level. Defaults to `Medium`. Values: Critical, High, Medium, Low. |
| `type` | No | String | Request type. Defaults to `Internal`. Values: Internal, External, Bug, Enhancement, etc. |

**Response** (201):

```json
{
    "success": true,
    "data": {
        "id": "a00xx0000000003AAA",
        "status": "Created"
    }
}
```

The created work item starts in stage `Backlog` with `StatusPk__c = 'New'` and `ActivatedDateTime__c` set to the current timestamp.

**Errors**:

| Code | Condition |
|------|-----------|
| 400 | Missing request body, or **both** `title` and `description` are blank (v0.200 blank-create guard — a single non-blank field is enough to pass) |

---

### POST /api/work-items/{id}/comments

Adds a comment to an existing work item. The work item must belong to the authenticated entity.

**Request**:

```bash
curl -s -X POST \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"body": "Can we get an update on this?"}' \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/work-items/a00xx0000000001AAA/comments"
```

**Request body**:

| Field | Required | Type | Description |
|-------|----------|------|-------------|
| `body` | Yes | String | Comment text |

**Response** (201):

```json
{
    "success": true,
    "data": {
        "id": "a02xx0000000002AAA",
        "status": "Created"
    }
}
```

Comments created via the API are automatically tagged with `AuthorTxt__c = 'Portal User'` and `SourcePk__c = 'Client'`.

**Errors**:

| Code | Condition |
|------|-----------|
| 400 | Missing request body, blank comment body, or missing work item ID in URL |
| 403 | Work item belongs to a different NetworkEntity |
| 404 | Work item not found |

---

### GET /api/activity-feed

Returns a unified, chronologically-sorted timeline of comments, work logs, and activity logs (stage/field changes) across all work items for the authenticated entity. Supports filtering by event type and pagination.

**Query parameters**:

| Parameter | Required | Values | Description |
|-----------|----------|--------|-------------|
| `filterType` | No | `all`, `comments`, `hours`, `changes` | Filter by event type. Defaults to `all`. |
| `pageOffset` | No | Integer (0-based) | Page offset for pagination. Defaults to `0`. |

**Request**:

```bash
# All activity
curl -s \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/activity-feed"

# Filtered to comments only, page 2
curl -s \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/activity-feed?filterType=comments&pageOffset=1"
```

**Response** (200):

```json
{
    "success": true,
    "data": {
        "events": [
            {
                "id": "a04xx0000000001AAA",
                "type": "comment",
                "timestamp": "2026-03-10T14:30:00.000Z",
                "userName": "Alex Morgan",
                "title": "Comment by Alex Morgan",
                "detail": "Started working on the OAuth integration.",
                "icon": "standard:feedback",
                "workItemId": "a00xx0000000001AAA",
                "workItemName": "WI-0042",
                "workItemDescription": "Deploy analytics dashboard",
                "source": "Salesforce"
            },
            {
                "id": "a05xx0000000001AAA",
                "type": "worklog",
                "timestamp": "2026-03-10T12:00:00.000Z",
                "userName": "Jane Smith",
                "title": "2.5h logged by Jane Smith",
                "detail": "Implemented login flow (Work date: 2026-03-10)",
                "icon": "standard:timesheet",
                "workItemId": "a00xx0000000002AAA",
                "workItemName": "WI-0043",
                "workItemDescription": "Build login page",
                "hours": 2.5,
                "status": "Draft"
            },
            {
                "id": "a06xx0000000001AAA",
                "type": "stage_change",
                "timestamp": "2026-03-09T16:45:00.000Z",
                "userName": "System",
                "title": "Stage changed to In Development",
                "detail": "Ready for Development \u2192 In Development",
                "icon": "standard:record",
                "workItemId": "a00xx0000000001AAA",
                "workItemName": "WI-0042",
                "workItemDescription": "Deploy analytics dashboard"
            }
        ],
        "totalCount": 87,
        "hasMore": true
    }
}
```

**Response fields**:

| Field | Type | Description |
|-------|------|-------------|
| `events` | Array | Paginated list of activity events (25 per page), sorted newest first |
| `events[].id` | String | Record ID of the source record (comment, work log, or activity log) |
| `events[].type` | String | Event type: `comment`, `worklog`, `stage_change`, or `field_change` |
| `events[].timestamp` | DateTime | When the event occurred |
| `events[].userName` | String | User who performed the action (defaults to "System" if unknown) |
| `events[].title` | String | Human-readable summary of the event |
| `events[].detail` | String | Additional detail (comment preview, hour description, change values) |
| `events[].icon` | String | SLDS icon name for rendering |
| `events[].workItemId` | String | Associated WorkItem ID |
| `events[].workItemName` | String | Work item auto-number (e.g., WI-0042) |
| `events[].workItemDescription` | String | Work item title / brief description |
| `events[].source` | String | Comment source: Salesforce, Client, Sync, Portal (comments only) |
| `events[].hours` | Decimal | Hours logged (work log events only) |
| `events[].status` | String | Work log status: Draft, Approved, Rejected (work log events only) |
| `totalCount` | Integer | Total number of events matching the filter (before pagination) |
| `hasMore` | Boolean | Whether more pages are available |

---

### GET /api/work-logs

Returns all work logs for the authenticated entity's work items, ordered by creation date descending.

**Query parameters**:

| Parameter | Required | Values | Description |
|-----------|----------|--------|-------------|
| `workItemId` | No | Salesforce ID | Filter to work logs for a specific work item. Omit for all work logs. |

**Request**:

```bash
# All work logs for the entity
curl -s \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/work-logs"

# Work logs for a specific work item
curl -s \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/work-logs?workItemId=a00xx0000000001AAA"
```

**Response** (200):

```json
{
    "success": true,
    "data": [
        {
            "id": "a05xx0000000001AAA",
            "workItemId": "a00xx0000000001AAA",
            "workItemName": "WI-0042",
            "workItemTitle": "Deploy analytics dashboard",
            "hours": 2.5,
            "workDate": "2026-03-10",
            "description": "Implemented OAuth login flow",
            "status": "Draft",
            "userName": "Jane Smith",
            "createdDate": "2026-03-10T14:30:00.000Z"
        }
    ]
}
```

**Response fields per item**:

| Field | Type | Description |
|-------|------|-------------|
| `id` | String | WorkLog record ID |
| `workItemId` | String | Parent WorkItem ID |
| `workItemName` | String | Work item auto-number (e.g., WI-0042) |
| `workItemTitle` | String | Work item brief description / title |
| `hours` | Decimal | Hours logged |
| `workDate` | Date | The date the work was performed |
| `description` | String | Work description / notes |
| `status` | String | Work log status: Draft, Approved, or Rejected |
| `userName` | String | Name of the user who created the log |
| `createdDate` | DateTime | Record creation timestamp |

**Limit**: Returns up to 200 work logs per request.

---

### POST /api/log-hours

Creates a new work log entry for a work item.

**Request**:

```bash
curl -s -X POST \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "workItemId": "a00xx0000000001AAA",
    "hours": 2.5,
    "workDate": "2026-03-10",
    "workNotes": "Implemented OAuth login flow"
  }' \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/log-hours"
```

**Request body**:

| Field | Required | Type | Description |
|-------|----------|------|-------------|
| `workItemId` | Yes | String | The WorkItem ID to log hours against |
| `hours` | Yes | Decimal | Number of hours to log. Must be greater than 0. |
| `workDate` | No | Date (YYYY-MM-DD) | The date the work was performed. Defaults to today if omitted. |
| `workNotes` | No | String | Description of the work performed |

**Response** (201):

```json
{
    "success": true,
    "data": {
        "status": "Logged",
        "hours": 2.5
    }
}
```

The endpoint also creates an `ActivityLog__c` record for portal audit tracking.

**Errors**:

| Code | Condition |
|------|-----------|
| 400 | Missing request body, missing `workItemId`, or `hours` is null/zero/negative |
| 403 | Work item belongs to a different NetworkEntity than the authenticated entity |

---

### GET /api/pending-approvals

Returns draft work logs pending approval for the authenticated entity's work items, ordered by creation date descending.

**Query parameters**:

| Parameter | Required | Values | Description |
|-----------|----------|--------|-------------|
| `pageOffset` | No | Integer (0-based) | Page offset for pagination. Defaults to `0`. |

**Request**:

```bash
curl -s \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/pending-approvals"
```

**Response** (200):

```json
{
    "success": true,
    "data": {
        "approvals": [
            {
                "id": "a05xx0000000001AAA",
                "workItemId": "a00xx0000000001AAA",
                "workItemName": "WI-0042",
                "workItemDescription": "Deploy analytics dashboard",
                "hours": 2.5,
                "workDate": "2026-03-10",
                "description": "Implemented OAuth login flow",
                "userName": "Jane Smith",
                "timestamp": "2026-03-10T14:30:00.000Z",
                "status": "Draft"
            }
        ],
        "totalCount": 5
    }
}
```

**Response fields**:

| Field | Type | Description |
|-------|------|-------------|
| `approvals` | Array | List of draft work logs awaiting approval |
| `approvals[].id` | String | WorkLog record ID |
| `approvals[].workItemId` | String | Parent WorkItem ID |
| `approvals[].workItemName` | String | Work item auto-number (e.g., WI-0042) |
| `approvals[].workItemDescription` | String | Work item title / brief description |
| `approvals[].hours` | Decimal | Hours logged |
| `approvals[].workDate` | Date | The date the work was performed |
| `approvals[].description` | String | Work description / notes |
| `approvals[].userName` | String | Name of the user who created the log |
| `approvals[].timestamp` | DateTime | Work log creation timestamp |
| `approvals[].status` | String | Always `Draft` for pending approvals |
| `totalCount` | Integer | Total number of pending approvals |

**Limit**: Returns up to 200 pending approvals per request.

---

### POST /api/approve-worklogs

Batch approves one or more draft work logs. Changes their status from `Draft` to `Approved`.

**Request**:

```bash
curl -s -X POST \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "workLogIds": ["a05xx0000000001AAA", "a05xx0000000002AAA"]
  }' \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/approve-worklogs"
```

**Request body**:

| Field | Required | Type | Description |
|-------|----------|------|-------------|
| `workLogIds` | Yes | Array of Strings | List of WorkLog IDs to approve |

**Response** (200):

```json
{
    "success": true,
    "data": {
        "status": "Approved",
        "count": 2
    }
}
```

**Response fields**:

| Field | Type | Description |
|-------|------|-------------|
| `status` | String | Always `Approved` |
| `count` | Integer | Number of work logs that were approved |

**Errors**:

| Code | Condition |
|------|-----------|
| 400 | Missing request body |

---

### POST /api/reject-worklogs

Batch rejects one or more draft work logs. Changes their status from `Draft` to `Rejected`.

**Request**:

```bash
curl -s -X POST \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "workLogIds": ["a05xx0000000003AAA"]
  }' \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/reject-worklogs"
```

**Request body**:

| Field | Required | Type | Description |
|-------|----------|------|-------------|
| `workLogIds` | Yes | Array of Strings | List of WorkLog IDs to reject |

**Response** (200):

```json
{
    "success": true,
    "data": {
        "status": "Rejected",
        "count": 1
    }
}
```

**Response fields**:

| Field | Type | Description |
|-------|------|-------------|
| `status` | String | Always `Rejected` |
| `count` | Integer | Number of work logs that were rejected |

**Errors**:

| Code | Condition |
|------|-----------|
| 400 | Missing request body |

---

### GET /api/board-summary

**For your own tools, not for a client's key.** Returns an AI-generated summary of the current board state. Uses the `DeliveryAiController.draftBoardSummary()` method internally. If AI generation fails, returns `null` for the summary field instead of an error.

**Request**:

```bash
curl -s \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/board-summary"
```

**Response** (200):

```json
{
    "success": true,
    "data": {
        "summary": "The board has 12 active items across 3 clients. Development phase has the highest concentration with 5 items. 2 items are blocked awaiting client feedback. WI-0042 and WI-0045 were completed this week."
    }
}
```

**Response fields**:

| Field | Type | Description |
|-------|------|-------------|
| `summary` | String or null | AI-generated board summary text. Returns `null` if AI generation is unavailable. |

---

### GET /api/files

Returns files attached to the authenticated entity's work items. Optionally filter to a single work item.

**Query parameters**:

| Parameter | Required | Values | Description |
|-----------|----------|--------|-------------|
| `workItemId` | No | Salesforce ID | Filter to files attached to a specific work item. Omit for all files. |

**Request**:

```bash
# All files for the entity
curl -s \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/files"

# Files for a specific work item
curl -s \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/files?workItemId=a00xx0000000001AAA"
```

**Response** (200):

```json
{
    "success": true,
    "data": [
        {
            "id": "068xx0000000001AAA",
            "name": "Architecture Diagram",
            "extension": "png",
            "size": 245760,
            "createdDate": "2026-03-05T10:30:00.000Z",
            "workItemId": "a00xx0000000001AAA"
        }
    ]
}
```

**Response fields per item**:

| Field | Type | Description |
|-------|------|-------------|
| `id` | String | ContentVersion ID (latest published version) |
| `name` | String | File title / name |
| `extension` | String | File extension (e.g., png, pdf, docx) |
| `size` | Integer | File size in bytes |
| `createdDate` | DateTime | File upload timestamp |
| `workItemId` | String | The WorkItem ID the file is attached to |

**Limit**: Returns up to 500 files per request.

---

### GET /api/documents

Returns generated documents (invoices, statements, reports) for the authenticated entity, ordered by creation date descending.

**Request**:

```bash
curl -s \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/documents"
```

**Response** (200):

```json
{
    "success": true,
    "data": [
        {
            "id": "a07xx0000000001AAA",
            "name": "INV-0001",
            "template": "Invoice",
            "periodStart": "2026-03-01",
            "periodEnd": "2026-03-31",
            "status": "Draft",
            "totalHours": 42.5,
            "totalCost": 3825.00,
            "createdDate": "2026-03-15T09:00:00.000Z"
        }
    ]
}
```

**Response fields per item**:

| Field | Type | Description |
|-------|------|-------------|
| `id` | String | DeliveryDocument record ID |
| `name` | String | Document name / number (e.g., INV-0001) |
| `template` | String | Document template type (e.g., Invoice, Statement, Account_Statement) |
| `periodStart` | Date | Billing period start date |
| `periodEnd` | Date | Billing period end date |
| `status` | String | Document status: Draft, Sent, Paid, Overdue, Cancelled |
| `totalHours` | Decimal | Total hours covered by the document |
| `totalCost` | Decimal | Total monetary amount |
| `createdDate` | DateTime | Document creation timestamp |

**Limit**: Returns up to 100 documents per request.

---

### GET /api/documents/{token}

Returns a single document by its public token. This allows clients to view document details from a shared link without authentication beyond the API key.

**Request**:

```bash
curl -s \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/documents/abc123def456..."
```

**Response** (200):

```json
{
    "success": true,
    "data": {
        "id": "a07xx0000000001AAA",
        "name": "CA-0012",
        "template": "Client_Agreement",
        "periodStart": "2026-03-01",
        "periodEnd": "2026-03-31",
        "status": "Awaiting_Signatures",
        "totalHours": 42.5,
        "totalCost": 3825.00,
        "createdDate": "2026-03-15T09:00:00.000Z",
        "snapshot": { ... },
        "versionNumber": 1,
        "disputeReason": null,
        "signingRequired": true,
        "signingComplete": false,
        "signingSlots": [
            {
                "id": "a08xx0000000001AAA",
                "role": "Sign as Consultant",
                "signerName": "Alex Morgan",
                "signerEmail": "admin@example.com",
                "status": "Completed",
                "signedDate": "2026-04-06T18:42:00.000Z",
                "signerToken": null
            },
            {
                "id": "a08xx0000000002AAA",
                "role": "Sign as Client",
                "signerName": null,
                "signerEmail": null,
                "status": "Pending",
                "signedDate": null,
                "signerToken": "abc123def456..."
            }
        ],
        "hashChainVerified": false,
        "hashChainVerifiedAt": null
    }
}
```

**Signing response fields** (introduced in PR #597):

| Field | Type | Description |
|-------|------|-------------|
| `signingRequired` | Boolean | `true` if the document template has `RequireSigningDateTime__c` filled in (Client Agreement, Contractor Agreement, or any custom signing template). `false` for regular invoices. |
| `signingComplete` | Boolean | `true` only when `signingRequired` is `true`, at least one slot exists, and every slot is `Completed`. |
| `signingSlots` | Array | One entry per signer slot. Empty for documents that do not require signing. |
| `signingSlots[].id` | String | `DocumentAction__c` record id |
| `signingSlots[].role` | String | Signer role label (e.g. "Sign as Consultant", "Sign as Client") |
| `signingSlots[].signerName` | String or null | Signer's full name (null until signed) |
| `signingSlots[].signerEmail` | String or null | Signer's email (null until signed) |
| `signingSlots[].status` | String | `Pending`, `Completed`, or `Voided` |
| `signingSlots[].signedDate` | DateTime or null | When the slot was signed |
| `signingSlots[].signerToken` | String or null | Per-signer access token for the `POST /sign/<token>` endpoint. Rotated to `null` on completion as defense in depth — only pending slots return a non-null token. |
| `hashChainVerified` | Boolean | Result of the built-in chain check. It can report good records as broken, so do not use it as proof. See [SECURITY.md](../SECURITY.md). |
| `hashChainVerifiedAt` | DateTime or null | Timestamp of the last successful verification. |

**Errors**:

| Code | Condition |
|------|-----------|
| 404 | No document found for the given token |

---

### POST /sign/{signerToken}

**Public signing endpoint.** Accepts a signature for a single `DocumentAction__c` slot identified by the per-signer token returned on `GET /api/documents/<token>`. Does NOT require an `X-Api-Key` header — the signer token itself is the access credential. Captures the client IP from `X-Forwarded-For` (preferred) or `X-Salesforce-SIP`, and the user agent from `User-Agent`.

**Endpoint base**: `/services/apexrest/delivery/sign/{signerToken}` (note: this is a separate `@RestResource` at the `/sign/*` URL mapping, NOT under `/api/`).

**Request — Text signature**:

```bash
curl -s -X POST \
  -H "Content-Type: application/json" \
  -d '{
    "signerName": "Jordan Taylor",
    "signerEmail": "signer@example.com",
    "consentGiven": true,
    "signatureType": "Text"
  }' \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/sign/abc123def456..."
```

**Request — Drawn/Image signature** (PR #597):

```bash
curl -s -X POST \
  -H "Content-Type: application/json" \
  -d '{
    "signerName": "Jordan Taylor",
    "signerEmail": "signer@example.com",
    "consentGiven": true,
    "signatureType": "Image",
    "signatureData": "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAA...",
    "portalSessionEmail": "signer@example.com"
  }' \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/sign/abc123def456..."
```

**Request body**:

| Field | Required | Type | Description |
|-------|----------|------|-------------|
| `signerName` | Yes | String | Signer's full name. Used verbatim in the text stamp (`<Name> (digitally signed MMM DD, YYYY)`) and stored in `SignerNameTxt__c`. |
| `signerEmail` | No | String | Signer's email address. Stored in `DocumentAction__c.SignerEmail__c`. |
| `consentGiven` | Yes | Boolean | Must be `true`. The service records `ElectronicConsentDateTime__c` only when this is `true`. |
| `signatureType` | No | String | `Text` (default) or `Image`. Legacy `Drawn` is normalized to `Image` for backward compatibility. |
| `signatureData` | Conditional | String | When `signatureType = Image`, this is the base64-encoded PNG from the canvas pad. The `data:image/png;base64,` URI prefix is stripped server-side before decoding. When `signatureType = Text`, this field is ignored — the service formats the stamp itself. |
| `drawnSignature` | No | String | Alternative field name for the base64 PNG. Takes precedence over `signatureData` when both are sent. |
| `portalSessionEmail` | No | String | Authenticated portal session identifier for tamper-evident session-to-signer attribution. Currently appended to the user-agent string in the audit log (a dedicated field is planned). |

**Response** (200):

```json
{
    "actionId": "a08xx0000000002AAA",
    "documentId": "a07xx0000000001AAA",
    "status": "Completed",
    "signatureType": "Image",
    "signedAt": "2026-04-06T18:42:00.000Z"
}
```

On success:

- `DocumentAction__c.StatusPk__c` transitions to `Completed`
- `CompletedDateTime__c`, `SignerNameTxt__c`, `SignerEmail__c`, `SignatureDataTxt__c` (or ContentVersion id for Image), `IpAddressTxt__c`, `UserAgentTxt__c`, `ElectronicConsentDateTime__c`, `PriorHashTxt__c` are all populated
- `SignerTokenTxt__c` is rotated to `null` — the token cannot be reused
- An `ActivityLog__c` row is inserted with the SHA-256 parent hash, extending the audit chain
- When every slot on the parent document is `Completed`, the document auto-advances from `Awaiting_Signatures` to `Approved`
- A `DeliveryDocEvent__e` platform event is published

**Errors**:

| Code | Condition |
|------|-----------|
| 400 | Invalid signer token, missing request URI, signer already completed, document voided, or decode failure on the base64 image |

**Concurrency**: The service uses `WITH SYSTEM_MODE ... FOR UPDATE` on the slot lookup so two simultaneous signers hitting the same token cannot double-sign. The second transaction blocks until the first commits, then sees the slot as already Completed and throws.

---

### POST /api/document-approve

Approves a document by its public token. The document must be in an approvable status (Sent, Ready, or Draft).

**Request**:

```bash
curl -s -X POST \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"token": "abc123def456..."}' \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/document-approve"
```

**Request body**:

| Field | Required | Type | Description |
|-------|----------|------|-------------|
| `token` | Yes | String | The document's 64-character public token |

**Response** (200):

```json
{
    "success": true,
    "data": {
        "status": "Approved",
        "documentId": "a07xx0000000001AAA"
    }
}
```

On approval:
- Document status transitions to **Approved**
- A `DeliveryTransaction__c` record of type "Approval" is created
- An `ActivityLog__c` record is created with action type "Document_Action"
- A `DeliveryDocEvent__e` platform event is published

**Errors**:

| Code | Condition |
|------|-----------|
| 400 | Missing token in request body |
| 404 | No document found for the given token |
| 400 | Document is not in an approvable status (already Approved, Paid, Cancelled, or Superseded) |

---

### POST /api/document-dispute

Disputes a document by its public token. Requires a reason explaining the dispute.

**Request**:

```bash
curl -s -X POST \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "token": "abc123def456...",
    "reason": "Hours for WI-0042 seem incorrect — we agreed on 8 hours, not 12."
  }' \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/document-dispute"
```

**Request body**:

| Field | Required | Type | Description |
|-------|----------|------|-------------|
| `token` | Yes | String | The document's 64-character public token |
| `reason` | Yes | String | Explanation for the dispute (up to 5000 characters, stored in DisputeReasonTxt__c) |

**Response** (200):

```json
{
    "success": true,
    "data": {
        "status": "Disputed",
        "documentId": "a07xx0000000001AAA"
    }
}
```

On dispute:
- Document status transitions to **Disputed**
- The reason is stored in `DeliveryDocument__c.DisputeReasonTxt__c`
- An `ActivityLog__c` record is created with action type "Document_Action" and the dispute reason in context data
- A `DeliveryDocEvent__e` platform event is published

**Errors**:

| Code | Condition |
|------|-----------|
| 400 | Missing token or reason in request body |
| 404 | No document found for the given token |
| 400 | Document is not in a disputable status |

---

### POST /api/features/{name}/toggle

Submits a `FeatureToggleRequest__c` requesting that a feature be enabled or disabled. The `{name}` segment matches `Feature__c.Name` or `FeatureDefinitionTxt__c` (case-insensitive). Org-wide route — no per-tenant scoping.

**Idempotent (PR #813):** if a Pending or Granted request for the same `(feature, action)` already exists, the existing request is returned with HTTP 200 rather than inserting a duplicate. New requests return HTTP 201.

**Request**:

```bash
curl -s -X POST \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "action": "Enable",
    "reason": "Need invoice generation for the May billing cycle."
  }' \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/features/Invoice_Generation/toggle"
```

**Request body**:

| Field | Required | Type | Description |
|-------|----------|------|-------------|
| `action` | Yes | String | `Enable` or `Disable` |
| `reason` | No | String | Free-text rationale, surfaced in approval UI |

**Response** (201 — new request, or 200 — idempotent return):

```json
{
    "success": true,
    "data": {
        "requestId": "a0bxx0000000001AAA",
        "featureId": "a0axx0000000001AAA",
        "status": "Pending"
    }
}
```

**Errors**:

| Code | Condition |
|------|-----------|
| 400 | Missing/blank `action`, or value not in {Enable, Disable} |
| 400 | Service-side validation failure (e.g., cascade Hard-dependency violation) |
| 404 | No feature found matching `{name}` |

---

### GET /api/feature-toggle-requests

Paginated list of `FeatureToggleRequest__c` rows. Returns an envelope (PR #813) with `hasMore` so clients can page through.

**Query parameters**:

| Parameter | Required | Values | Description |
|-----------|----------|--------|-------------|
| `status` | No | `Pending`, `Granted`, `Applied`, `Rejected`, `RolledBack` | Filter by request status |
| `feature` | No | Feature name | Filter by `Feature__c.Name` |
| `pageOffset` | No | Integer ≥ 0 | LIMIT/OFFSET pagination cursor (page size = 50) |

**Request**:

```bash
curl -s \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/feature-toggle-requests?status=Pending&pageOffset=0"
```

**Response** (200):

```json
{
    "success": true,
    "data": {
        "data": [
            {
                "id": "a0bxx0000000001AAA",
                "featureId": "a0axx0000000001AAA",
                "featureName": "Invoice_Generation",
                "action": "Enable",
                "status": "Pending",
                "reason": "Need invoice generation for the May billing cycle.",
                "requestedAt": "2026-05-26T12:34:56.000Z"
            }
        ],
        "offset": 0,
        "pageSize": 50,
        "hasMore": false
    }
}
```

The `hasMore` field is a heuristic (true when the LIMIT was filled). To page through, increment `pageOffset` by `pageSize` until `hasMore` is false.

---

### POST /api/feature-toggle-approvals/{id}/grant

Grants an individual approval step in the multi-step cascading chain. The `{id}` is the `FeatureToggleApproval__c.Id`. **Caller is asserted to be the assigned approver** (`ApproverUserLookup__c`) since PR #815 — non-approvers receive a 400.

**Request**:

```bash
curl -s -X POST \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{ "note": "Approved — billing window is locked." }' \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/feature-toggle-approvals/a0cxx0000000001AAA/grant"
```

**Response** (200):

```json
{
    "success": true,
    "data": {
        "approvalId": "a0cxx0000000001AAA",
        "status": "Granted",
        "requestId": "a0bxx0000000001AAA",
        "requestStatus": "Granted"
    }
}
```

When the final approval step in the chain grants, the parent `FeatureToggleRequest__c.StatusPk__c` advances to `Granted` (then `Applied` once the toggle apply queueable runs).

---

### POST /api/feature-toggle-approvals/{id}/reject

Rejects an approval step. Same caller-is-approver enforcement as `grant`. Rejecting any step in the chain rolls the parent request to `Rejected`.

**Request**:

```bash
curl -s -X POST \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{ "note": "Wait for the security review before enabling this." }' \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/feature-toggle-approvals/a0cxx0000000001AAA/reject"
```

**Response** (200): same shape as `/grant` with `status: "Rejected"`.

---

### POST /api/scratch-orgs

**Dev-loop mirror — Layer 6.** Invoked by CumulusCI / GitHub Actions after a scratch org is provisioned, to record provenance in `ScratchOrgInstance__c`. Tenant-less by design (no per-portal-entity scoping) — auth is the X-Api-Key check only.

**Request**:

```bash
curl -s -X POST \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "orgId": "00Dxx0000000001",
    "branch": "feature/cockpit-pr8",
    "loginUrl": "https://scratch-org-12345.my.salesforce.com",
    "cciFlow": "ci_feature",
    "workItemName": "WI-0123",
    "expiresAt": "2026-06-05T00:00:00Z",
    "autoCreateWorkItem": false
  }' \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/scratch-orgs"
```

**Request body**:

| Field | Required | Type | Description |
|-------|----------|------|-------------|
| `orgId` | Yes | String | The 15- or 18-char Salesforce Org ID. Also used as `Name` for the inserted row. |
| `branch` | No | String | Source-control branch the scratch was built from |
| `loginUrl` | No | URL | Scratch org's login URL |
| `cciFlow` | No | String | CCI flow used to build (e.g., `ci_feature`, `dev_org`) |
| `workItemName` | No | String | If matches an existing `WorkItem__c.Name`, links the scratch to that WI |
| `expiresAt` | No | ISO-8601 DateTime | Scratch expiry; malformed values fall back to null |
| `autoCreateWorkItem` | No | Boolean (default `false`) | When `true` AND `workItemName` doesn't match an existing WI, auto-inserts a stub `WorkItem__c` (Status `New`, Stage `Backlog`, current user as Developer, branch in `BranchTxt__c`) so the scratch row appears in the `deliveryDevLoopGuide` LWC. When omitted/false, the scratch row is still created but left unlinked (the PR #804 / `release/0.246.0.4` baseline). Closes the Flow 6 #2 audit gap. |

**Response** (201):

```json
{
    "success": true,
    "data": {
        "id": "a0dxx0000000001AAA",
        "state": "Active",
        "workItemId": "a04xx0000000abcAAA",
        "workItemAutoCreated": true
    }
}
```

**Response fields**:

| Field | Type | Description |
|-------|------|-------------|
| `id` | Id | The new `ScratchOrgInstance__c.Id`. |
| `state` | String | Always `Active` on initial insert. |
| `workItemId` | Id (nullable) | The `WorkItem__c.Id` the row is linked to. `null` when `workItemName` didn't match and `autoCreateWorkItem` was false/absent. |
| `workItemAutoCreated` | Boolean | `true` only when this call inserted a brand-new stub WI. `false` when an existing WI was matched OR when no link was made. |

**Note:** `OrgIdTxt__c` is not unique-constrained — submitting the same orgId twice creates two rows. On-retry idempotency is on the v2 roadmap. If GitHub Actions is the only caller, the network-retry surface is small.

---

### PATCH /api/scratch-orgs/{id}

Updates a `ScratchOrgInstance__c` row's state (typically on teardown). **Rate-limited since PR #813** (previously the PATCH path bypassed the rate-limit gate).

**Request**:

```bash
curl -s -X PATCH \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: YOUR_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{ "state": "Deleted", "lastSyncAt": "2026-05-26T15:00:00Z" }' \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/scratch-orgs/a0dxx0000000001AAA"
```

**Request body**:

| Field | Required | Type | Description |
|-------|----------|------|-------------|
| `state` | Yes | String | Must match a `ScratchOrgState` GVS value (`Active`, `Deleted`, `Expired`, etc.) |
| `lastSyncAt` | No | ISO-8601 DateTime | When the state transition was observed. Defaults to `Datetime.now()` when blank. |

**Response** (200):

```json
{
    "success": true,
    "data": {
        "id": "a0dxx0000000001AAA",
        "state": "Deleted"
    }
}
```

**Errors**:

| Code | Condition |
|------|-----------|
| 400 | Missing/blank `state` or unparseable `lastSyncAt` |
| 404 | No scratch-org row with the given id |
| 500 | DML failure |

---

### GET /api/watcher-health

Returns the calling entity's slice of the most recent Watcher digest run. The digest is produced org-wide by `DeliveryWatcherService`; this endpoint filters the run's flagged work-item and document Ids down to records owned by the authenticated entity, so a tenant sees only its own at-risk items.

```bash
curl -H "X-Api-Key: YOUR_API_KEY" \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/watcher-health"
```

```json
{
  "success": true,
  "data": {
    "lastRunAt": "2026-05-27T14:00:00.000Z",
    "overallStatus": "Attention",
    "flaggedWorkItemCount": 1,
    "flaggedDocumentCount": 0,
    "flaggedWorkItems": [
      {
        "id": "a01...",
        "name": "WI-0042",
        "title": "Build the export job",
        "status": "In Progress",
        "stage": "In Development",
        "slaTargetDate": "2026-05-25"
      }
    ],
    "flaggedDocuments": []
  }
}
```

- `overallStatus` is derived **only** from the caller's own flagged records: `Healthy` (none flagged), `Attention` (one or more flagged), or `Unknown` (no Watcher run has been recorded yet).
- The org-wide signal counts, the rendered digest body, the recipient list, and the Slack delivery payload are **never** returned.

### GET /api/onboarding-progress

Returns onboarding-track progress for the user identified by the `X-Portal-User` header. This realises the REST surface `DeliveryOnboardingService` was built for (an external onboarding portal driving the same flow).

```bash
curl -H "X-Api-Key: YOUR_API_KEY" \
  -H "X-Portal-User: jordan@example.com" \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/onboarding-progress?track=Software_Delivery"
```

```json
{
  "success": true,
  "data": [
    {
      "track": "Software_Delivery",
      "startedAt": "2026-05-20T09:00:00.000Z",
      "completedAt": "2026-05-24T17:30:00.000Z",
      "isComplete": true,
      "walkthroughScheduledAt": null,
      "walkthroughCompletedAt": "2026-05-23T15:00:00.000Z",
      "lessonsCompletedCount": 4
    }
  ]
}
```

- `X-Portal-User` is **required**; without it the endpoint returns 400.
- The email is resolved to an active Salesforce User (by `Username` or `Email`). An unmatched email returns `"data": []` with a 200 — a portal whose users aren't yet provisioned as Users degrades cleanly rather than erroring.
- Quiz score and attempt counts are intentionally omitted; only completion state, timestamps, and a completed-lesson count are exposed.

---

## Authentication

### How It Works

Every request must include an `X-Api-Key` header. The API matches this key against `NetworkEntity__c.ApiKeyTxt__c` where `ConnectionStatusPk__c = 'Connected'`.

```
External Client                    Salesforce (Delivery Hub)
     |                                    |
     |  GET /api/dashboard                |
     |  X-Api-Key: abc123...              |
     |----------------------------------->|
     |                                    |
     |         authenticateRequest()      |
     |         SELECT FROM NetworkEntity  |
     |         WHERE ApiKeyTxt__c = key   |
     |         AND ConnectionStatus =     |
     |             'Connected'            |
     |                                    |
     |         Match found? -> entity.Id  |
     |         No match?   -> 401         |
     |                                    |
     |         DeliveryPortalController   |
     |         .getPortalDashboard(       |
     |              entity.Id)            |
     |                                    |
     |  200 { success: true, data: {...}} |
     |<-----------------------------------|
```

### API Key Generation

Keys are 64-character hex strings generated from cryptographically random bytes:

```apex
String newKey = EncodingUtil.convertToHex(Crypto.generateAesKey(256));
```

### Data Scoping

Work items, comments, hours, files and document lists are scoped to the authenticated NetworkEntity. The feature routes, the scratch-org routes and `/api/board-summary` are not. The API key determines which entity you are. You can only see WorkItems where `ClientNetworkEntityLookup__c` matches your entity. Attempting to access another entity's work items returns 403.

### Connection Lifecycle

| ConnectionStatusPk__c | Meaning |
|------------------------|---------|
| Pending | Entity created, API key generated, but not yet activated |
| Connected | Active -- API requests are accepted |
| Disabled | Revoked -- API requests return 401 |

---

## Error Codes

| HTTP Status | Meaning | Common Causes |
|-------------|---------|---------------|
| 200 | Success | Request processed normally |
| 201 | Created | Resource created (POST work-items, POST comments, POST log-hours) |
| 400 | Bad Request | Missing body, blank required field, invalid parameters |
| 401 | Unauthorized | Missing `X-Api-Key` header, invalid key, or entity not Connected |
| 403 | Forbidden | Work item belongs to a different NetworkEntity |
| 404 | Not Found | Unknown endpoint or work item ID not found |
| 429 | Too Many Requests | Rate limit exceeded for this entity. Retry after the interval specified in the `Retry-After` header. |
| 500 | Server Error | Unexpected exception in Apex |

---

## Rate Limiting

The Public API supports opt-in rate limiting to protect org resources. When enabled, each NetworkEntity is limited to a configurable number of requests per hour.

**Coverage:** GET, POST, **and PATCH** all run through the rate-limit gate. The PATCH gap was closed in PR #813 (previously `PATCH /api/scratch-orgs/{id}` bypassed throttling — a caller with a valid X-Api-Key could submit unlimited PATCH calls). See [docs/archive/audits/rest-api-surface-review-2026-05-21.md](archive/audits/rest-api-surface-review-2026-05-21.md) §3 for the audit finding.

### Configuration

Set `PublicApiRateLimitNumber__c` on the `DeliveryHubSettings__c` custom setting to activate rate limiting:

```apex
delivery__DeliveryHubSettings__c s = delivery__DeliveryHubSettings__c.getOrgDefaults();
s.delivery__PublicApiRateLimitNumber__c = 100; // 100 requests per hour per entity
upsert s;
```

**Default behavior**: When `PublicApiRateLimitNumber__c` is `null` (the default), rate limiting is **disabled** and all requests are allowed through without throttling.

### How It Works

- Each API request is counted per NetworkEntity (identified by the `X-Api-Key` header)
- The counter resets every hour
- When the limit is exceeded, the API returns HTTP **429 Too Many Requests**

### 429 Response

```json
{
    "success": false,
    "error": "Rate limit exceeded. Try again later."
}
```

**Headers on 429 response**:

| Header | Value | Description |
|--------|-------|-------------|
| `Retry-After` | `3600` | Number of seconds until the rate limit window resets |

### Recommendations

- Start with the default (off) and enable only if you observe abuse or need contractual throttling
- A limit of **100 requests per hour** is a reasonable starting point for most portal integrations
- Monitor usage via `ActivityLog__c` records before setting a limit

---

## Setup

### 1. Generate an API Key

In the Developer Console (Execute Anonymous):

```apex
// Create a NetworkEntity for the external client
delivery__NetworkEntity__c entity = new delivery__NetworkEntity__c(
    Name = 'My website',
    delivery__EntityTypePk__c = 'Client',
    delivery__StatusPk__c = 'Active',
    delivery__ApiKeyTxt__c = EncodingUtil.convertToHex(Crypto.generateAesKey(256)),
    delivery__ConnectionStatusPk__c = 'Connected'
);
insert entity;

System.debug('API Key: ' + entity.delivery__ApiKeyTxt__c);
System.debug('Entity ID: ' + entity.Id);
```

### 2. Get Your Org's Access Token

```bash
sf org display --target-org YOUR_ORG_ALIAS --json
```

Note the `instanceUrl` and `accessToken` from the output.

### 3. Configure Access for External Callers

> **Note**: When testing via access token (authenticated user), the REST endpoint
> works directly. In production, the endpoint is exposed via Salesforce Sites to
> allow unauthenticated (guest user) access -- the API key handles authorization.

For production (website integration):

1. **Salesforce Site** must be configured to allow guest user access to `DeliveryPublicApiService` (the `DeliveryHubGuestUser` permission set already grants this)
2. **CORS** -- add your domain to the CORS whitelist in Setup if calling from browser JavaScript
3. **Remote Site Setting** is NOT needed (the website calls Salesforce, not the other way around)

### 4. Test Error Cases

```bash
# Missing API Key (expect 401)
curl -s \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/dashboard"

# Invalid API Key (expect 401)
curl -s \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "X-Api-Key: wrong-key-here" \
  "YOUR_INSTANCE_URL/services/apexrest/delivery/deliveryhub/v1/api/dashboard"
```

---

## Production Deployment Checklist

### For Website Integration

1. Deploy the package (or install latest version) to the production org
2. Create a NetworkEntity for the website with an API key
3. Configure Salesforce Site to expose the endpoint to guest users
4. Add the website domain to the CORS whitelist in Setup
5. Build the fetch calls in your website code using the API key

### For Outbound Sync Authentication

No longer offered. Kept for existing connections.

When Delivery Hub sends sync payloads to another org, it includes the API key:

```
DeliverySyncItemProcessor
  -> Queries NetworkEntity.ApiKeyTxt__c alongside EndpointUrl
  -> Sets req.setHeader('X-Api-Key', apiKey) on outbound HTTP
  -> Remote org validates the key if opt-in validation is enabled
```

See the archived [Sync API Guide](archive/sync/SYNC_API_GUIDE.md).
