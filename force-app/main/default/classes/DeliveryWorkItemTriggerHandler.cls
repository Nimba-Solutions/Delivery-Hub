/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description Aggregates WorkItem rows that need a DeliverySyncEngine update,
 * then enqueues worker jobs. Also handles Network Entity Sync and High-Water Mark Sync.
 * @author Cloud Nimbus LLC
 */
@SuppressWarnings('PMD.ApexCRUDViolation, PMD.CyclomaticComplexity, PMD.StdCyclomaticComplexity')
public without sharing class DeliveryWorkItemTriggerHandler {
    
    /** @description Flag to disable trigger execution */
    public static boolean triggerDisabled = false;

    /**
     * @description Test-only override: when true, the hard-delete refusal
     *              gate fires inside test context too. Default false so the
     *              hundreds of existing tests that delete WIs as teardown
     *              don't need to be retrofitted with triggerDisabled
     *              boilerplate everywhere. The 1 explicit refusal test
     *              flips this to verify the production gate behaves.
     */
    @TestVisible
    private static Boolean enforceHardDeleteBlockInTest = false;

    /** @description Guard flag to prevent recursive SLA target setting */
    private static Boolean slaProcessed = false;

    /**
     * @description Entry point for After Insert/Update logic
     * @param newRows List of new WorkItem records
     * @param oldMap Map of old WorkItem records
     * @param isInsert Boolean indicating insert context
     * @param isUpdate Boolean indicating update context
     */
    public static void handleAfter(
        List<WorkItem__c> newRows,
        Map<Id, WorkItem__c> oldMap,
        Boolean isInsert,
        Boolean isUpdate
    ){
        if (!DeliveryTriggerControl.runAfterLogic) { return; }

        // 1. BRIDGE CREATION (Network Entity Sync) + Field Tracking for Creates
        if (isInsert){
            handleNetworkEntitySync(newRows);
            autoSetSLATargets(newRows);
            DeliveryFieldTrackingService.trackCreates(newRows);
            publishLiveGanttEvents(newRows, null);
        }

        // 2. STAGE CHANGE EVENTS (real-time board refresh via Platform Events)
        //    + Activity Log history for time-study analytics
        //    + Configurable field change tracking via TrackedField__mdt
        //    + SLA pause/resume when stage enters/exits configured stages
        if (isUpdate) {
            publishStageChangeEvents(newRows, oldMap);
            publishLiveGanttEvents(newRows, oldMap);
            logStageChanges(newRows, oldMap);
            DeliveryFieldTrackingService.trackChanges(newRows, oldMap);
            handleSLAPauseResume(newRows, oldMap);
            notifyDeployedToProd(newRows, oldMap);
        }

        // 3. UNIFIED SYNC ENGINE (High-Water Mark)
        Set<String> syncFields = new Set<String>{
            'BriefDescriptionTxt__c',
            'DetailsTxt__c',
            'StageNamePk__c',
            'StatusPk__c',
            'PriorityPk__c',
            // PriorityGroupPk__c drives gantt grouping (NOW / NEXT / PROPOSED).
            // Without this in syncFields the field stays null on subscriber orgs
            // and the timeline groups collapse to a single default bucket — even
            // though the source has top-priority/active/etc populated correctly.
            'PriorityGroupPk__c',
            // ParentWorkItemLookup__c is a cross-org self-FK. The OUTBOUND payload
            // carries the sender-org WorkItem Id; the inbound ingestor translates
            // it to the local Id via the SyncItem ledger. Without this in syncFields,
            // children arrive flat on subscriber orgs and gantt nesting breaks
            // (parent rollup bar shows but children don't fold under it).
            'ParentWorkItemLookup__c',
            'DeveloperDaysSizeNumber__c',
            'EstimatedHoursNumber__c',
            'ClientPreApprovedHoursNumber__c',
            // DeveloperLookup__c intentionally NOT synced — User Ids are
            // org-specific and cannot translate cross-org. Including it
            // produced INSUFFICIENT_ACCESS_ON_CROSS_REFERENCE_ENTITY errors
            // on every dispatch when subscriber orgs received a User Id
            // that doesn't exist in their User table (verified in client-prod
            // 2026-04-26 13:16 UTC: 20 SyncItems retry-exhausted with that
            // exact error class). Future replacement: cross-org-safe text
            // attribution via the Integration Framework (DH PR #700).
            // Regression-prevention test in DeliveryWorkItemTriggerHandlerTest
            // asserts no User-typed lookup ever lives in this Set.
            'CalculatedETADate__c',
            'ProjectedUATReadyDate__c',
            'AcceptanceCriteriaTxt__c',
            'StepsToReproduceTxt__c',
            // SLA & scheduling fields — must sync to preserve explicit dates.
            // NOTE: SLAStatusTxt__c is intentionally NOT synced. It's a Formula(Text)
            // computed from SLATargetDate__c + stage; the receiving org recalculates
            // it locally. Including it caused inbound sync writes to fail with
            // "Field delivery__SLAStatusTxt__c is not editable".
            'SLATargetDate__c',
            'EstimatedStartDevDate__c',
            'EstimatedEndDevDate__c',
            // ActivatedDateTime__c filters Delivery Timeline visibility. The
            // receiver-side auto-set in handleBeforeInsert is now gated on
            // inboundSyncContext so the source value is the source of truth;
            // include it here so explicit activations propagate cross-org.
            'ActivatedDateTime__c',
            'RequestTypePk__c',
            'WorkflowTypeTxt__c',
            'SortOrderNumber__c',
            // Bounty fields
            'BountyEnabledDateTime__c',
            'BountyAmountCurrency__c',
            'BountyDeadlineDate__c',
            'BountyStatusPk__c',
            'BountyTokenTxt__c',
            'BountyDifficultyPk__c',
            'BountySkillsTxt__c',
            'BountyMaxClaimsNumber__c',
            // MarkedPredecisionalDateTime__c travels with the record so receivers
            // can refuse predecisional inbound when their DeliveryHubSettings__c
            // does not have EnablePredecisionalIngestDateTime__c set. Closes the
            // QBAG-leakage gap (5/5: 5 proposal-staging items synced from a
            // sandbox into a production org because nothing on the receiver
            // side knew they were predecisional).
            'MarkedPredecisionalDateTime__c'
        };

        DeliverySyncEngine.captureChanges(newRows, oldMap, syncFields);
    }

    /**
     * @description Auto-creates one Draft WorkRequest__c per new WorkItem, ONLY
     *              when DeliveryHubSettings__c.EnableAutoCreateWorkRequestDateTime__c
     *              is stamped. The toggle is read directly off the typed field
     *              (namespace-safe). The previous getPopulatedFieldsAsMap()
     *              .containsKey('EnableAutoCreateWorkRequestDateTime__c') check
     *              never matched (a null field is absent from the map, and in a
     *              namespaced org the key carries the 'delivery__' prefix), so
     *              every insert auto-created a request regardless of the setting.
     *              Entity: oldest Active Vendor, else the item's client entity;
     *              items with neither get no request. Hours logging no longer
     *              depends on this bridge: ensureLogRequestId() creates the
     *              Draft request on demand.
     * @param newWorkItems List of new work items
     */
    private static void handleNetworkEntitySync(List<WorkItem__c> newWorkItems) {
        DeliveryHubSettings__c settings = DeliveryHubSettings__c.getInstance();
        if (settings == null || settings.EnableAutoCreateWorkRequestDateTime__c == null) {
            return;
        }

        Id vendorId = findDefaultVendorEntityId();
        List<WorkRequest__c> newRequests = new List<WorkRequest__c>();
        for (WorkItem__c t : newWorkItems) {
            WorkRequest__c req = buildDraftRequest(t, vendorId);
            if (req != null) {
                newRequests.add(req);
            }
        }

        if (newRequests.isEmpty()) {
            return;
        }

        // Enforce CRUD/FLS on Insert but allow System Mode execution
        Database.insert(newRequests, AccessLevel.SYSTEM_MODE);
    }

    /**
     * @description The default delivery entity for auto-created requests: the
     *              oldest Active Vendor NetworkEntity__c. ORDER BY CreatedDate ASC
     *              LIMIT 1 mirrors the peer fix in DeliverySyncItemIngestor;
     *              without it, SF's default order is undefined and orgs with
     *              multiple Active Vendor entities get non-deterministic attach.
     * @return The vendor entity id, or null when the org has none.
     */
    public static Id findDefaultVendorEntityId() {
        List<NetworkEntity__c> vendors = [
            SELECT Id FROM NetworkEntity__c
            WHERE StatusPk__c = 'Active' AND EntityTypePk__c = 'Vendor'
            WITH SYSTEM_MODE
            ORDER BY CreatedDate ASC
            LIMIT 1
        ];
        return vendors.isEmpty() ? null : vendors[0].Id;
    }

    /**
     * @description Builds (no DML) a Draft request for a work item against the
     *              vendor when one exists, else the item's client entity.
     * @param wi The work item (ClientNetworkEntityLookup__c and
     *        ClientPreApprovedHoursNumber__c must be populated/queried).
     * @param vendorId Result of findDefaultVendorEntityId() (may be null).
     * @return The unsaved request, or null when neither entity exists.
     */
    private static WorkRequest__c buildDraftRequest(WorkItem__c wi, Id vendorId) {
        Id entityId = vendorId != null ? vendorId : wi.ClientNetworkEntityLookup__c;
        if (entityId == null) {
            return null;
        }
        return new WorkRequest__c(
            WorkItemId__c = wi.Id,
            DeliveryEntityLookup__c = entityId,
            StatusPk__c = 'Draft',
            PreApprovedHoursNumber__c = wi.ClientPreApprovedHoursNumber__c != null
                ? wi.ClientPreApprovedHoursNumber__c : 0
        );
    }

    /**
     * @description Resolves the WorkRequest__c a new WorkLog__c should hang off
     *              (RequestId__c is a required master-detail). Order: newest
     *              Accepted / In Progress request; else the newest Draft; else a
     *              NEW Draft request is created (same entity rule as the
     *              auto-create trigger). Never refuses just because nothing has
     *              been approved: approve-before-hours is a soft gate, and hours
     *              on a non-accepted request surface on the Home "Hours without
     *              approval" card instead.
     * @param workItemId The work item hours are being logged against.
     * @return The request id to use.
     */
    public static Id ensureLogRequestId(Id workItemId) {
        if (workItemId == null) {
            throw new AuraHandledException('A work item is required to log hours.');
        }
        Set<Id> itemIds = new Set<Id>{ workItemId };
        Id requestId = ensureLogRequestIds(itemIds, new List<WorkRequest__c>()).get(workItemId);
        if (requestId != null) {
            return requestId;
        }
        if ([SELECT COUNT() FROM WorkItem__c WHERE Id = :workItemId WITH SYSTEM_MODE] == 0) {
            throw new AuraHandledException('Work item not found.');
        }
        throw new AuraHandledException(NO_ENTITY_FOR_LOG);
    }

    /** What to tell a person when hours have no request to hang off and none can be made. */
    public static final String NO_ENTITY_FOR_LOG =
        'Cannot log hours: there is no Active Vendor network entity and this work item '
        + 'has no client entity. Create a Vendor entity or link the item to a client first.';

    /**
     * @description ensureLogRequestId for many work items at once, same rules.
     * @param workItemIds The work items.
     * @param created Filled with the Draft requests this call had to create, so
     *        a caller whose hours then fail to save can take them away again.
     * @return Request id by work item id; items with none possible are absent.
     */
    public static Map<Id, Id> ensureLogRequestIds(Set<Id> workItemIds, List<WorkRequest__c> created) {
        Map<Id, Id> accepted = new Map<Id, Id>();
        Map<Id, Id> drafts = new Map<Id, Id>();
        for (WorkRequest__c req : [
            SELECT Id, WorkItemId__c, StatusPk__c FROM WorkRequest__c
            WHERE WorkItemId__c IN :workItemIds
              AND StatusPk__c IN ('Accepted', 'In Progress', 'Draft')
            WITH SYSTEM_MODE
            ORDER BY CreatedDate ASC
        ]) {
            // Oldest first, so the newest of each kind is the one left standing.
            (req.StatusPk__c == 'Draft' ? drafts : accepted).put(req.WorkItemId__c, req.Id);
        }
        Map<Id, Id> requestByItem = drafts.clone();
        requestByItem.putAll(accepted);
        Set<Id> missing = workItemIds.clone();
        missing.removeAll(requestByItem.keySet());
        if (missing.isEmpty()) {
            return requestByItem;
        }
        Id vendorId = findDefaultVendorEntityId();
        for (WorkItem__c wi : [
            SELECT Id, ClientNetworkEntityLookup__c, ClientPreApprovedHoursNumber__c
            FROM WorkItem__c
            WHERE Id IN :missing
            WITH SYSTEM_MODE
        ]) {
            WorkRequest__c req = buildDraftRequest(wi, vendorId);
            if (req != null) {
                created.add(req);
            }
        }
        Database.insert(created, AccessLevel.SYSTEM_MODE);
        for (WorkRequest__c req : created) {
            requestByItem.put(req.WorkItemId__c, req.Id);
        }
        return requestByItem;
    }
    
    /**
     * @description Publishes a DeliveryWorkItemChange__e Platform Event for every workItem
     *              whose StageNamePk__c changed in this transaction, enabling real-time
     *              board refresh via the EMP API without polling.
     *              Also schedules an async Slack notification for the same changes.
     * @param newRows List of updated WorkItem__c records
     * @param oldMap  Map of pre-update WorkItem__c records
     */
    private static void publishStageChangeEvents(
        List<WorkItem__c> newRows,
        Map<Id, WorkItem__c> oldMap
    ) {
        List<DeliveryWorkItemChange__e> events = new List<DeliveryWorkItemChange__e>();
        Map<String, String> slackChanges = new Map<String, String>();
        Set<Id> changedIds = new Set<Id>();
        Map<Id, String> emailStageMap = new Map<Id, String>();

        for (WorkItem__c t : newRows) {
            WorkItem__c old = oldMap.get(t.Id);
            if (old != null && t.StageNamePk__c != old.StageNamePk__c) {
                events.add(new DeliveryWorkItemChange__e(
                    WorkItemIdTxt__c   = t.Id,
                    ChangeTypeTxt__c = 'stage_change',
                    NewStageTxt__c   = t.StageNamePk__c
                ));
                slackChanges.put(t.Name, t.StageNamePk__c);
                changedIds.add(t.Id);
                emailStageMap.put(t.Id, t.StageNamePk__c);
            }
        }

        // Platform Event publish stays outside the notification toggle
        // (it powers real-time board refresh, not user notifications)
        if (!events.isEmpty()) {
            EventBus.publish(events);
        }

        // Respect the master notification toggle
        DeliveryHubSettings__c settings = DeliveryHubSettings__c.getInstance();
        Boolean notificationsEnabled = settings.Id != null && settings.EnableNotificationsDateTime__c != null;

        if (notificationsEnabled) {
            if (!slackChanges.isEmpty()) {
                DeliverySlackService.postStageChanges(slackChanges);
            }

            // Email notifications for stage changes
            if (!changedIds.isEmpty()) {
                DeliveryEmailNotificationService.sendStageChangeEmails(changedIds, emailStageMap);
                DeliveryExternalNotificationService.sendExternalStageChangeEmails(changedIds, emailStageMap);
            }
        }
    }

    /**
     * @description Publishes a `task_upsert` Platform Event per WorkItem when any
     *              gantt-relevant field changes — extends the existing
     *              `stage_change` channel rather than introducing new fields.
     *              Subscribers (deliveryProFormaTimeline, deliveryRecordLiveRefresh)
     *              filter by ChangeTypeTxt__c and refetch the affected row(s) via
     *              their existing Apex controllers — same pattern deliveryWorkItemChat
     *              uses for comment events.
     *
     *              Gated by DeliveryHubSettings__c.EnableLiveGanttEventsDateTime__c
     *              so admins can switch the new ChangeType on independently of the
     *              existing stage_change traffic. Insert context: pass null oldMap.
     * @param newRows List of WorkItem__c records (post-trigger state)
     * @param oldMap  Map of pre-trigger records keyed by Id; null on insert
     */
    private static void publishLiveGanttEvents(
        List<WorkItem__c> newRows,
        Map<Id, WorkItem__c> oldMap
    ) {
        DeliveryHubSettings__c settings = DeliveryHubSettings__c.getInstance();
        if (settings == null || settings.Id == null || settings.EnableLiveGanttEventsDateTime__c == null) {
            return;
        }
        List<DeliveryWorkItemChange__e> events = new List<DeliveryWorkItemChange__e>();
        for (WorkItem__c t : newRows) {
            WorkItem__c old = (oldMap != null) ? oldMap.get(t.Id) : null;
            if (!hasGanttRelevantChange(t, old)) {
                continue;
            }
            events.add(new DeliveryWorkItemChange__e(
                WorkItemIdTxt__c = t.Id,
                ChangeTypeTxt__c = 'task_upsert'
            ));
        }
        if (!events.isEmpty()) {
            EventBus.publish(events);
        }
        // Cross-org sync continues to flow through the existing DeliverySyncEngine
        // rails (captureChanges → SyncItem__c → DeliverySyncItemProcessor) which
        // are wired further down in handleAfter. Those rails are already real-time
        // (Queueable enqueued inline at DeliverySyncEngine.cls line 167).
    }

    /**
     * @description True when any gantt-relevant field on `t` differs from `old`,
     *              or when `old` is null (insert). Inserts always count as changes;
     *              updates only count when one of the gantt-displayed fields moved.
     * @param t Current WorkItem__c row.
     * @param old Pre-update WorkItem__c row, or null on insert.
     * @return True when the gantt should refetch this row.
     */
    private static Boolean hasGanttRelevantChange(WorkItem__c t, WorkItem__c old) {
        if (old == null) {
            return true;
        }
        return t.StageNamePk__c != old.StageNamePk__c
            || t.StatusPk__c != old.StatusPk__c
            || t.PriorityPk__c != old.PriorityPk__c
            || t.PriorityGroupPk__c != old.PriorityGroupPk__c
            || t.SortOrderNumber__c != old.SortOrderNumber__c
            || t.ParentWorkItemLookup__c != old.ParentWorkItemLookup__c
            || t.EstimatedStartDevDate__c != old.EstimatedStartDevDate__c
            || t.EstimatedEndDevDate__c != old.EstimatedEndDevDate__c
            || t.ProjectedUATReadyDate__c != old.ProjectedUATReadyDate__c
            || t.CalculatedETADate__c != old.CalculatedETADate__c
            || t.ActivatedDateTime__c != old.ActivatedDateTime__c
            || t.BriefDescriptionTxt__c != old.BriefDescriptionTxt__c
            || t.Name != old.Name;
    }

    /**
     * @description Auto-sets SLA target dates on newly inserted work items via
     *              DeliverySLAService. Creates lightweight update records to persist
     *              the computed dates (after-insert requires separate DML).
     * @param newRows List of newly inserted WorkItem__c records
     */
    private static void autoSetSLATargets(List<WorkItem__c> newRows) {
        if (slaProcessed) {
            return;
        }
        slaProcessed = true;

        List<WorkItem__c> clones = new List<WorkItem__c>();
        for (WorkItem__c wi : newRows) {
            clones.add(wi.clone(true, true, false, false));
        }

        DeliverySLAService.autoSetSLATarget(clones);

        List<WorkItem__c> slaUpdates = new List<WorkItem__c>();
        for (WorkItem__c wi : clones) {
            if (wi.SLATargetDate__c != null) {
                slaUpdates.add(new WorkItem__c(Id = wi.Id, SLATargetDate__c = wi.SLATargetDate__c));
            }
        }

        if (!slaUpdates.isEmpty()) {
            Database.update(slaUpdates, AccessLevel.SYSTEM_MODE);
        }
    }

    // Someone changed the client intention themselves, so the hold is no longer the decline's to clear.
    private static void releaseDeclineHoldOnHandEdit(List<WorkItem__c> newRows, Map<Id, WorkItem__c> oldMap) {
        for (WorkItem__c wi : newRows) {
            WorkItem__c old = oldMap.get(wi.Id);
            if (wi.HeldByDeclineDateTime__c != null
                && wi.HeldByDeclineDateTime__c == old.HeldByDeclineDateTime__c
                && wi.ClientIntentionPk__c != old.ClientIntentionPk__c) {
                wi.HeldByDeclineDateTime__c = null;
            }
        }
    }

    /**
     * @description Logic to handle Before Update events (stage timestamp + blocking logic)
     * @param newWorkItems List of WorkItem__c records being updated
     * @param oldMap Map of old WorkItem__c records keyed by Id
     */
    public static void handleBeforeUpdate(List<WorkItem__c> newWorkItems, Map<Id, WorkItem__c> oldMap) {
        guardApprovedHours(newWorkItems, oldMap);
        protectGanttCriticalFieldsFromNull(newWorkItems, oldMap);
        stampStageEnteredOnUpdate(newWorkItems, oldMap);
        assignDeployVerifier(newWorkItems, oldMap);
        releaseDeclineHoldOnHandEdit(newWorkItems, oldMap);

        // Auto-generate bounty token when BountyEnabledDateTime__c flips to true on update
        for (WorkItem__c workItem : newWorkItems) {
            WorkItem__c oldItem = oldMap.get(workItem.Id);
            if (workItem.BountyEnabledDateTime__c != null
                && (oldItem == null || oldItem.BountyEnabledDateTime__c == null)
                && String.isBlank(workItem.BountyTokenTxt__c)) {
                workItem.BountyTokenTxt__c = DeliveryBountyService.generateBountyToken();
            }
        }

        Set<String> activeDevStages = new Set<String>{'In Development', 'Ready for QA'};
        Set<Id> workItemsToCheck = new Set<Id>();
        for (WorkItem__c workItem : newWorkItems) {
            String oldStage = oldMap.get(workItem.Id).StageNamePk__c;
            String newStage = workItem.StageNamePk__c;
            if (activeDevStages.contains(newStage) && !activeDevStages.contains(oldStage)) {
                workItemsToCheck.add(workItem.Id);
            }
        }
        if (!workItemsToCheck.isEmpty()) {
            // FIX: Swapped USER_MODE for SYSTEM_MODE
            // Blockers in any effort-terminal stage (CMT cross-type union + 'Deployed
            // to Prod') count as resolved and no longer hold their dependents.
            Set<String> resolvedStages = DeliveryWorkflowConfigService.getAllEffortTerminalStageValues();
            List<WorkItemDependency__c> unresolvedBlockers = [
                SELECT BlockedWorkItemLookup__c, BlockingWorkItemLookup__r.BriefDescriptionTxt__c, BlockingWorkItemLookup__r.StageNamePk__c
                FROM WorkItemDependency__c
                WHERE BlockedWorkItemLookup__c IN :workItemsToCheck
                AND BlockingWorkItemLookup__r.StageNamePk__c NOT IN :resolvedStages
                // 'Relates To' and 'Clones' are information, not a reason to stop. Blank means Blocks.
                AND TypePk__c IN ('Blocks', NULL)
                WITH SYSTEM_MODE
            ];
            for (WorkItemDependency__c dependency : unresolvedBlockers) {
                for (WorkItem__c workItem : newWorkItems) {
                    if (workItem.Id == dependency.BlockedWorkItemLookup__c) {
                        workItem.addError('This work item cannot be started. It is blocked by: ' + dependency.BlockingWorkItemLookup__r.BriefDescriptionTxt__c);
                    }
                }
            }
        }
    }

    /**
     * @description Refuses non-null → null transitions on the WI fields that
     *              gate gantt visibility (EstimatedStartDevDate, EstimatedEndDevDate,
     *              SortOrderNumber). These fields are how the gantt knows what to
     *              render where; clearing them silently makes WIs vanish from the
     *              user's view, which has surfaced as "lost the Joe-era items
     *              again" twice now (4/30 fix, recurred 5/11).
     *
     *              Root cause is bulk Apex scripts that load a WI without these
     *              fields in the SELECT, then update — the SObject in memory has
     *              null for the un-loaded fields, the update writes null back
     *              over real values. The fix at the script layer is to use the
     *              partial-update pattern: `update new WorkItem__c(Id=x, field=y)`
     *              instead of full-record update. The fix at the trigger layer
     *              (this method) is to refuse the destructive transition outright.
     *
     *              Bypass for legitimate clears: set
     *              DeliveryWorkItemTriggerHandler.triggerDisabled = true before
     *              the DML. The bypass makes the intent explicit + auditable.
     *
     *              Skipped during inbound-sync context (peer org's value is
     *              source of truth — including legitimate nulls).
     *
     *              Skipped in test context by default with override flag
     *              enforceGanttFieldGuardInTest — same pattern as the hard-delete
     *              guard from PR #759. Hundreds of existing tests patch WI
     *              records without populating these fields and shouldn't need
     *              triggerDisabled boilerplate.
     * @param newWorkItems List of new WorkItem__c records (post-mutation).
     * @param oldMap Map of old WorkItem__c records keyed by Id.
     */
    private static void protectGanttCriticalFieldsFromNull(List<WorkItem__c> newWorkItems, Map<Id, WorkItem__c> oldMap) {
        if (DeliverySyncEngine.isSyncContext) {
            return;
        }
        if (Test.isRunningTest() && !enforceGanttFieldGuardInTest) {
            return;
        }
        for (WorkItem__c wi : newWorkItems) {
            WorkItem__c oldWi = oldMap.get(wi.Id);
            if (oldWi == null) {
                continue;
            }
            if (oldWi.EstimatedStartDevDate__c != null && wi.EstimatedStartDevDate__c == null) {
                wi.addError(buildGanttFieldGuardMessage('EstimatedStartDevDate__c'));
                continue;
            }
            if (oldWi.EstimatedEndDevDate__c != null && wi.EstimatedEndDevDate__c == null) {
                wi.addError(buildGanttFieldGuardMessage('EstimatedEndDevDate__c'));
                continue;
            }
            if (oldWi.SortOrderNumber__c != null && wi.SortOrderNumber__c == null) {
                wi.addError(buildGanttFieldGuardMessage('SortOrderNumber__c'));
                continue;
            }
        }
    }

    /**
     * @description Test-only override: when true, the gantt-field guard fires
     *              inside test context too. Default false so existing tests
     *              that update WIs without populating these fields don't need
     *              triggerDisabled boilerplate. Refusal-test flips this.
     */
    @TestVisible
    private static Boolean enforceGanttFieldGuardInTest = false;

    private static String buildGanttFieldGuardMessage(String fieldName) {
        return 'Cannot clear ' + fieldName + ' on a WorkItem — it makes the record gantt-invisible. '
            + 'If your script intends to update other fields, use the partial-update pattern: '
            + 'update new WorkItem__c(Id = wi.Id, otherField = newValue). If you genuinely intend '
            + 'to remove this record from the gantt, use Deactivate (set ActivatedDateTime__c = null) '
            + 'instead. Admin scripts that genuinely need to null this field must set '
            + 'DeliveryWorkItemTriggerHandler.triggerDisabled = true before the DML.';
    }

    /**
     * @description Sets StageEnteredDateTime__c on new work items during before-insert.
     * @param newWorkItems List of WorkItem__c records being inserted
     */
    /**
     * @description Refuses hard-deletes on WorkItem__c. The DH model uses
     *              soft-delete (set ActivatedDateTime__c = null) — it
     *              preserves audit history, keeps cross-org sync semantics
     *              clean, and is reversible. Hard-delete bypasses all of
     *              that AND can't be propagated cross-org without a separate
     *              delete-event sync mechanism (which DH does not have).
     *
     *              The right-click "Deactivate (remove from gantt)" menu
     *              item from PR #738 is the user-facing path. Apex / admin
     *              scripts that genuinely need a hard delete must explicitly
     *              set DeliveryWorkItemTriggerHandler.triggerDisabled = true
     *              before the DML so the deliberate bypass is auditable.
     * @param oldRecords List of WorkItem__c records being deleted.
     */
    public static void handleBeforeDelete(List<WorkItem__c> oldRecords) {
        // Skip the block in test context by default. Many existing tests
        // delete WIs as teardown / interim state and shouldn't need
        // triggerDisabled boilerplate everywhere — production protection
        // is what matters. The explicit refusal test in
        // DeliveryWorkItemTriggerHandlerTest.testHardDeleteIsRefused
        // flips enforceHardDeleteBlockInTest=true to verify the gate.
        if (Test.isRunningTest() && !enforceHardDeleteBlockInTest) {
            return;
        }
        if (isHardDeleteWindowOpen()) {
            return;
        }
        for (WorkItem__c wi : oldRecords) {
            wi.addError(
                'Hard-deleting WorkItem records is disabled. Use Deactivate ' +
                '(right-click on the gantt → "Deactivate") to soft-delete — ' +
                'preserves audit history, syncs cross-org cleanly, reversible. ' +
                'Admins who genuinely need a hard delete can set Delivery Hub Settings ' +
                '"Allow Work Item Hard Delete Until" to a near-future time, or set ' +
                'DeliveryWorkItemTriggerHandler.triggerDisabled = true before the DML.'
            );
        }
    }

    /**
     * @description True while the admin hard-delete window on DeliveryHubSettings__c
     *              (AllowWorkItemHardDeleteUntilDateTime__c) is in the future. Read with
     *              getInstance so the window can be opened for a single admin user.
     *              Subscriber orgs can't reach triggerDisabled from outside the
     *              namespace, so this is their only hard-delete path.
     * @return Whether WorkItem hard deletes are currently allowed.
     */
    @TestVisible
    private static Boolean isHardDeleteWindowOpen() {
        DeliveryHubSettings__c settings = DeliveryHubSettings__c.getInstance();
        return settings != null
            && settings.AllowWorkItemHardDeleteUntilDateTime__c != null
            && settings.AllowWorkItemHardDeleteUntilDateTime__c > System.now();
    }

    /**
     * @description Before-insert defaults for new WorkItems: stamps ActivatedDateTime__c
     *              (unless the inbound-sync ingestor owns it), defaults StageEnteredDateTime__c,
     *              and mints a bounty token when the item is published as a bounty.
     * @param newWorkItems List of WorkItem__c records being inserted.
     */
    public static void handleBeforeInsert(List<WorkItem__c> newWorkItems) {
        guardApprovedHours(newWorkItems, null);
        Datetime now = Datetime.now();
        // Skip the receiver-side auto-activate when either (a) the inbound-sync
        // ingestor is performing the insert — the source org owns
        // ActivatedDateTime__c, so its value (often null for non-active items)
        // is preserved; or (b) an inbound-request path (the Report Issue ghost
        // recorder) has opted this insert into intake-first, so the new request
        // stays un-activated and lands in the Intake queue for triage instead of
        // appearing straight on the Board.
        Boolean skipAutoActivate = DeliveryTriggerControl.inboundSyncContext
            || DeliveryTriggerControl.suppressAutoActivate;
        for (WorkItem__c workItem : newWorkItems) {
            if (!skipAutoActivate && workItem.ActivatedDateTime__c == null) {
                workItem.ActivatedDateTime__c = now;
            }
            if (workItem.StageEnteredDateTime__c == null) {
                workItem.StageEnteredDateTime__c = now;
            }
            // Auto-generate bounty token when published as a bounty
            if (workItem.BountyEnabledDateTime__c != null && String.isBlank(workItem.BountyTokenTxt__c)) {
                workItem.BountyTokenTxt__c = DeliveryBountyService.generateBountyToken();
            }
        }
    }

    /**
     * @description Pauses or resumes SLA clocks when a stage change matches the
     *              PauseOnStagesTxt__c / ResumeOnStagesTxt__c configuration on
     *              the matching SLARule__mdt record. Updates are performed via
     *              separate DML since this runs in after-update context.
     * @param newRows List of updated WorkItem__c records
     * @param oldMap  Map of pre-update WorkItem__c records
     */
    private static void handleSLAPauseResume(
        List<WorkItem__c> newRows,
        Map<Id, WorkItem__c> oldMap
    ) {
        List<WorkItem__c> slaUpdates = new List<WorkItem__c>();
        Datetime now = Datetime.now();

        for (WorkItem__c wi : newRows) {
            WorkItem__c old = oldMap.get(wi.Id);
            if (old == null || wi.StageNamePk__c == old.StageNamePk__c) {
                continue;
            }

            SLARule__mdt rule = DeliverySLAService.getRuleForContext(
                wi.WorkflowTypeTxt__c, wi.PriorityPk__c
            );
            if (rule == null) {
                continue;
            }

            String newStage = wi.StageNamePk__c;
            Set<String> pauseStages = parseStageSet(rule.PauseOnStagesTxt__c);
            Set<String> resumeStages = parseStageSet(rule.ResumeOnStagesTxt__c);

            // Pause: new stage is in the pause list and SLA is not already paused
            if (!pauseStages.isEmpty() && pauseStages.contains(newStage) && wi.SLAPausedDateTime__c == null) {
                slaUpdates.add(new WorkItem__c(
                    Id = wi.Id,
                    SLAPausedDateTime__c = now
                ));
            }
            // Resume: new stage is in the resume list and SLA is currently paused
            else if (!resumeStages.isEmpty() && resumeStages.contains(newStage) && wi.SLAPausedDateTime__c != null) {
                Decimal pausedDays = (Decimal)(now.getTime() - wi.SLAPausedDateTime__c.getTime()) / (1000.0 * 60 * 60 * 24);
                pausedDays = pausedDays.setScale(2, RoundingMode.HALF_UP);
                Decimal accrued = wi.SLAAccruedPauseDaysNumber__c != null ? wi.SLAAccruedPauseDaysNumber__c : 0;
                slaUpdates.add(new WorkItem__c(
                    Id = wi.Id,
                    SLAPausedDateTime__c = null,
                    SLAAccruedPauseDaysNumber__c = accrued + pausedDays
                ));
            }
        }

        if (!slaUpdates.isEmpty()) {
            Database.update(slaUpdates, AccessLevel.SYSTEM_MODE);
        }
    }

    /** WorkItem__c stage that means the work shipped and awaits verification. */
    @TestVisible
    private static final String STAGE_DEPLOYED_TO_PROD = 'Deployed to Prod';

    /**
     * @description BEFORE-UPDATE: when an item moves INTO 'Deployed to Prod',
     *              hand it to the configured approver
     *              (DeliveryHubSettings__c.ApproverUserIdTxt__c) for
     *              verification by setting DeveloperLookup__c — the org's
     *              assignee field — in the same DML (no extra update).
     *              Skips silently when the setting is blank/invalid, and
     *              skips inbound-sync writes (the source org owns assignment).
     * @param newWorkItems WorkItem__c rows being updated (mutable).
     * @param oldMap Pre-update rows keyed by Id.
     */
    private static void assignDeployVerifier(
        List<WorkItem__c> newWorkItems, Map<Id, WorkItem__c> oldMap
    ) {
        if (DeliveryTriggerControl.inboundSyncContext) {
            return;
        }
        List<WorkItem__c> deployed = collectNewlyDeployed(newWorkItems, oldMap);
        if (deployed.isEmpty()) {
            return;
        }
        for (WorkItem__c wi : deployed) {
            // Remembered so "send it back" can return it; and shipping again answers an earlier one.
            wi.BuiltByLookup__c = wi.DeveloperLookup__c;
            wi.SentBackReasonTxt__c = null;
            wi.SentBackByTxt__c = null;
            wi.SentBackDateTime__c = null;
        }
        Id verifierId = DeliveryNotificationService.resolveConfiguredApproverId();
        if (verifierId == null) {
            return;
        }
        for (WorkItem__c wi : deployed) {
            wi.DeveloperLookup__c = verifierId;
        }
    }

    /**
     * @description AFTER-UPDATE: one bell notification to the configured
     *              approver summarizing every item that entered
     *              'Deployed to Prod' in this transaction ("N item(s)
     *              deployed to production — please verify"). Delegates to
     *              DeliveryNotificationService, which enqueues the
     *              notification queueable and never breaks the caller.
     * @param newRows Updated WorkItem__c rows.
     * @param oldMap Pre-update rows keyed by Id.
     */
    private static void notifyDeployedToProd(
        List<WorkItem__c> newRows, Map<Id, WorkItem__c> oldMap
    ) {
        List<WorkItem__c> deployed = collectNewlyDeployed(newRows, oldMap);
        if (deployed.isEmpty()) {
            return;
        }
        List<Id> deployedIds = new List<Id>();
        for (WorkItem__c wi : deployed) {
            deployedIds.add(wi.Id);
        }
        DeliveryNotificationService.notifyDeployedToProd(deployedIds);
    }

    /**
     * @description Rows whose StageNamePk__c CHANGED TO 'Deployed to Prod' in
     *              this transaction (already-deployed rows don't re-fire).
     * @param newRows Current rows.
     * @param oldMap Pre-update rows keyed by Id.
     * @return The newly-deployed subset (possibly empty, never null).
     */
    private static List<WorkItem__c> collectNewlyDeployed(
        List<WorkItem__c> newRows, Map<Id, WorkItem__c> oldMap
    ) {
        List<WorkItem__c> out = new List<WorkItem__c>();
        for (WorkItem__c wi : newRows) {
            WorkItem__c old = oldMap == null ? null : oldMap.get(wi.Id);
            if (old != null
                && wi.StageNamePk__c == STAGE_DEPLOYED_TO_PROD
                && old.StageNamePk__c != STAGE_DEPLOYED_TO_PROD) {
                out.add(wi);
            }
        }
        return out;
    }

    /**
     * @description Parses a comma-separated string of stage names into a Set.
     * @param stages Comma-separated stage names (may be null or blank)
     * @return Set of trimmed stage name strings
     */
    private static Set<String> parseStageSet(String stages) {
        Set<String> result = new Set<String>();
        if (String.isBlank(stages)) {
            return result;
        }
        for (String s : stages.split(',')) {
            String trimmed = s.trim();
            if (String.isNotBlank(trimmed)) {
                result.add(trimmed);
            }
        }
        return result;
    }

    /**
     * @description Creates ActivityLog__c records for every stage transition, capturing
     *              old stage, new stage, duration in previous stage, and the user who
     *              made the change. Powers time-study analytics and audit trails.
     * @param newRows List of updated WorkItem__c records
     * @param oldMap  Map of pre-update WorkItem__c records
     */
    private static void logStageChanges(
        List<WorkItem__c> newRows,
        Map<Id, WorkItem__c> oldMap
    ) {
        List<ActivityLog__c> logs = new List<ActivityLog__c>();
        Datetime now = Datetime.now();
        String userId = UserInfo.getUserId();

        for (WorkItem__c t : newRows) {
            WorkItem__c old = oldMap.get(t.Id);
            if (old == null || t.StageNamePk__c == old.StageNamePk__c) {
                continue;
            }

            Decimal durationHours = 0;
            if (old.StageEnteredDateTime__c != null) {
                Long ms = now.getTime() - old.StageEnteredDateTime__c.getTime();
                durationHours = (Decimal.valueOf(ms) / 3600000).setScale(2, RoundingMode.HALF_UP);
            }

            Map<String, Object> ctx = new Map<String, Object>{
                'workItemId' => t.Id,
                'workItemName' => t.Name,
                'oldStage' => old.StageNamePk__c,
                'newStage' => t.StageNamePk__c,
                'durationHours' => durationHours,
                'oldStageEnteredAt' => String.valueOf(old.StageEnteredDateTime__c)
            };

            logs.add(new ActivityLog__c(
                ActionTypePk__c     = 'Stage_Change',
                ComponentNameTxt__c = 'DeliveryWorkItemTrigger',
                UserIdTxt__c        = userId,
                RecordIdTxt__c      = t.Id,
                ContextDataTxt__c   = JSON.serialize(ctx)
            ));
        }

        if (!logs.isEmpty()) {
            // Audit logging is best-effort. A failure here — e.g. STORAGE_LIMIT_EXCEEDED on a
            // receiving org during cross-org sync — must NEVER roll back the core WorkItem
            // write or drop a billable synced item from the invoice. Partial-success +
            // swallow, mirroring the guarded pattern in DeliveryFieldChangeService.
            try {
                Database.insert(logs, false, AccessLevel.SYSTEM_MODE);
            } catch (Exception e) {
                System.debug(
                    LoggingLevel.WARN,
                    'logStageChanges audit insert failed (non-fatal): ' + e.getMessage()
                );
            }
        }
    }

    /**
     * @description Sets StageEnteredDateTime__c when the stage changes during update.
     * @param newWorkItems List of WorkItem__c records being updated
     * @param oldMap Map of old WorkItem__c records keyed by Id
     */
    private static void stampStageEnteredOnUpdate(
        List<WorkItem__c> newWorkItems,
        Map<Id, WorkItem__c> oldMap
    ) {
        Datetime now = Datetime.now();
        for (WorkItem__c workItem : newWorkItems) {
            WorkItem__c oldItem = oldMap.get(workItem.Id);
            if (oldItem != null && workItem.StageNamePk__c != oldItem.StageNamePk__c) {
                workItem.StageEnteredDateTime__c = now;
            }
        }
    }

    // Approved hours come from an approval. Everyone with the app can edit items, clients included,
    // so typing them in is for a Delivery Hub admin.
    private static void guardApprovedHours(List<WorkItem__c> items, Map<Id, WorkItem__c> oldMap) {
        if (DeliveryTriggerControl.inboundSyncContext || DeliveryTriggerControl.approvalServiceContext) {
            return;
        }
        for (WorkItem__c item : items) {
            Decimal was = oldMap == null ? null : oldMap.get(item.Id).ClientPreApprovedHoursNumber__c;
            Boolean changed = (item.ClientPreApprovedHoursNumber__c == null ? 0 : item.ClientPreApprovedHoursNumber__c)
                != (was == null ? 0 : was);
            if (changed && !DeliveryAccessService.isAdmin()) {
                item.addError('Approved hours change when an offer is approved. '
                    + 'Ask the person running the work to send one.');
            }
        }
    }
}
