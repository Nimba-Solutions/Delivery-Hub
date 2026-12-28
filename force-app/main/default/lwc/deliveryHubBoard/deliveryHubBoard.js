/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Primary Kanban / list board for WorkItem__c — the central workspace surface.
 *               Mounts on AppPage / HomePage / RecordPage / Tab. Subscribes to the
 *               DeliveryWorkItemChange__e platform event for live refresh, supports drag/drop
 *               reorder + dependency creation, AI-enhanced detail views, and ETA recalculation
 *               (DeliveryWorkItemETAService). Optional @api networkEntityId scopes the board
 *               to a single entity; leave blank for admin "all entities" view.
 * @author       Cloud Nimbus LLC
 */
import { LightningElement, api, track, wire } from "lwc";
import { refreshApex } from "@salesforce/apex";
import { NavigationMixin } from "lightning/navigation";
import LightningConfirm from "lightning/confirm";

// Update this line to include createRecord, getRecord, and getFieldValue
import { updateRecord, createRecord, getRecord, getFieldValue } from "lightning/uiRecordApi";
import FORM_FACTOR from "@salesforce/client/formFactor";
import { toRichText } from "c/deliveryCommentFormat";

// Add these new imports for the current user
import USER_ID from "@salesforce/user/Id";
import USER_NAME_FIELD from "@salesforce/schema/User.Name";

import { ShowToastEvent } from "lightning/platformShowToastEvent";
import { subscribe, unsubscribe, onError } from 'lightning/empApi';
import draftBoardSummary from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryAiController.draftBoardSummary';

const WORK_ITEM_CHANGE_CHANNEL = '/event/%%%NAMESPACE_DOT%%%DeliveryWorkItemChange__e';

// --- Apex Imports ---
import getWorkItems from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryWorkItemController.getWorkItems";
import linkFilesAndSync from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryWorkItemController.linkFilesAndSync";
import getAiEnhancedWorkItemDetails from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryWorkItemController.getAiEnhancedWorkItemDetails";
import getWorkItemETAsWithPriority from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryWorkItemETAService.getWorkItemETAsWithPriority";
import getStoredETAs from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryWorkItemETAService.getStoredETAs";
import reorderWorkItem from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHubBoardController.reorderWorkItem";
import createDependency from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHubBoardController.createDependency";
import removeDependency from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHubBoardController.removeDependency";
import searchForPotentialBlockers from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHubBoardController.searchForPotentialBlockers";
import getBoardMetrics from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHubBoardController.getBoardMetrics";
import getWorkItemsForEntity from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHubBoardController.getWorkItemsForEntity";
import getBoardMetricsForEntity from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHubBoardController.getBoardMetricsForEntity";
import getRequiredFieldsForStage from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryWorkItemController.getRequiredFieldsForStage';
import getSettings from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHubSettingsController.getSettings';
import getWorkflowTypes from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryWorkflowConfigService.getWorkflowTypes';
import getWorkflowConfig from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryWorkflowConfigService.getWorkflowConfig';
import getWorkItemDetail from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHubBoardController.getWorkItemDetail';
import getSavedFilters from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliverySavedFilterController.getSavedFilters';
import saveBoardFilter from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliverySavedFilterController.saveBoardFilter';
import deleteSavedFilter from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliverySavedFilterController.deleteSavedFilter';

// --- NAMESPACE BRIDGE ---
const FIELDS = {
    ID: 'Id',
    NAME: 'Name',
    BRIEF_DESC: `%%%NAMESPACE_DOT%%%BriefDescriptionTxt__c`,
    DETAILS: `%%%NAMESPACE_DOT%%%DetailsTxt__c`,
    STAGE: `%%%NAMESPACE_DOT%%%StageNamePk__c`,
    PRIORITY: `%%%NAMESPACE_DOT%%%PriorityPk__c`,
    SORT_ORDER: `%%%NAMESPACE_DOT%%%SortOrderNumber__c`,
    IS_ACTIVE:  `%%%NAMESPACE_DOT%%%ActivatedDateTime__c`,
    STATUS_PK:  `%%%NAMESPACE_DOT%%%StatusPk__c`,
    TAGS: `%%%NAMESPACE_DOT%%%TagsTxt__c`,
    EPIC: `%%%NAMESPACE_DOT%%%EpicTxt__c`,
    INTENTION: `%%%NAMESPACE_DOT%%%ClientIntentionPk__c`,
    DEV_DAYS_SIZE: `%%%NAMESPACE_DOT%%%DeveloperDaysSizeNumber__c`,
    CALCULATED_ETA: `%%%NAMESPACE_DOT%%%CalculatedETADate__c`,
    
    // NEW FIELDS FOR CARD UI
    TOTAL_LOGGED_HOURS: `%%%NAMESPACE_DOT%%%TotalLoggedHoursSum__c`,
    ESTIMATED_HOURS: `%%%NAMESPACE_DOT%%%EstimatedHoursNumber__c`,
    PROJECTED_UAT_READY: `%%%NAMESPACE_DOT%%%ProjectedUATReadyDate__c`,
    
    DEVELOPER: `%%%NAMESPACE_DOT%%%DeveloperLookup__c`,
    // Relationships
    DEP_REL_BLOCKED_BY: `%%%NAMESPACE_DOT%%%BlockedByDeps__r`,
    DEP_REL_BLOCKING: `%%%NAMESPACE_DOT%%%BlockingDeps__r`,
    BLOCKING_WORK_ITEM: `%%%NAMESPACE_DOT%%%BlockingWorkItemLookup__c`,
    BLOCKED_WORK_ITEM: `%%%NAMESPACE_DOT%%%BlockedWorkItemLookup__c`,
    WORKFLOW_TYPE: `%%%NAMESPACE_DOT%%%WorkflowTypeTxt__c`,
    // Card enrichment
    LAST_MODIFIED: 'LastModifiedDate',
    COMMENT_REL: `%%%NAMESPACE_DOT%%%WorkItemComments__r`
};

export default class DeliveryHubBoard extends NavigationMixin(LightningElement) {
    /** @api Optional NetworkEntity record Id. When provided, scopes work items to this entity. Null/undefined = admin view (all entities). */
    @api networkEntityId = null;

    persona = "Client";
    sizeMode = "equalSized";
    displayMode = "kanban";
    showModal = false;
    @track selectedRecord = null;
    selectedStage = null;
    @track realRecords = [];
    moveComment = "";
    @track recentComments = [];
    isRecalculating = false;
    @track etaResults = [];
    @track showAllColumns = false;
    @track hideEmptyColumns = true;
    showCreateModal = false;
    nextSortOrder = 1;
    overallFilter = "all";
    intentionFilter = "all";
    @track uploadedFileIds = [];
    showMode = "overall";
    @track draggedItem = {};
    isDragging = false;
    placeholder = null;
    AiEnhancementEnabled = true;
    AiEstimation = true;
    AutoGenerateDescriptions = false;
    isAiProcessing = false;
    _autoEnhanceTimer = null;
    _autoEnhanceTriggered = false;
    @track aiSuggestions = null;
    createWorkItemTitle = "";
    createWorkItemDescription = "";
    estimatedDaysValue = null;
    @track formFieldValues = {};
    showTransitionModal = false;
    transitionWorkItemId = null;
    transitionTargetStage = null;
    @track transitionRequiredFields = [];
    isModalOpen = false;
    @track selectedWorkItem = {};
    searchTerm = '';
    @track searchResults = [];
    isSearching = false;
    hasValidOpenAIKey = false;
    myWorkOnly = false;

    // --- CMT-DRIVEN WORKFLOW STATE ---
    activeWorkflowType = 'Software_Delivery';
    @track workflowTypes = [];
    @track workflowConfig = null;

    // Board metrics
    @track boardMetrics = null;
    @track showBoardMetrics = true;

    // Weekly AI summary modal
    showWeeklyModal = false;
    weeklyUpdate = '';
    isWeeklyLoading = false;
    weeklyError = '';
    weeklyCopied = false;

    // --- Detail Panel State ---
    showDetailPanel = false;
    detailPanelVisible = false; // drives CSS transition
    @track detailWorkItem = null;
    @track detailComments = [];
    @track detailFiles = [];
    isDetailLoading = false;

    // --- Phase Accordion State ---
    boardViewMode = 'columns'; // 'columns' | 'phases'
    @track _collapsedPhases = {};

    // --- Quick-filter Pill Bar State ---
    activeQuickFilter = 'all';

    // --- Saved Filter State ---
    @track savedFilters = [];
    showSaveFilterModal = false;
    saveFilterLabel = '';
    saveFilterIsDefault = false;
    editingFilterId = null;
    showSavedFilterMenu = false;

    // --- Table View State ---
    @track tableSortColumn = 'stageProgress';
    @track tableSortDirection = 'asc';

    workItemsWire;
    _empSubscription = {};

    @wire(getRecord, { recordId: USER_ID, fields: [USER_NAME_FIELD] })
    currentUser;

    get currentUserName() {
        return getFieldValue(this.currentUser.data, USER_NAME_FIELD) || '';
    }

    get currentUserId() {
        return USER_ID;
    }

    // ── Negated getters for lwc:if migration ──
    get isNotAiProcessing()  { return !this.isAiProcessing; }
    get isWeeklyLoaded()     { return !this.isWeeklyLoading; }
    get hasNoBlockedBy()     { return !this.selectedWorkItem?.isBlockedBy?.length; }

    // ── Board metrics getters ──
    get hasMetrics()                { return this.showBoardMetrics && this.boardMetrics != null; }
    get metricsActiveCount()        { return this.boardMetrics?.activeCount ?? 0; }
    get metricsCompletedThisWeek()  { return this.boardMetrics?.completedThisWeek ?? 0; }
    get metricsCompletedThisMonth() { return this.boardMetrics?.completedThisMonth ?? 0; }
    get metricsAvgCycleTime()       { return this.boardMetrics?.avgCycleTimeDays ?? '—'; }
    get metricsBlockedCount()       { return this.boardMetrics?.blockedCount ?? 0; }
    get metricsAttentionCount()     { return this.boardMetrics?.attentionCount ?? 0; }
    get metricsBlockedClass() {
        const base = 'metric-item';
        return (this.boardMetrics?.blockedCount > 0) ? base + ' highlight-warning' : base;
    }
    get metricsAttentionClass() {
        const base = 'metric-item';
        return (this.boardMetrics?.attentionCount > 0) ? base + ' highlight-attention' : base;
    }

    // ── Mobile detection ──
    get isMobile() {
        return FORM_FACTOR === 'Small';
    }
    get isDesktop() {
        return !this.isMobile;
    }

    // ── Mobile collapsed stage state ──
    @track _collapsedStages = {};

    handleToggleStageCollapse(event) {
        const stage = event.currentTarget.dataset.stage;
        this._collapsedStages = {
            ...this._collapsedStages,
            [stage]: !this._collapsedStages[stage]
        };
    }

    isStageCollapsed(stage) {
        // On mobile, start collapsed except if the stage has items
        return !!this._collapsedStages[stage];
    }

    connectedCallback() {
        this.loadSettings();
        this.subscribeToWorkItemChanges();
        this.loadSavedFilters();
    }

    disconnectedCallback() {
        unsubscribe(this._empSubscription, () => {});
    }

    subscribeToWorkItemChanges() {
        subscribe(WORK_ITEM_CHANGE_CHANNEL, -1, (message) => {
            // The DeliveryWorkItemChange__e channel now carries comment_*
            // events as well as stage_change events. The board only cares
            // about stage transitions; ignoring chat noise prevents a
            // refresh storm whenever someone types in a record-page chat.
            const payload = message && message.data && message.data.payload;
            if (payload) {
                const changeType = payload.ChangeTypeTxt__c
                    || payload['delivery__ChangeTypeTxt__c'];
                if (changeType && changeType !== 'stage_change') {
                    return;
                }
            }
            refreshApex(this.workItemsWire);
        }).then(response => {
            this._empSubscription = response;
        });
        onError(error => {
            console.error('[DeliveryHubBoard] EMP API error:', JSON.stringify(error));
        });
    }

    get weeklyCopyLabel() {
        return this.weeklyCopied ? 'Copied!' : 'Copy';
    }

    handleWeeklyUpdate() {
        this.showWeeklyModal = true;
        this.weeklyUpdate = '';
        this.weeklyError = '';
        this.weeklyCopied = false;
        this.isWeeklyLoading = true;
        draftBoardSummary()
            .then(result => { this.weeklyUpdate = result; })
            .catch(error => {
                this.weeklyError = error.body ? error.body.message : error.message;
            })
            .finally(() => { this.isWeeklyLoading = false; });
    }

    closeWeeklyModal() {
        this.showWeeklyModal = false;
    }

    handleWeeklyCopy() {
        navigator.clipboard.writeText(this.weeklyUpdate)
            .then(() => {
                this.weeklyCopied = true;
                this.dispatchEvent(new ShowToastEvent({
                    title: 'Copied',
                    message: 'Weekly update copied to clipboard.',
                    variant: 'success'
                }));
                setTimeout(() => { this.weeklyCopied = false; }, 3000); // reset label
            })
            .catch(() => {
                this.dispatchEvent(new ShowToastEvent({
                    title: 'Copy failed',
                    message: 'Select the text manually and copy.',
                    variant: 'warning'
                }));
            });
    }

    async loadSettings() {
        try {
            const data = await getSettings();
            if (data) {
                this.AiEnhancementEnabled = data.aiSuggestionsEnabled || false;
                this.AiEstimation = data.aiEstimationEnabled || false;
                this.AutoGenerateDescriptions = data.autoGenerateDescriptions || false;
                this.hasValidOpenAIKey = data.openAiApiTested || false;
                this.showBoardMetrics = (data.showBoardMetrics !== undefined && data.showBoardMetrics !== null) ? data.showBoardMetrics : true;
            }
        } catch (error) {
            console.error('Error loading settings:', error);
        }
    }

    async createStatusComment(workItemId) {
        if (!this.moveComment || this.moveComment.trim() === "") {
            return;
        }

        const fields = {
            '%%%NAMESPACE_DOT%%%WorkItemId__c': workItemId,
            '%%%NAMESPACE_DOT%%%BodyTxt__c': this.moveComment,
            '%%%NAMESPACE_DOT%%%SourcePk__c': 'Salesforce',
            '%%%NAMESPACE_DOT%%%AuthorTxt__c': this.currentUserName 
        };

        const recordInput = { 
            // Note: apiName is a string value, so it was already fine, 
            // but the keys inside 'fields' MUST be quoted.
            apiName: '%%%NAMESPACE_DOT%%%WorkItemComment__c', 
            fields 
        };

        try {
            await createRecord(recordInput);
        } catch (error) {
            console.error('Failed to create WorkItemComment__c:', error);
            throw error;
        }
    }

    // --- CONFIGURATION MAPS REMOVED ---
    // statusColorMap, columnHeaderStyleMap, statusOwnerMap, ownerColorMap, columnDisplayNames,
    // personaColumnStatusMap, personaColumnExtensionMap, personaBoardViews,
    // transitionMap, backtrackMap are all now CMT-driven via workflowConfig.

    intentionColor = { "Will Do": "#2196F3", "Sizing Only": "#FFD54F" };
    personaAdvanceOverrides = {};
    personaBacktrackOverrides = {};

    @wire(getWorkflowTypes)
    wiredTypes({ data, error }) {
        if (data) { this.workflowTypes = data; }
        else if (error) { console.error('[DeliveryHubBoard] getWorkflowTypes error:', error); }
    }

    @wire(getWorkflowConfig, { workflowTypeName: '$activeWorkflowType' })
    wiredConfig({ data, error }) {
        if (data) {
            this.workflowConfig = data;
            // Reset persona if current one doesn't exist in new workflow
            const views = data.personaViews;
            if (views && !views[this.persona]) {
                const available = Object.keys(views);
                if (available.length > 0) {
                    this.persona = available[0];
                }
            }
        } else if (error) {
            console.error('[DeliveryHubBoard] getWorkflowConfig error:', error);
        }
    }

    @wire(getBoardMetricsForEntity, { entityId: '$networkEntityId', workflowType: '$activeWorkflowType' })
    wiredMetrics({ data, error }) {
        if (data) {
            this.boardMetrics = data;
        } else if (error) {
            console.error('[DeliveryHubBoard] getBoardMetrics error:', error);
        }
    }

    @wire(getWorkItemsForEntity, { entityId: '$networkEntityId', workflowType: '$activeWorkflowType' })
    wiredWorkItems(result) {
        this.workItemsWire = result;
        const { data, error } = result;
        if (data) {
            this.realRecords = [...data];
            this.loadETAs();
        } else if (error) {
            console.error("Work item wire error", error);
        }
    }

    openCreateModal() {
        const nums = (this.realRecords || [])
            .map((r) => {
                const val = r[FIELDS.SORT_ORDER] || r['delivery__SortOrderNumber__c'] || r['SortOrderNumber__c'];
                return val;
            })
            .filter((n) => n !== null && n !== undefined);
        
        this.nextSortOrder = nums.length ? Math.max(...nums) + 1 : 1;
        this.showCreateModal = true;
    }

    handleFileUpload(event) {
        const uploadedFiles = event.detail.files;
        this.uploadedFileIds.push(...uploadedFiles.map((file) => file.documentId));
    }

    handleCancelTransition() {
        this.closeModal();
    }

    closeModal() {
        this.showModal = false;
        this.selectedRecord = null;
        this.selectedStage = null;
        this.moveComment = "";
        this.isModalOpen = false;
        this.searchResults = [];
        this.searchTerm = '';
    }

    handleShowModeChange(event) {
        const selectedMode = event.currentTarget.dataset.mode;
        this.showMode = selectedMode;
        const buttons = this.template.querySelectorAll(".toolbar-button");
        buttons.forEach((button) => {
            if (button.dataset.mode === selectedMode) {
                button.classList.add("active");
            } else {
                button.classList.remove("active");
            }
        });
    }

    refreshWorkItems() {
        refreshApex(this.workItemsWire)
            .then(() => this.loadETAs())
            .catch((err) => console.error("Work item reload error", err));
    }

    get createDefaults() {
        // Only simple, always-valid defaults here. ActivatedDateTime__c (a
        // DateTime) and StatusPk__c are deliberately NOT defaulted at render
        // time: an ISO datetime in default-field-values makes the managed-object
        // create-defaults wire fail (generic "You don't have access to this
        // record", input-fields never render — F17, prod-only / namespaced).
        // Both are set authoritatively in handleCreateSubmit at submit time.
        return {
            [FIELDS.STAGE]:     'Backlog',
            [FIELDS.SORT_ORDER]: this.nextSortOrder,
            [FIELDS.PRIORITY]:  'Medium',
        };
    }

    // [Getter options]
    handleMyWorkToggle() {
        this.myWorkOnly = !this.myWorkOnly;
    }

    get myWorkButtonClass() {
        return this.myWorkOnly
            ? 'toolbar-button active my-work-btn'
            : 'toolbar-button my-work-btn';
    }

    get personaOptions() {
        const views = this.workflowConfig?.personaViews;
        if (views) return Object.keys(views).map(p => ({ label: p, value: p }));
        return ['Client', 'Consultant', 'Developer', 'QA'].map(p => ({ label: p, value: p }));
    }
    get sizeModeOptions() { return [{ label: "Equal Sized", value: "equalSized" }, { label: "Work Item Sized", value: "workItemSize" }]; }
    get hasRecentComments() { return (this.recentComments || []).length > 0; }
    get displayModeOptions() { return [{ label: "Kanban", value: "kanban" }, { label: "Compact", value: "compact" }, { label: "Table", value: "table" }]; }
    get mainBoardClass() { if (this.displayMode === "table") return "table-board"; if (this.displayMode === "compact") return "stage-columns compact"; return "stage-columns"; }
    get isTableMode() { return this.displayMode === "table"; }

    // =====================================================================
    // TABLE VIEW — sortable list mode
    // =====================================================================

    get tableWorkItems() {
        const stages = this.workflowConfig?.stages || [];
        const nonTerminal = stages.filter(s => !s.isTerminal);
        const total = nonTerminal.length || 1;

        const items = [...(this.filteredWorkItems || this.enrichedWorkItems || [])];

        // Enrich with progress
        const enriched = items.map(wi => {
            const stageIdx = nonTerminal.findIndex(s => s.apiValue === wi.uiStage);
            const isTerminal = stages.find(s => s.apiValue === wi.uiStage)?.isTerminal;
            const progress = isTerminal ? 100 : (stageIdx >= 0 ? Math.round(((stageIdx + 1) / total) * 100) : 0);
            const stageData = this._stageMap[wi.uiStage];
            return {
                ...wi,
                stageProgress: progress,
                stageProgressStyle: `width:${progress}%;background:${stageData?.headerBgColor || '#0070d2'};`,
                stageDisplayName: stageData?.displayName || wi.uiStage,
                rowClass: `table-row${wi.isCurrentlyBlocked ? ' table-row--blocked' : ''}${wi.isHighPriority ? ' table-row--high-priority' : ''}`
            };
        });

        // Sort
        const col = this.tableSortColumn;
        const dir = this.tableSortDirection === 'asc' ? 1 : -1;
        enriched.sort((a, b) => {
            let va = a[col], vb = b[col];
            if (col === 'stageProgress' || col === 'agingDays') {
                va = va || 0; vb = vb || 0;
                return (va - vb) * dir;
            }
            va = (va || '').toString().toLowerCase();
            vb = (vb || '').toString().toLowerCase();
            return va < vb ? -1 * dir : va > vb ? 1 * dir : 0;
        });

        return enriched;
    }

    get tableSortNameIcon() { return this.tableSortColumn === 'Name' ? (this.tableSortDirection === 'asc' ? 'utility:arrowup' : 'utility:arrowdown') : 'utility:sort'; }
    get tableSortTitleIcon() { return this.tableSortColumn === 'uiTitle' ? (this.tableSortDirection === 'asc' ? 'utility:arrowup' : 'utility:arrowdown') : 'utility:sort'; }
    get tableSortStageIcon() { return this.tableSortColumn === 'stageProgress' ? (this.tableSortDirection === 'asc' ? 'utility:arrowup' : 'utility:arrowdown') : 'utility:sort'; }
    get tableSortPriorityIcon() { return this.tableSortColumn === 'uiPriority' ? (this.tableSortDirection === 'asc' ? 'utility:arrowup' : 'utility:arrowdown') : 'utility:sort'; }
    get tableSortOwnerIcon() { return this.tableSortColumn === 'OwnerName' ? (this.tableSortDirection === 'asc' ? 'utility:arrowup' : 'utility:arrowdown') : 'utility:sort'; }
    get tableSortETAIcon() { return this.tableSortColumn === 'calculatedETA' ? (this.tableSortDirection === 'asc' ? 'utility:arrowup' : 'utility:arrowdown') : 'utility:sort'; }
    get tableSortHoursIcon() { return this.tableSortColumn === 'uiHours' ? (this.tableSortDirection === 'asc' ? 'utility:arrowup' : 'utility:arrowdown') : 'utility:sort'; }
    get tableSortAgingIcon() { return this.tableSortColumn === 'agingDays' ? (this.tableSortDirection === 'asc' ? 'utility:arrowup' : 'utility:arrowdown') : 'utility:sort'; }

    handleTableSort(event) {
        const column = event.currentTarget.dataset.column;
        if (this.tableSortColumn === column) {
            this.tableSortDirection = this.tableSortDirection === 'asc' ? 'desc' : 'asc';
        } else {
            this.tableSortColumn = column;
            this.tableSortDirection = 'asc';
        }
    }

    get hasTableWorkItems() {
        return (this.tableWorkItems || []).length > 0;
    }

    // --- ENRICHED WORK ITEMS (Namespace Agnostic & Sorted) ---
    get enrichedWorkItems() {
        const norm = (id) => (id || "").substring(0, 15);

        const etaMap = new Map(
            (this.etaResults || [])
                .filter((dto) => !!dto.workItemId)
                .map((dto) => [norm(dto.workItemId), dto])
        );

        // Helper to safely get field value regardless of namespace presence
        const getValue = (record, fieldName) => {
            if (!record) return null;
            if (record[fieldName] !== undefined) return record[fieldName];
            let localName = fieldName.replace('', '').replace('delivery__', '');
            if (record[localName] !== undefined) return record[localName];
            let nsName = 'delivery__' + localName;
            if (record[nsName] !== undefined) return record[nsName];
            return null;
        };

        // Helper to calculate day difference
        const getDayDiffString = (targetDateStr) => {
            if (!targetDateStr) return "";
            
            const today = new Date();
            today.setHours(0, 0, 0, 0); // Normalize to midnight
            
            const target = new Date(`${targetDateStr}T00:00:00`); // local midnight, not UTC
            target.setHours(0, 0, 0, 0); // Normalize to midnight
            
            // Calculate difference in milliseconds
            const diffTime = target - today;
            // Convert to days
            const diffDays = Math.ceil(diffTime / (1000 * 60 * 60 * 24)); 

            if (diffDays > 0) return ` (+${diffDays}d)`;
            if (diffDays < 0) return ` (${diffDays}d)`; // Negative sign is automatic
            return " (Today)";
        };

        // 1. Sort Records Client-Side
        const sortedRecords = [...(this.realRecords || [])].sort((a, b) => {
            const orderA = getValue(a, FIELDS.SORT_ORDER) || 0;
            const orderB = getValue(b, FIELDS.SORT_ORDER) || 0;
            return orderA - orderB;
        });

        return sortedRecords.map((rec) => {
            const etaDto = etaMap.get(norm(rec.Id));

            // Extract values safely
            const briefDesc = getValue(rec, FIELDS.BRIEF_DESC);
            const details = getValue(rec, FIELDS.DETAILS);
            const priority = getValue(rec, FIELDS.PRIORITY);
            const tags = getValue(rec, FIELDS.TAGS);
            const stage = getValue(rec, FIELDS.STAGE); 
            const intention = getValue(rec, FIELDS.INTENTION);
            const size = getValue(rec, FIELDS.DEV_DAYS_SIZE);
            
            const actualHours = getValue(rec, FIELDS.TOTAL_LOGGED_HOURS) || 0;
            const estimatedHours = getValue(rec, FIELDS.ESTIMATED_HOURS) || 0;
            const uatDate = getValue(rec, FIELDS.PROJECTED_UAT_READY);
            const recordStoredETA = getValue(rec, FIELDS.CALCULATED_ETA);

            // --- DATE DISPLAY LOGIC ---
            let displayDate = "—";
            let dateLabel = "No Date";
            let rawDateForDiff = null; // Store the raw date to calculate the diff
            
            if (etaDto && etaDto.calculatedETA) {
                // 1. Live Calculation
                rawDateForDiff = etaDto.calculatedETA;
                displayDate = new Date(rawDateForDiff).toLocaleDateString(undefined, { timeZone: 'UTC' });
                dateLabel = "Est. Completion";
            } else if (recordStoredETA) {
                // 2. Stored Value (Fallback)
                rawDateForDiff = recordStoredETA;
                // Parse date manually to avoid timezone shifts on simple YYYY-MM-DD strings
                displayDate = new Date(rawDateForDiff).toLocaleDateString(undefined, { timeZone: 'UTC' });
                dateLabel = "Est. Completion";
            }

            // Append day difference if we have a valid ETA date
            if (rawDateForDiff) {
                displayDate += getDayDiffString(rawDateForDiff);
            }

            // UAT Date Display
            let displayUAT = null;
            if (uatDate) {
                displayUAT = new Date(uatDate).toLocaleDateString(undefined, { month: 'short', day: 'numeric', timeZone: 'UTC' });
            }

            const hoursDisplay = `${actualHours} / ${estimatedHours}h`;

            const blockedByRaw = getValue(rec, FIELDS.DEP_REL_BLOCKED_BY) || [];
            const blockingRaw = getValue(rec, FIELDS.DEP_REL_BLOCKING) || [];

            const isBlockedBy = blockedByRaw.map(dep => ({
                id: getValue(dep, FIELDS.BLOCKING_WORK_ITEM),
                name: dep['BlockingWorkItemLookup__r']?.Name || dep['BlockingWorkItemLookup__r']?.Name || dep['BlockingWorkItemLookup__c'],
                dependencyId: dep.Id
            }));

            const isBlocking = blockingRaw.map(dep => ({
                id: getValue(dep, FIELDS.BLOCKED_WORK_ITEM),
                name: dep['BlockedWorkItemLookup__r']?.Name || dep['BlockedWorkItemLookup__r']?.Name || dep['BlockedWorkItemLookup__c'],
                dependencyId: dep.Id
            }));

            const getTagsArray = (tagsString) => {
                if (!tagsString || typeof tagsString !== "string") return [];
                return tagsString.split(",").map((tag) => tag.trim()).filter((tag) => tag);
            };

            // ETA Confidence from the DTO
            const confidencePercent = (etaDto && etaDto.confidencePercent != null) ? etaDto.confidencePercent : null;
            let confidenceLabel = null;
            let confidenceClass = 'confidence-badge';
            if (confidencePercent != null) {
                confidenceLabel = `${confidencePercent}%`;
                if (confidencePercent >= 75) { confidenceClass += ' confidence--high'; }
                else if (confidencePercent >= 50) { confidenceClass += ' confidence--medium'; }
                else { confidenceClass += ' confidence--low'; }
            }

            // Comment count from subquery
            const commentsRaw = getValue(rec, FIELDS.COMMENT_REL) || [];
            const commentCount = commentsRaw.length;

            // Aging: days since last modified
            const lastMod = getValue(rec, FIELDS.LAST_MODIFIED);
            let agingDays = 0;
            if (lastMod) {
                agingDays = Math.floor((Date.now() - new Date(lastMod).getTime()) / 86400000);
            }
            let agingClass = '';
            if (agingDays >= 14) {
                agingClass = 'aging-dot aging-dot--critical';
            } else if (agingDays >= 7) {
                agingClass = 'aging-dot aging-dot--warning';
            } else if (agingDays >= 5) {
                agingClass = 'aging-dot aging-dot--stale';
            }

            return {
                ...rec,
                uiId: rec.Id,
                uiTitle: briefDesc,
                uiDescription: details,
                uiSize: size || "--",
                uiHours: hoursDisplay,
                uiUat: displayUAT,
                uiStage: stage,
                uiIntention: intention,
                uiPriority: priority,
                calculatedETA: displayDate,
                dateTooltip: dateLabel,
                confidencePercent,
                confidenceLabel,
                confidenceClass,
                hasConfidence: confidencePercent != null,
                isBlockedBy: isBlockedBy,
                isBlocking: isBlocking,
                isCurrentlyBlocked: isBlockedBy.length > 0,
                OwnerName: rec.Owner?.Name,
                uiOwnerId: rec.OwnerId || '',
                uiDeveloperId: getValue(rec, FIELDS.DEVELOPER) || '',
                isHighPriority: priority?.toLowerCase() === "high",
                tags: getTagsArray(tags),
                cardClasses: `work-item-card`,
                priorityClasses: `priority-badge priority-${priority?.toLowerCase()}`,
                commentCount,
                hasComments: commentCount > 0,
                commentLabel: commentCount === 1 ? '1' : `${commentCount}`,
                agingDays,
                agingClass,
                hasAging: agingDays >= 5,
                agingLabel: `${agingDays}d`,
            };
        });
    }

    // -----------------------------------------------------------------------
    // CMT helper: stage lookup map keyed by apiValue
    // -----------------------------------------------------------------------
    get _stageMap() {
        if (!this.workflowConfig?.stages) return {};
        const map = {};
        this.workflowConfig.stages.forEach(s => { map[s.apiValue] = s; });
        return map;
    }

    // -----------------------------------------------------------------------
    // stageColumns — CMT-driven, replaces all hardcoded persona/color maps
    // -----------------------------------------------------------------------
    get stageColumns() {
        if (!this.workflowConfig) return [];

        const { type, stages, personaViews } = this.workflowConfig;
        const stageMap = this._stageMap;
        const enriched = this.filteredWorkItems || [];

        // Phase-group filters for overallFilter
        const PREDEV_PHASES  = new Set(['Planning', 'Approval']);
        const INDEV_PHASES   = new Set(['Development', 'Testing']);
        const DEPLOYED_PHASES = new Set(['UAT', 'Deployment', 'Done']);

        const applyWorkItemFilters = (workItems, headerBg) =>
            workItems
                .filter(t => {
                    if (this.intentionFilter === 'all') return true;
                    return (t.uiIntention || '').trim().toLowerCase() === this.intentionFilter.toLowerCase();
                })
                .filter(t => {
                    if (!this.myWorkOnly) return true;
                    const uid = (USER_ID || '').substring(0, 15);
                    return (t.uiOwnerId || '').substring(0, 15) === uid ||
                           (t.uiDeveloperId || '').substring(0, 15) === uid;
                })
                .map(wi => ({ ...wi, cardStyle: `border-left-color: ${headerBg} !important;` }));

        let columns;

        if (type?.useSimplifiedView) {
            // SIMPLIFIED WORKFLOW (e.g. Loan Approval) — each stage is its own column
            columns = stages
                .filter(s => this.showAllColumns ? true : s.isVisibleByDefault)
                .map(s => {
                    const bg = s.headerBgColor || '#ffffff';
                    const color = s.headerTextColor || '#111827';
                    const columnWorkItems = applyWorkItemFilters(enriched.filter(t => t.uiStage === s.apiValue), bg);
                    return {
                        stage: s.apiValue,
                        displayName: s.displayName || s.apiValue,
                        headerStyle: `background:${bg};color:${color};`,
                        workItems: columnWorkItems,
                        bodyClasses: `kanban-column-body ${columnWorkItems.length > 0 ? 'has-items' : 'is-empty'}`
                    };
                });
        } else {
            // FULL WORKFLOW (e.g. Software Delivery) — use persona views
            const personaView = (personaViews || {})[this.persona] || [];

            columns = personaView
                .filter(col => {
                    if (!this.showAllColumns && col.isExtended) return false;
                    if (this.overallFilter === 'all') return true;
                    const colPhases = (col.stages || []).map(sv => stageMap[sv]?.phase).filter(Boolean);
                    if (this.overallFilter === 'predev')   return colPhases.some(p => PREDEV_PHASES.has(p));
                    if (this.overallFilter === 'indev')    return colPhases.some(p => INDEV_PHASES.has(p));
                    if (this.overallFilter === 'deployed') return colPhases.some(p => DEPLOYED_PHASES.has(p));
                    return true;
                })
                .map(col => {
                    const colStages = col.stages || [];
                    // Use header style from the first stage in this column
                    const firstStage = colStages.length > 0 ? stageMap[colStages[0]] : null;
                    const bg = firstStage?.headerBgColor || '#ffffff';
                    const color = firstStage?.headerTextColor || '#111827';
                    const columnWorkItems = applyWorkItemFilters(
                        enriched.filter(t => colStages.includes(t.uiStage)), bg
                    );
                    return {
                        stage: col.columnName,
                        displayName: col.columnName,
                        headerStyle: `background:${bg};color:${color};`,
                        workItems: columnWorkItems,
                        bodyClasses: `kanban-column-body ${columnWorkItems.length > 0 ? 'has-items' : 'is-empty'}`
                    };
                });
        }

        const isMobile = this.isMobile;

        // Enrich columns with mobile-specific data
        const enrichedColumns = columns.map(col => {
            const isCollapsed = isMobile && this.isStageCollapsed(col.stage);
            // For mobile, enrich work items with swipe data per-item
            const workItemsWithSwipe = isMobile ? col.workItems.map(wi => {
                const swipeData = this.getSwipeDataForStage(wi.uiStage);
                return {
                    ...wi,
                    swipeForwardStageName: swipeData.forwardStageName,
                    swipeForwardStageValue: swipeData.forwardStageValue,
                    swipeBacktrackStageName: swipeData.backtrackStageName,
                    swipeBacktrackStageValue: swipeData.backtrackStageValue,
                    swipeIsTerminal: swipeData.isTerminal
                };
            }) : col.workItems;

            return {
                ...col,
                workItems: workItemsWithSwipe,
                isCollapsed,
                isExpanded: !isCollapsed,
                mobileHeaderClasses: `mobile-stage-header ${isCollapsed ? 'collapsed' : 'expanded'}`,
                collapseIcon: isCollapsed ? 'utility:chevronright' : 'utility:chevrondown',
                bodyClasses: isCollapsed
                    ? `kanban-column-body mobile-collapsed ${col.workItems.length > 0 ? 'has-items' : 'is-empty'}`
                    : col.bodyClasses
            };
        });

        if (this.showMode === 'active' || this.hideEmptyColumns) {
            return enrichedColumns.filter(col => col.workItems.length > 0); // eslint-disable-line no-magic-numbers
        }
        return enrichedColumns;
    }

    getClientCardColor(status) {
        return this._stageMap[status]?.cardColor || '#eee';
    }

    get advanceOptions() {
        if (!this.selectedRecord || !this.workflowConfig) return [];
        const currStage = this.enrichedWorkItems.find(t => t.Id === this.selectedRecord.Id)?.uiStage;
        if (!currStage) return [];

        const stageMap = this._stageMap;
        const stageData = stageMap[currStage];
        const nextStages = stageData?.forwardTransitions || [];

        return nextStages.filter(tgt => tgt !== currStage).map(tgt => {
            const tgtData = stageMap[tgt];
            const bg = tgtData?.headerBgColor || '#e0e0e0';
            const color = tgtData?.headerTextColor || '#222';
            const icon = tgt === 'Cancelled' ? '🛑' : '➡️';
            return { value: tgt, label: tgt, icon, style: `background:${bg};color:${color};`, autofocus: false };
        });
    }

    get backtrackOptions() {
        if (!this.selectedRecord || !this.workflowConfig) return [];
        const currStage = this.enrichedWorkItems.find(t => t.Id === this.selectedRecord.Id)?.uiStage;
        if (!currStage) return [];

        const stageMap = this._stageMap;
        const stageData = stageMap[currStage];
        const prevStages = stageData?.backtrackTransitions || [];

        return prevStages.map(tgt => {
            const tgtData = stageMap[tgt];
            const bg = tgtData?.headerBgColor || '#e0e0e0';
            const color = tgtData?.headerTextColor || '#222';
            return { value: tgt, label: tgt, icon: '⬅️', style: `background:${bg};color:${color};` };
        });
    }

    // [Filter Options]
    get overallFilterOptions() { return [{ label: "All", value: "all" }, { label: "Pre-Dev", value: "predev" }, { label: "In-Dev & Review", value: "indev" }, { label: "Deployed/Done", value: "deployed" }]; }
    get intentionFilterOptions() { return [{ label: "All", value: "all" }, { label: "Will Do", value: "Will Do" }, { label: "Sizing Only", value: "Sizing Only" }]; }

    handleIntentionFilterChange(e) { this.intentionFilter = e.detail ? e.detail.value : e.target.value; }
    handleOverallFilterChange(e) { this.overallFilter = e.detail ? e.detail.value : e.target.value; }
    handleToggleColumns(e) { this.showAllColumns = e.target.checked; this.logBoardState(); }
    handleToggleHideEmpty(evt) { this.hideEmptyColumns = evt.target.checked; }
    columnOwner(colName) {
        const personaView = (this.workflowConfig?.personaViews || {})[this.persona] || [];
        const col = personaView.find(c => c.columnName === colName);
        const firstStageApiValue = (col?.stages || [])[0];
        return this._stageMap[firstStageApiValue]?.ownerPersona || 'Default';
    }
    
    // --- LOAD ETAS ---
    // Reads what is saved. Opening the Board must never move anyone's dates.
    loadETAs() {
        getStoredETAs()
        .then((result) => {
            this.etaResults = result && result.workItems ? [...result.workItems] : [];
        })
        .catch((err) => {
            this.etaResults = [];
            console.error("ETA error:", err);
        });
    }

    // The only place on the Board that writes dates, and only after a yes.
    async handleRecalculate() {
        const isSure = await LightningConfirm.open({
            label: "Recalculate dates",
            message: "This works out new start and end dates for open work from its hours, order and developer. "
                + "It replaces dates set by hand on the timeline. Items it can't work out, such as blocked ones, keep the dates they have.",
            theme: "warning"
        });
        if (!isSure) return;
        this.isRecalculating = true;
        try {
            await getWorkItemETAsWithPriority({ numberOfDevs: 1, prioritizedWorkItemIds: null });
            this.showToast("Dates recalculated", "The Board and the timeline now show the new dates.", "success");
            this.refreshWorkItems();
        } catch (error) {
            this.showToast("Dates not recalculated", error.body?.message || error.message, "error");
        } finally {
            this.isRecalculating = false;
        }
    }

    getWorkItemETA(workItemId) {
        return (this.etaResults || []).find((e) => e.workItemId === workItemId) || {};
    }

    handlePersonaChange(e) {
        this.persona = e.detail ? e.detail.value : e.target.value;
        this.logBoardState();
    }

    // No-op placeholder retained for callers; previously logged board state
    // for diagnostics. Safe to extend later if observability is needed.
    logBoardState() {}

    handleSizeModeChange(e) { this.sizeMode = e.detail ? e.detail.value : e.target.value; }
    handleDisplayModeChange(e) { this.displayMode = e.detail ? e.detail.value : e.target.value; }
    
    handleCardClick(e) {
        const id = e.currentTarget?.dataset?.id || e.target?.dataset?.id;
        this.selectedRecord = (this.realRecords || []).find((r) => r.Id === id);
        this.selectedStage = null;
        this.showModal = true;
        this.moveComment = "";
    }

    async handleAdvanceOption(e) {
        const newStage = e.currentTarget.dataset.value; // Use currentTarget
        const workItemId = this.selectedRecord.Id;
        try {
            const requiredFields = await getRequiredFieldsForStage({ targetStage: newStage });
            if (requiredFields && requiredFields.length > 0) {
                this.closeModal();
                this.transitionWorkItemId = workItemId;
                this.transitionTargetStage = newStage;
                this.transitionRequiredFields = requiredFields;
                this.showTransitionModal = true;
            } else {
                this.selectedStage = newStage;
                this.handleSaveTransition();
            }
        } catch (error) {
            console.error('Stage Check Error:', error);
            this.showToast('Error', 'Could not check for stage requirements.', 'error');
        }
    }

    async handleBacktrackOption(e) {
        const newStage = e.target.dataset.value;
        const workItemId = this.selectedRecord.Id;
        try {
            const requiredFields = await getRequiredFieldsForStage({ targetStage: newStage });
            if (requiredFields && requiredFields.length > 0) {
                this.closeModal();
                this.transitionWorkItemId = workItemId;
                this.transitionTargetStage = newStage;
                this.transitionRequiredFields = requiredFields;
                this.showTransitionModal = true;
            } else {
                this.selectedStage = newStage;
                this.handleSaveTransition();
            }
        } catch (error) {
            this.showToast('Error', 'Could not check for stage requirements.', 'error');
        }
    }

    handleStageChange(e) { this.selectedStage = e.detail ? e.detail.value : e.target.value; }
    handleCommentChange(e) { this.moveComment = e.detail ? e.detail.value : e.target.value; }
    
    handleSaveTransition() {
        const rec = this.selectedRecord;
        const newStage = this.selectedStage;
        
        if (!rec || !newStage) {
            this.closeModal();
            return;
        }

        const fields = { 
            Id: rec.Id, 
            '%%%NAMESPACE_DOT%%%StageNamePk__c': newStage 
        };

        updateRecord({ fields })
            .then(async () => {
                let commentCreated = false;

                // this.moveComment is still valid here because we haven't closed the modal yet
                if (this.moveComment && this.moveComment.trim() !== "") {
                    try {
                        await this.createStatusComment(rec.Id);
                        commentCreated = true;
                    } catch (commentErr) {
                        console.warn('Comment creation failed but work item was updated', commentErr);
                    }
                }

                if (commentCreated) {
                    this.showToast("Success", "Work item moved and comment added.", "success");
                } else {
                    this.showToast("Success", "Work item moved to " + newStage + ".", "success");
                }

                this.refreshWorkItems(); 
                this.closeModal(); // MOVED HERE
            })
            .catch((error) => {
                console.error("Update Error:", error);
                this.showToast("Error", "Failed to update work item.", "error");
                this.closeModal(); // MOVED HERE
            });
            
        // REMOVED from here
    }

    // FIX: Removed unused event param
    async handleTransitionSuccess(event) {
        const workItemId = event.detail.id;
        let commentCreated = false;

        if (this.moveComment && this.moveComment.trim() !== "") {
            try {
                await this.createStatusComment(workItemId);
                commentCreated = true;
            } catch (err) {
                console.warn('Comment failed but stage transition succeeded', err);
                // Optionally: this.showToast('Warning', 'Comment could not be saved', 'warning');
            }
        }

        if (commentCreated) {
            this.showToast('Success', 'Work item updated and comment saved.', 'success');
        } else {
            this.showToast('Success', 'Work item moved successfully.', 'success');
        }

        this.closeTransitionModal();
        this.refreshWorkItems();
    }

    handleTransitionError(event) {
        this.showToast('Error Saving Work Item', 'Please review the fields and try again.', 'error');
        console.error('Error on transition save:', JSON.stringify(event.detail));
    }

    // [Drag Handlers]
    handleDragStart(event) {
        this.isDragging = true;
        const workItemId = event.target.dataset.id;
        event.dataTransfer.setData("text/plain", workItemId);
        event.dataTransfer.effectAllowed = "move";
        // Enriched work items are sorted; use this to find the drag item
        this.draggedItem = this.enrichedWorkItems.find((t) => t.uiId === workItemId);

        this.placeholder = document.createElement("div");
        this.placeholder.className = "drag-placeholder";
        this.placeholder.style.height = `${event.target.offsetHeight}px`;

        const board = this.template.querySelector(".js-kanban-board");
        if (board) {
            board.classList.add("drag-is-active");
        }
        setTimeout(() => {
            event.target.classList.add("is-dragging");
        }, 0);
    }

    handleDragEnd() {
        this.isDragging = false;
        const draggingCard = this.template.querySelector(".is-dragging");
        if (draggingCard) {
            draggingCard.classList.remove("is-dragging");
        }
        if (this.placeholder && this.placeholder.parentNode) {
            this.placeholder.parentNode.removeChild(this.placeholder);
        }
        this.placeholder = null;

        this.template.querySelectorAll(".kanban-column.drag-over").forEach((col) => {
            col.classList.remove("drag-over");
        });

        const board = this.template.querySelector(".js-kanban-board");
        if (board) {
            board.classList.remove("drag-is-active");
        }
    }

    handleDragOver(event) {
        event.preventDefault();
        const column = event.currentTarget.closest(".kanban-column");
        if (!column) return;

        if (!column.classList.contains("drag-over")) {
            this.template.querySelectorAll(".kanban-column.drag-over").forEach((col) => col.classList.remove("drag-over"));
            column.classList.add("drag-over");
        }

        const cardsContainer = column.querySelector(".kanban-column-body");
        const afterElement = this.getDragAfterElement(cardsContainer, event.clientY);

        if (afterElement == null) {
            cardsContainer.appendChild(this.placeholder);
        } else {
            cardsContainer.insertBefore(this.placeholder, afterElement);
        }
    }

    handleDragLeave(event) {
        const column = event.currentTarget.closest(".kanban-column");
        if (column) {
            column.classList.remove("drag-over");
        }
    }

    getDragAfterElement(container, y) {
        const draggableElements = [...container.querySelectorAll(".work-item-card:not(.is-dragging)")];
        return draggableElements.reduce((closest, child) => {
            const box = child.getBoundingClientRect();
            const offset = y - box.top - box.height / 2;
            if (offset < 0 && offset > closest.offset) {
                return { offset: offset, element: child };
            } else {
                return closest;
            }
        }, { offset: Number.NEGATIVE_INFINITY }).element;
    }

    // --- UPDATED DROP HANDLER (with transition validation) ---
    async handleDrop(event) {
        event.preventDefault();
        const workItemId = this.draggedItem.uiId;
        const dropColumnEl = event.target.closest('.kanban-column');

        if (!dropColumnEl) {
            this.handleDragEnd();
            return;
        }

        const targetColumnStage = dropColumnEl.dataset.stage;

        // 1. Get the internal Salesforce Picklist value for this column (via CMT persona views)
        const personaView = (this.workflowConfig?.personaViews || {})[this.persona] || [];
        const col = personaView.find(c => c.columnName === targetColumnStage);
        const newInternalStage = (col?.stages || [])[0];
        if (!newInternalStage) {
            this.handleDragEnd();
            this.showToast('Error', 'Invalid target stage.', 'error');
            return;
        }

        // 2. Validate transition is allowed by CMT workflow config
        const currentStage = this.draggedItem.uiStage;
        if (currentStage && currentStage !== newInternalStage) {
            const stageData = this._stageMap[currentStage];
            const allowedForward = stageData?.forwardTransitions || [];
            const allowedBacktrack = stageData?.backtrackTransitions || [];
            const allAllowed = [...allowedForward, ...allowedBacktrack];
            if (allAllowed.length > 0 && !allAllowed.includes(newInternalStage)) {
                this.handleDragEnd();
                this.showToast(
                    'Invalid Transition',
                    `Cannot move from "${currentStage}" to "${newInternalStage}". Check the allowed workflow transitions.`,
                    'warning'
                );
                return;
            }
        }

        // 2. Calculate the INTEGER Index where the user dropped the card
        const columnWorkItems = this.stageColumns.find(c => c.stage === targetColumnStage).workItems || [];
        let dropIndex = columnWorkItems.length; // Default to end

        // FIX: Calculate position BEFORE calling handleDragEnd (which destroys the placeholder)
        if (this.placeholder && this.placeholder.parentNode) {
            const nextSibling = this.placeholder.nextElementSibling;
            if (nextSibling) {
                const nextId = nextSibling.dataset.id;
                // Find index of that work item in the data array
                const indexInData = columnWorkItems.findIndex(t => t.uiId === nextId);
                // If we found the neighbor, put our work item at that index.
                if (indexInData !== -1) {
                    dropIndex = indexInData;
                }
            } else {
                // No next sibling means we dropped at the very bottom
                dropIndex = columnWorkItems.length;
            }
        }

        // 3. NOW it is safe to cleanup the drag visuals
        this.handleDragEnd();

        // 4. Call Apex to Reorder
        try {
            await reorderWorkItem({
                workItemId: workItemId,
                newStage: newInternalStage,
                newIndex: dropIndex
            });
            this.showToast('Success', 'Work item moved.', 'success');
            this.refreshWorkItems();
        } catch (error) {
            const errorMessage = error.body?.message || 'An unknown error occurred.';
            this.showToast('Move Failed', errorMessage, 'error');
        }
    }

    // 3. ADD this new helper function to calculate sort order
    calculateNewSortOrder(placeholder, columnWorkItems) {
        const prevSibling = placeholder.previousElementSibling;
        const nextSibling = placeholder.nextElementSibling;

        // Find the corresponding work item data for the siblings
        const prevWorkItem = prevSibling
            ? columnWorkItems.find((t) => t.uiId === prevSibling.dataset.id)
            : null;
        const nextWorkItem = nextSibling
            ? columnWorkItems.find((t) => t.uiId === nextSibling.dataset.id)
            : null;

        // FIX: Handle namespace for SortOrder here too using our new safe patterns or direct access
        const getSort = (t) => t[FIELDS.SORT_ORDER] || t['delivery__SortOrderNumber__c'] || t['SortOrderNumber__c'] || 0;

        const sortBefore = prevWorkItem ? getSort(prevWorkItem) : 0;

        if (nextWorkItem) {
            return (sortBefore + getSort(nextWorkItem)) / 2.0;
        } else {
            return sortBefore + 1;
        }
    }
    
    // --- NEW: Handle Create Submit to force Defaults ---
    handleCreateSubmit(event) {
        event.preventDefault(); 
        const fields = event.detail.fields;
        
        // Force defaults (namespaced keys). ActivatedDateTime__c is a DateTime
        // stamp, not a Boolean — set "now" to activate (a Boolean breaks create, F16).
        fields[FIELDS.IS_ACTIVE]     = new Date().toISOString();
        fields[FIELDS.STATUS_PK]     = 'New';
        fields[FIELDS.WORKFLOW_TYPE] = this.activeWorkflowType;
        if (!fields[FIELDS.PRIORITY]) {
            fields[FIELDS.PRIORITY] = 'Medium';
        }

        this.template.querySelector('lightning-record-edit-form').submit(fields);
    }
    
    handleCreateCancel() {
        this.showCreateModal = false;
        this.aiSuggestions = null;
        this.isAiProcessing = false;
        this.createWorkItemTitle = "";
        this.createWorkItemDescription = "";
        this.formFieldValues = {};
        this._autoEnhanceTriggered = false;
        clearTimeout(this._autoEnhanceTimer);
    }

    handleCreateSuccess(event) {
        this.showCreateModal = false;
        const newWorkItemId = event.detail.id;

        if (this.uploadedFileIds.length > 0) {
            linkFilesAndSync({
                workItemId: newWorkItemId,
                contentDocumentIds: this.uploadedFileIds,
            }).catch((error) => {
                console.error("Error linking files:", error);
            });
            this.uploadedFileIds = [];
        }

        this.aiSuggestions = null;
        this.isAiProcessing = false;
        this.createWorkItemTitle = "";
        this.createWorkItemDescription = "";
        this.formFieldValues = {};
        this._autoEnhanceTriggered = false;
        clearTimeout(this._autoEnhanceTimer);

        this.refreshWorkItems();
    }

    handleCreateError(event) {
        // F11: the create form previously had no onerror handler, so a rejected
        // create (validation rule, a required field not on the form, a trigger
        // addError, or a duplicate rule) failed silently — the modal stayed open
        // with no record and no feedback, which read as a frozen/broken Create.
        // Surface it: keep the modal open so the user can correct, and toast the
        // platform's own reason. <lightning-messages> in the form shows the
        // field-level detail inline.
        this.isAiProcessing = false;
        const detail = event && event.detail ? event.detail : {};
        let message = detail.message || 'Could not create the work item. Please review the fields and try again.';
        const errors = detail.output && detail.output.errors ? detail.output.errors : [];
        const specific = errors.map((e) => e && e.message).filter(Boolean);
        if (specific.length > 0) {
            message = specific.join(' ');
        }
        this.showToast('Could not create work item', message, 'error');
    }

    // ... [Search Handlers & AI Handlers (handleFieldChange, handleAiEnhance, applyAiSuggestions, setFieldValue, dismissAiSuggestions)] ...
    
    handleFieldChange(event) {
        const fieldName = event.target.fieldName;
        const fieldValue = event.target.value;
    
        this.formFieldValues[fieldName] = fieldValue;
    
        if (fieldName === FIELDS.BRIEF_DESC) {
            this.createWorkItemTitle = fieldValue || "";
        } else if (fieldName === FIELDS.DETAILS) {
            this.createWorkItemDescription = fieldValue || "";
        }

        // Auto-enhance: debounce AI call when title has enough content
        if (this.AutoGenerateDescriptions && this.AiEnhancementEnabled
            && fieldName === FIELDS.BRIEF_DESC && !this._autoEnhanceTriggered) {
            clearTimeout(this._autoEnhanceTimer);
            const title = (fieldValue || '').trim();
            if (title.length >= 5) {
                this._autoEnhanceTimer = setTimeout(() => {
                    this._autoEnhanceTriggered = true;
                    this.handleAiEnhance();
                }, 2000);
            }
        }
    }

    // FIX: Removed unused event param
    async handleAiEnhance() {
        try {
            let titleValue = "";
            let descriptionValue = "";
    
            titleValue = this.formFieldValues[FIELDS.BRIEF_DESC] || "";
            descriptionValue = this.formFieldValues[FIELDS.DETAILS] || "";
    
            if (!titleValue || !descriptionValue) {
                const titleField = this.template.querySelector(
                    `lightning-input-field[field-name="${FIELDS.BRIEF_DESC}"]`
                );
                const descriptionField = this.template.querySelector(
                    `lightning-input-field[field-name="${FIELDS.DETAILS}"]`
                );
    
                if (titleField && !titleValue) {
                    const titleInput = titleField.querySelector("input, textarea");
                    titleValue = titleInput ? titleInput.value || "" : "";
                }
                if (descriptionField && !descriptionValue) {
                    const descInput = descriptionField.querySelector("input, textarea");
                    descriptionValue = descInput ? descInput.value || "" : "";
                }
            }
            
            if (!titleValue) titleValue = this.createWorkItemTitle || "";
            if (!descriptionValue) descriptionValue = this.createWorkItemDescription || "";

            this.createWorkItemTitle = titleValue;
            this.createWorkItemDescription = descriptionValue;

            if (!titleValue.trim() && !descriptionValue.trim()) {
                this.showToast("Input Required", "Please provide a title or description.", "warning");
                return;
            }

            if (this.isAiProcessing) return;

            this.isAiProcessing = true;
            this.aiSuggestions = null;

            const result = await Promise.race([
                getAiEnhancedWorkItemDetails({
                    currentTitle: this.createWorkItemTitle,
                    currentDescription: this.createWorkItemDescription,
                }),
                new Promise((_, reject) => setTimeout(() => reject(new Error("Request timeout")), 30000))
            ]);

            if (!result || typeof result !== "object" || (!result.title && !result.description)) {
                throw new Error("AI service returned empty/invalid suggestions");
            }

            this.aiSuggestions = result;
            this.showToast("Success", "AI suggestions generated successfully!", "success");

        } catch (error) {
            let errorMessage = "Could not retrieve AI suggestions.";
            if (error.body && error.body.message) errorMessage = error.body.message;
            this.showToast("AI Error", errorMessage, "error");
            console.error("AI Enhancement Error:", error);
        } finally {
            this.isAiProcessing = false;
        }
    }
    
    applyAiSuggestions() {
        try {
            if (!this.aiSuggestions) {
                this.showToast("Error", "No AI suggestions available.", "error");
                return;
            }
            
            if (this.aiSuggestions.title) {
                this.createWorkItemTitle = this.aiSuggestions.title;
                this.formFieldValues[FIELDS.BRIEF_DESC] = this.aiSuggestions.title;
            }
            if (this.aiSuggestions.description) {
                this.createWorkItemDescription = this.aiSuggestions.description;
                this.formFieldValues[FIELDS.DETAILS] = this.aiSuggestions.description;
            }
            if (this.aiSuggestions.estimatedDays && this.AiEstimation) {
                this.estimatedDaysValue = this.aiSuggestions.estimatedDays;
                this.formFieldValues[FIELDS.DEV_DAYS_SIZE] = this.aiSuggestions.estimatedDays;
            }
            
            // Re-render inputs to show values
             setTimeout(() => {
                this.template.querySelectorAll("lightning-input-field").forEach((field) => {
                    field.dispatchEvent(new CustomEvent("change", { bubbles: true }));
                });
            }, 100);
            
            this.aiSuggestions = null;
            this.showToast("Success", "AI suggestions applied.", "success");
        } catch (error) {
             this.showToast("Error", "Failed to apply AI suggestions.", "error");
        }
    }
    
    setFieldValue(fieldName, value) {
        if (!value) return;
        const inputField = this.template.querySelector(`lightning-input-field[field-name="${fieldName}"]`);
        if (inputField) {
            inputField.value = value;
        }
    }

    dismissAiSuggestions() { this.aiSuggestions = null; }
    
    handleSearchTermChange(event) { this.searchTerm = event.target.value; }

    // FIX: Added logging to empty catch blocks to satisfy linter
    async handleSearch() {
        if (this.searchTerm.length < 3) return;
        this.isSearching = true;
        const existingDependencyIds = [
            ...this.selectedWorkItem.isBlockedBy.map(d => d.id),
            ...this.selectedWorkItem.isBlocking.map(d => d.id)
        ];
        try {
            this.searchResults = await searchForPotentialBlockers({
                searchTerm: this.searchTerm,
                currentWorkItemId: this.selectedWorkItem.Id,
                existingDependencyIds: existingDependencyIds,
                workflowType: this.activeWorkflowType
            });
        } catch (error) { 
            console.error('Search error:', error);
        } finally { 
            this.isSearching = false; 
        }
    }

    async handleSelectBlockingWorkItem(event) {
        const blockingWorkItemId = event.currentTarget.dataset.blockingId;
        try {
            await createDependency({ blockedWorkItemId: this.selectedWorkItem.Id, blockingWorkItemId: blockingWorkItemId });
            this.closeModal();
            this.refreshWorkItems();
        } catch (error) { 
            console.error('Dependency create error:', error);
        }
    }

    async handleRemoveDependency(event) {
        const dependencyId = event.currentTarget.dataset.dependencyId;
        try {
            await removeDependency({ dependencyId: dependencyId });
            this.closeModal();
            this.refreshWorkItems();
        } catch (error) { 
            console.error('Dependency remove error:', error);
        }
    }

    // [Dependency Management & Search]
    handleManageDependenciesClick(event) {
        const workItemId = event.currentTarget.dataset.id;
        this.selectedWorkItem = this.enrichedWorkItems.find(t => t.uiId === workItemId);
        if (this.selectedWorkItem) {
            this.isModalOpen = true;
        }
    }

    // --- WORKFLOW TYPE TOGGLE ---
    get hasMultipleWorkflows() { return (this.workflowTypes || []).length > 1; }

    handleWorkflowTypeChange(event) {
        this.activeWorkflowType = event.currentTarget.dataset.type;
    }

    // --- SWIPE TRANSITION HANDLER (mobile) ---
    async handleSwipeTransition(event) {
        const { workItemId, targetStage } = event.detail;
        if (!workItemId || !targetStage) return;

        try {
            const requiredFields = await getRequiredFieldsForStage({ targetStage });
            if (requiredFields && requiredFields.length > 0) {
                // Stage requires additional fields — open the transition modal
                this.transitionWorkItemId = workItemId;
                this.transitionTargetStage = targetStage;
                this.transitionRequiredFields = requiredFields;
                this.showTransitionModal = true;
            } else {
                // Direct update — reuse existing update path
                const fields = {
                    Id: workItemId,
                    '%%%NAMESPACE_DOT%%%StageNamePk__c': targetStage
                };
                await updateRecord({ fields });
                this.showToast('Success', 'Work item moved to ' + targetStage + '.', 'success');
                this.refreshWorkItems();
            }
        } catch (error) {
            console.error('Swipe transition error:', error);
            const msg = error.body?.message || 'Failed to update work item.';
            this.showToast('Error', msg, 'error');
            this.refreshWorkItems();
        }
    }

    /**
     * Returns swipe metadata for a given work item stage.
     * Used by the template to pass transition data to deliverySwipeCard.
     */
    getSwipeDataForStage(stage) {
        const stageData = this._stageMap[stage];
        if (!stageData) return { forwardStageName: '', forwardStageValue: '', backtrackStageName: '', backtrackStageValue: '', isTerminal: false };

        const forwardTransitions = stageData.forwardTransitions || [];
        const backtrackTransitions = stageData.backtrackTransitions || [];
        const forwardTarget = forwardTransitions.length > 0 ? forwardTransitions[0] : '';
        const backtrackTarget = backtrackTransitions.length > 0 ? backtrackTransitions[0] : '';

        return {
            forwardStageName: forwardTarget ? (this._stageMap[forwardTarget]?.displayName || forwardTarget) : '',
            forwardStageValue: forwardTarget,
            backtrackStageName: backtrackTarget ? (this._stageMap[backtrackTarget]?.displayName || backtrackTarget) : '',
            backtrackStageValue: backtrackTarget,
            isTerminal: !!stageData.isTerminal
        };
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    // [Modal & Transition Handlers]
    closeTransitionModal() {
        this.showTransitionModal = false;
        this.transitionWorkItemId = null;
        this.transitionTargetStage = null;
        this.transitionRequiredFields = [];
    }

    // =====================================================================
    // FEATURE 1: Slide-out Detail Panel
    // =====================================================================

    get detailPanelClass() {
        return this.detailPanelVisible
            ? 'detail-panel detail-panel--open'
            : 'detail-panel';
    }

    get detailTitle() { return this.detailWorkItem?.BriefDescriptionTxt__c || this.detailWorkItem?.delivery__BriefDescriptionTxt__c || ''; }
    get detailDescription() { return toRichText(this.detailWorkItem?.DetailsTxt__c || this.detailWorkItem?.delivery__DetailsTxt__c) || 'No description provided.'; }
    get detailStage() { return this.detailWorkItem?.StageNamePk__c || this.detailWorkItem?.delivery__StageNamePk__c || ''; }
    get detailPriority() { return this.detailWorkItem?.PriorityPk__c || this.detailWorkItem?.delivery__PriorityPk__c || ''; }
    get detailOwner() { return this.detailWorkItem?.Owner?.Name || ''; }
    get detailName() { return this.detailWorkItem?.Name || ''; }
    get detailHasComments() { return this.detailComments.length > 0; }
    get detailHasFiles() { return this.detailFiles.length > 0; }
    get detailPriorityClass() {
        const p = (this.detailPriority || '').toLowerCase();
        return `priority-badge priority-${p}`;
    }
    get detailEpicName() { return this.detailWorkItem?.Epic__r?.Name || this.detailWorkItem?.delivery__Epic__r?.Name || ''; }
    get detailDeveloperName() { return this.detailWorkItem?.DeveloperLookup__r?.Name || this.detailWorkItem?.delivery__DeveloperLookup__r?.Name || ''; }
    get detailCreatedBy() { return this.detailWorkItem?.CreatedBy?.Name || this.detailWorkItem?.delivery__CreatedBy?.Name || ''; }
    get hasDetailEpic() { return !!this.detailEpicName; }
    get hasDetailDeveloper() { return !!this.detailDeveloperName; }
    get hasDetailCreatedBy() { return !!this.detailCreatedBy; }
    get isDetailLoaded() { return !this.isDetailLoading; }

    handleTitleClick(e) {
        e.stopPropagation();
        const id = e.currentTarget.dataset.id;
        if (id) {
            this.openDetailPanel(id);
        }
    }

    async openDetailPanel(workItemId) {
        this.showDetailPanel = true;
        this.isDetailLoading = true;
        this.detailWorkItem = null;
        this.detailComments = [];
        this.detailFiles = [];

        // Trigger CSS transition after DOM renders

        requestAnimationFrame(() => {
            this.detailPanelVisible = true;
        });

        try {
            const result = await getWorkItemDetail({ workItemId });
            this.detailWorkItem = result.workItem;
            this.detailComments = result.comments || [];
            this.detailFiles = result.files || [];
        } catch (error) {
            console.error('[DetailPanel] Load error:', error);
            this.showToast('Error', 'Failed to load work item details.', 'error');
        } finally {
            this.isDetailLoading = false;
        }
    }

    closeDetailPanel() {
        this.detailPanelVisible = false;
        // Wait for CSS transition to finish before removing from DOM

        setTimeout(() => {
            this.showDetailPanel = false;
        }, 300);
    }

    handleDetailBackdropClick() {
        this.closeDetailPanel();
    }

    handleDetailEdit() {
        const id = this.detailWorkItem?.Id;
        if (id) {
            this.closeDetailPanel();
            this[NavigationMixin.Navigate]({
                type: 'standard__recordPage',
                attributes: { recordId: id, objectApiName: '%%%NAMESPACE_DOT%%%WorkItem__c', actionName: 'edit' }
            });
        }
    }

    handleDetailView() {
        const id = this.detailWorkItem?.Id;
        if (id) {
            this.closeDetailPanel();
            this[NavigationMixin.Navigate]({
                type: 'standard__recordPage',
                attributes: { recordId: id, objectApiName: '%%%NAMESPACE_DOT%%%WorkItem__c', actionName: 'view' }
            });
        }
    }

    get detailFormattedComments() {
        return (this.detailComments || []).map(c => ({
            id: c.Id,
            body: toRichText(c.BodyTxt__c || c.delivery__BodyTxt__c || ''),
            author: c.AuthorTxt__c || c.delivery__AuthorTxt__c || 'Unknown',
            source: c.SourcePk__c || c.delivery__SourcePk__c || '',
            date: c.CreatedDate ? new Date(c.CreatedDate).toLocaleString() : ''
        }));
    }

    get detailFormattedFiles() {
        return (this.detailFiles || []).map(f => ({
            id: f.documentId,
            title: f.title || 'Untitled',
            extension: f.extension || '',
            size: f.fileSize ? this.formatFileSize(f.fileSize) : ''
        }));
    }

    formatFileSize(bytes) {
        if (bytes < 1024) return bytes + ' B';
        if (bytes < 1048576) return (bytes / 1024).toFixed(1) + ' KB';
        return (bytes / 1048576).toFixed(1) + ' MB';
    }

    // =====================================================================
    // FEATURE 2: Phase Accordion View
    // =====================================================================

    get isColumnsView() { return this.boardViewMode === 'columns'; }
    get isPhasesView() { return this.boardViewMode === 'phases'; }

    get columnsButtonClass() {
        return this.boardViewMode === 'columns' ? 'toolbar-button active' : 'toolbar-button';
    }
    get phasesButtonClass() {
        return this.boardViewMode === 'phases' ? 'toolbar-button active' : 'toolbar-button';
    }

    handleBoardViewModeChange(event) {
        this.boardViewMode = event.currentTarget.dataset.mode;
    }

    get phaseGroups() {
        if (!this.workflowConfig?.stages) return [];

        const enriched = this.filteredWorkItems || [];

        // Collect unique phases in order
        const phaseOrder = [];
        const phaseSet = new Set();
        for (const s of this.workflowConfig.stages) {
            if (s.phase && !phaseSet.has(s.phase)) {
                phaseSet.add(s.phase);
                phaseOrder.push(s.phase);
            }
        }

        return phaseOrder.map(phase => {
            const phaseStages = this.workflowConfig.stages.filter(s => s.phase === phase);
            const stageApiValues = phaseStages.map(s => s.apiValue);
            const phaseItems = enriched.filter(wi => stageApiValues.includes(wi.uiStage));
            const isCollapsed = !!this._collapsedPhases[phase];

            // Group items by their specific stage within the phase
            const stageSubgroups = phaseStages
                .map(s => ({
                    stage: s.apiValue,
                    displayName: s.displayName || s.apiValue,
                    dotStyle: `background-color: ${s.headerBgColor || '#e5e7eb'};`,
                    items: phaseItems.filter(wi => wi.uiStage === s.apiValue)
                }))
                .filter(sg => sg.items.length > 0);

            // Determine primary color from first stage in phase
            const primaryColor = phaseStages[0]?.headerBgColor || '#e5e7eb';

            return {
                phase,
                count: phaseItems.length,
                isCollapsed,
                isExpanded: !isCollapsed,
                chevronIcon: isCollapsed ? 'utility:chevronright' : 'utility:chevrondown',
                headerStyle: `border-left: 4px solid ${primaryColor};`,
                stageSubgroups,
                headerClass: `phase-accordion-header ${isCollapsed ? '' : 'phase-accordion-header--expanded'}`
            };
        });
    }

    handleTogglePhase(event) {
        const phase = event.currentTarget.dataset.phase;
        this._collapsedPhases = {
            ...this._collapsedPhases,
            [phase]: !this._collapsedPhases[phase]
        };
    }

    // =====================================================================
    // FEATURE 3: Quick-filter Pill Bar
    // =====================================================================

    get quickFilterPills() {
        const pills = [
            { key: 'all', label: 'All' },
            { key: 'myItems', label: 'My Items' },
            { key: 'attention', label: 'Needs Attention' },
            { key: 'highPriority', label: 'High Priority' },
            { key: 'recentlyUpdated', label: 'Recently Updated' }
        ];
        return pills.map(p => ({
            ...p,
            pillClass: p.key === this.activeQuickFilter
                ? 'quick-filter-pill quick-filter-pill--active'
                : 'quick-filter-pill'
        }));
    }

    handleQuickFilterClick(event) {
        this.activeQuickFilter = event.currentTarget.dataset.filter;
    }

    /**
     * Returns work items filtered by the active quick-filter pill.
     * This is used by both stageColumns (columns view) and phaseGroups (phases view).
     */
    get filteredWorkItems() {
        const enriched = this.enrichedWorkItems || [];
        if (this.activeQuickFilter === 'all') return enriched;

        const uid = (USER_ID || '').substring(0, 15);
        const now = Date.now();
        const fortyEightHoursMs = 48 * 60 * 60 * 1000;

        // Pre-compute attention stages from config
        const attentionStages = new Set(
            (this.workflowConfig?.stages || [])
                .filter(s => s.isAttentionState)
                .map(s => s.apiValue)
        );

        switch (this.activeQuickFilter) {
            case 'myItems':
                return enriched.filter(wi =>
                    (wi.uiOwnerId || '').substring(0, 15) === uid ||
                    (wi.uiDeveloperId || '').substring(0, 15) === uid
                );
            case 'attention':
                return enriched.filter(wi => attentionStages.has(wi.uiStage));
            case 'highPriority':
                return enriched.filter(wi => wi.isHighPriority);
            case 'recentlyUpdated': {
                return enriched.filter(wi => {
                    const lastMod = wi.LastModifiedDate || wi.delivery__LastModifiedDate;
                    if (!lastMod) return false;
                    return (now - new Date(lastMod).getTime()) <= fortyEightHoursMs;
                });
            }
            default:
                return enriched;
        }
    }

    // =====================================================================
    // FEATURE 4: Saved Board Filters
    // =====================================================================
    get hasSavedFilters() { return this.savedFilters.length > 0; }
    get savedFilterMenuItems() {
        return this.savedFilters.map(f => ({
            id: f.Id,
            label: filter.LabelTxt__c || filter.delivery__LabelTxt__c || '',
            isDefault: (filter.DefaultSetDateTime__c || filter.delivery__DefaultSetDateTime__c) != null,
            pillClass: (filter.DefaultSetDateTime__c || filter.delivery__DefaultSetDateTime__c) != null
                ? 'saved-filter-item saved-filter-item--default' : 'saved-filter-item'
        }));
    }
    async loadSavedFilters() {
        try {
            const filters = await getSavedFilters({ workflowType: this.activeWorkflowType });
            this.savedFilters = filters || [];
            const df = this.savedFilters.find(f => (f.DefaultSetDateTime__c || f.delivery__DefaultSetDateTime__c) != null);
            if (df) { this.applyFilterState(df.FilterJsonTxt__c || df.delivery__FilterJsonTxt__c); }
        } catch (error) { console.error('[DeliveryHubBoard] loadSavedFilters error:', error); }
    }
    handleToggleSavedFilterMenu() { this.showSavedFilterMenu = !this.showSavedFilterMenu; }
    handleCloseSavedFilterMenu() { this.showSavedFilterMenu = false; }
    handleLoadSavedFilter(event) {
        const fid = event.currentTarget.dataset.id;
        const filter = this.savedFilters.find(x => x.Id === fid);
        if (f) {
            this.applyFilterState(f.FilterJsonTxt__c || f.delivery__FilterJsonTxt__c);
            this.showToast('Filter Applied', 'Filter loaded.', 'success');
        }
        this.showSavedFilterMenu = false;
    }
    handleOpenSaveFilterModal() {
        this.showSaveFilterModal = true; this.saveFilterLabel = '';
        this.saveFilterIsDefault = false; this.editingFilterId = null; this.showSavedFilterMenu = false;
    }
    handleCloseSaveFilterModal() {
        this.showSaveFilterModal = false; this.saveFilterLabel = '';
        this.saveFilterIsDefault = false; this.editingFilterId = null;
    }
    handleSaveFilterLabelChange(event) { this.saveFilterLabel = event.target.value; }
    handleSaveFilterDefaultChange(event) { this.saveFilterIsDefault = event.target.checked; }
    async handleSaveFilter() {
        if (!this.saveFilterLabel || !this.saveFilterLabel.trim()) {
            this.showToast('Error', 'Please enter a filter name.', 'error'); return;
        }
        try {
            await saveBoardFilter({
                filterId: this.editingFilterId, label: this.saveFilterLabel.trim(),
                filterJson: JSON.stringify(this.captureFilterState()),
                isDefault: this.saveFilterIsDefault, workflowType: this.activeWorkflowType
            });
            this.showToast('Saved', 'Filter saved.', 'success');
            this.handleCloseSaveFilterModal(); this.loadSavedFilters();
        } catch (error) {
            this.showToast('Error', error.body?.message || 'Save failed.', 'error');
            console.error('[DeliveryHubBoard] saveBoardFilter error:', error);
        }
    }
    async handleDeleteSavedFilter(event) {
        event.stopPropagation();
        const filterId = event.currentTarget.dataset.id;
        try {
            await deleteSavedFilter({ filterId });
            this.showToast('Deleted', 'Filter removed.', 'success'); this.loadSavedFilters();
        } catch (error) {
            this.showToast('Error', error.body?.message || 'Delete failed.', 'error');
            console.error('[DeliveryHubBoard] deleteSavedFilter error:', error);
        }
    }
    handleOverwriteSavedFilter(event) {
        event.stopPropagation();
        const fid = event.currentTarget.dataset.id;
        const filter = this.savedFilters.find(x => x.Id === fid);
        if (f) {
            this.editingFilterId = f.Id;
            this.saveFilterLabel = filter.LabelTxt__c || filter.delivery__LabelTxt__c || '';
            this.saveFilterIsDefault = (filter.DefaultSetDateTime__c || filter.delivery__DefaultSetDateTime__c) != null;
            this.showSaveFilterModal = true; this.showSavedFilterMenu = false;
        }
    }
    captureFilterState() {
        return { persona: this.persona, overallFilter: this.overallFilter,
            intentionFilter: this.intentionFilter, showAllColumns: this.showAllColumns,
            myWorkOnly: this.myWorkOnly, displayMode: this.displayMode,
            sizeMode: this.sizeMode, showMode: this.showMode,
            boardViewMode: this.boardViewMode, activeQuickFilter: this.activeQuickFilter };
    }
    applyFilterState(jsonStr) { // eslint-disable-line complexity
        try {
            const state = JSON.parse(jsonStr);
            const fields = ['persona', 'overallFilter', 'intentionFilter', 'showAllColumns',
                'myWorkOnly', 'displayMode', 'sizeMode', 'showMode', 'boardViewMode', 'activeQuickFilter'];
            fields.forEach((key) => { if (key in state) { this[key] = state[key]; } });
        } catch (error) { console.error('[DeliveryHubBoard] applyFilterState error:', error); }
    }
}
