# Feature notes from the old getting-started guide

> **Archived.** Kept for history. It may be wrong today. Start with [the install guide](../GETTING_STARTED.md).

These sections cover optional features that the install guide no longer describes.

---

## Activity Feed

The **Activity Feed** provides a unified timeline of all activity across work items -- comments, work logs, and field changes in one place.

### Accessing the Activity Feed

1. Navigate to the **Delivery Activity** tab in the Delivery Hub app
2. The feed displays entries in reverse chronological order

### Filtering

Use the filter controls at the top of the feed to narrow results:

- **Type filter**: All, Comments, Hours, Changes
- **Date range**: Filter to a specific time period
- **Network Entity**: Show activity for a specific client or vendor

### Pending Approvals

When Work Log Approval is enabled, the Activity Feed includes a **Pending Approvals** section at the top for admins. This section surfaces all Draft WorkLogs awaiting review, allowing quick approve/reject actions without navigating to individual records.

---

## Delivery Guide Tab

Delivery Hub includes built-in documentation accessible directly from the app.

- Open the **Delivery Guide** tab in either the **Delivery Hub** or **Delivery Hub Admin** app
- The guide covers all features, configuration options, and best practices
- It also includes **Ghost Recorder utility bar detection** -- the guide checks whether the Ghost Recorder is available across all Lightning apps in the org and provides setup instructions if it is missing

---

## Record Page Components

Delivery Hub places LWC components on record pages for contextual information and actions:

| Record Page | Component | Location | Description |
|-------------|-----------|----------|-------------|
| **WorkItem** | `deliveryScore` | Sidebar | Attention score indicator showing urgency level |
| **DeliveryDocument** | `deliveryDocumentViewer` | Preview tab | Document preview and PDF download |
| **NetworkEntity** | `deliverySyncRetryPanel` | Sidebar | Monitor and retry failed sync items for the entity |

The WorkItem Admin record page uses **Dynamic Forms**, placing fields directly on the Lightning page with conditional visibility rules instead of relying on page layout assignments.

All Lightning apps (Delivery Hub, Delivery Hub Admin) include record page assignments for their respective objects.

---

## Timeline View

The **Delivery Timeline** tab provides a Gantt-style horizontal timeline of active work items, grouped by NetworkEntity.

### Accessing the Timeline

1. Navigate to the **Delivery Timeline** tab in either the Delivery Hub or Delivery Hub Admin app
2. The timeline displays all active work items as horizontal bars positioned by date range

### Timeline Controls

- **Zoom levels**: Switch between Week, Month, and Quarter views using the toolbar buttons
- **Scroll**: Use the left/right arrow controls to navigate through the time range
- **Today marker**: A vertical red line marks the current date for quick orientation
- **Stage colors**: Each bar is colored based on its current workflow stage (pulled from WorkflowStage__mdt configuration)

### Date Range Logic

The timeline determines bar placement using a fallback chain:

1. **Start date**: CreatedDate of the work item (always available)
2. **End date**: CalculatedETADate__c if set, otherwise CreatedDate + EstimatedHoursNumber__c converted to days, otherwise CreatedDate + 5 days as a default span

### Interacting with Items

Click any bar on the timeline to navigate directly to that work item's record page.

### Auto-Schedule (release/0.239)

The Gantt title bar includes an **Auto-Schedule** button (next to Show/Hide Header) that opens a two-stage modal for re-baselining the timeline using CPM and capacity leveling.

**Stage 1 — Settings**:

- **Scope**: All visible tasks, or the project subtree of the currently-selected task
- **Anchor date**: defaults to today
- **Direction**: Forward (schedule from anchor) or Backward (schedule to anchor)
- **Lock policy**: when on, manually-edited starts are treated as **Must Start On** constraints
- **Working calendar**: 7-day (every day works) or M-F only
- **Hours per day**: per-resource capacity, default 8
- **Leveling**: Serial (priority-ordered), Parallel (forward-pack), or None

Click **Run Preview** — the modal computes the schedule client-side via the bundled NimbusGantt CPM + leveling functions. No server call is made until you Submit.

**Stage 2 — Review**:

- Headline shows project start → end, # tasks moved, # violations
- Per-task delta checklist tagged **Schedule** / **Leveling** / **Both**, with critical-path flag, **Violations** panel, and **Resource Conflicts** panel
- All deltas are checked by default; uncheck anything you don't want
- **Apply Selected** pushes each row into the Gantt's audit-pass `pendingBuffer`
- Click the existing **Submit** button on the Gantt to commit the batch atomically via `commitGanttPatches`

The flow reuses the same audit-pass pipeline used by drag-to-reschedule (added in release/0.223), so every auto-scheduled change goes through the same gate as a manual edit. No new Apex endpoint, no separate audit trail.

v1 ships uniform per-resource capacity and the M-F working calendar bridge. Per-User capacity overrides, full holiday calendar support, and "what-if engineer" temporary capacity adds are on the v1.5 roadmap.

---

## Saved Filters

Save and recall board filter configurations so you do not have to re-apply filters every time you visit the board.

### Saving a Filter

1. Apply your desired filters on the **Board** tab (status, priority, entity, search text, etc.)
2. Click the **Save Filter** icon in the filter toolbar
3. Enter a label for the filter
4. Optionally mark it as **Default** -- default filters auto-apply when the board loads

### Loading a Saved Filter

1. Click the filter dropdown in the board toolbar
2. Select a saved filter from the list
3. The board immediately updates to reflect the saved filter criteria

### Managing Filters

- Each user maintains their own set of saved filters (Private sharing model -- other users cannot see your filters)
- Filters are scoped to the current workflow type (Software_Delivery, Loan_Approval, etc.)
- Delete a saved filter by selecting it and clicking the delete icon
- Up to 50 saved filters per user per workflow type

### Filter Storage

Filters are stored as JSON in `DeliverySavedFilter__c.FilterJsonTxt__c`, capturing the complete board filter state including status filters, priority selections, entity scope, and search text.

---

## Email-Based Commenting

Reply to work item notification emails to create comments directly in Salesforce -- no login required.

### Enabling Email Notifications

1. Go to **Setup > Custom Settings > DeliveryHubSettings__c**
2. Set `EnableEmailNotificationsDateTime__c` to a DateTime value (this also records when the feature was activated)
3. Once enabled, comment notifications are sent to the developer and owner of a work item when a new comment is posted

### How Inbound Email Works

1. A comment is posted on a work item (from UI, sync, or portal)
2. DeliveryEmailService sends notification emails to subscribed users (developer + owner)
3. The email includes a reply-to address formatted as `workitem-T0039@{email-service-domain}`
4. The recipient replies to the email
5. DeliveryInboundEmailHandler parses the work item number from the To address or Subject line
6. A new WorkItemComment__c is created with `SourcePk__c = 'Email'`
7. Reply quote text ("On DATE, NAME wrote:") is stripped automatically for clean comment bodies

### Supported Work Item Number Formats

The inbound handler recognizes these patterns in the To address or Subject:
- `workitem-T0039` (canonical format in reply-to address)
- `T-0039` (hyphenated)
- `T0039` (compact)

### Setup Requirements

For inbound email to work, you must configure an **Email Service** in Salesforce Setup:
1. Go to **Setup > Email Services**
2. Create a new Email Service pointing to `DeliveryInboundEmailHandler`
3. Create an Email Address for the service
4. Use this domain in your outbound notification reply-to addresses

---

## AI Features

Delivery Hub integrates with OpenAI to provide AI-powered content generation and analysis.

### Configuration

1. Open the **Settings** panel (Delivery Hub Admin app)
2. Navigate to the **AI Settings** section
3. Enter your **OpenAI API key**
4. Save the settings

### Configurable Operational Settings

The Settings panel also exposes operational parameters that control background job behavior. Each setting has a sensible default that applies when no value is configured:

| Setting | Default | Description |
|---------|---------|-------------|
| **Reconciliation Hour (GMT)** | 6 | Hour of the day (0-23) when the daily sync reconciliation job runs |
| **Sync Retry Limit** | 3 | Maximum number of retry attempts for failed outbound sync items |
| **Activity Log Retention Days** | 90 | Number of days to retain navigation/activity logs before cleanup |
| **Escalation Cooldown Hours** | 24 | Minimum hours between repeated escalations of the same work item |

These settings are stored on `DeliveryHubSettings__c` and read at runtime by the scheduler, cleanup, and escalation services. The settings use DateTime activation toggles -- features like Work Log Approval show the exact activation timestamp, providing a clear audit trail of when each feature was enabled.

### Available AI Features

- **Auto-Generate Descriptions**: When creating or editing a work item, AI generates a detailed description from just a title. Toggle this on via the AutoGenerateDescriptions setting.
- **Board Summary / Weekly Digest**: AI analyzes recent board activity and produces a narrative summary. Access via the Weekly Update feature or the Weekly Digest document type.
- **Document Narratives**: When generating invoices and status reports, AI creates executive summary paragraphs that contextualize the raw data for stakeholders.
