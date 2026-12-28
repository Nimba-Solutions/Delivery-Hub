/**
 * @name         Delivery Hub — deliveryProFormaTimeline
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Thin Salesforce shell that mounts the nimbus-gantt v10 template
 *               shell (window.NimbusGanttApp) against real WorkItem__c data.
 *               Loads two static resources:
 *                 - nimbusgantt     → window.NimbusGantt (core Gantt engine)
 *                 - nimbusganttapp  → window.NimbusGanttApp (v10 template shell)
 *               Fetches data via DeliveryGanttController.getProFormaTimelineData,
 *               passes tasks + onPatch + nav callbacks + cssUrl into the shell's
 *               mount. The shell owns all visual chrome (toolbar, sidebar, audit,
 *               HRS/WK strip, etc.) and writes back through the onPatch callback.
 *
 *               Historical note (2026-04-16): an earlier bundle
 *               (deliverytimeline.resource → window.DeliveryTimeline) wrapped
 *               NimbusGanttChart directly and bypassed the v10 template shell
 *               entirely — that's why the Salesforce Gantt rendered chromeless
 *               while cloudnimbusllc.com v10 had a full toolbar. That bundle
 *               and its static resource have been removed; nimbusganttapp is
 *               now the single mount entry point.
 *
 *               Two render modes are supported via the @api mode prop (set from
 *               the FlexiPage config):
 *                 - "embedded"   (default) — minimal chrome, inside the Delivery
 *                                Hub app Timeline tab. Shell renders a compact
 *                                toolbar with an "↗ Full Screen" button that
 *                                routes to the standalone app via NavigationMixin.
 *                 - "fullscreen"           — full v10 toolbar, sidebar, audit,
 *                                shown in the Delivery_Gantt_Standalone app
 *                                page (chromeless Lightning app). Shell renders
 *                                an "← Exit Full Screen" button that routes
 *                                back to the Delivery_Timeline tab.
 *               The shell owns ALL visual differences between modes; this LWC
 *               only handles the navigation events the shell emits.
 * @author Cloud Nimbus LLC
 */
import { LightningElement, api } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { loadScript } from 'lightning/platformResourceLoader';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { subscribe as empSubscribe, unsubscribe as empUnsubscribe, onError as empOnError } from 'lightning/empApi';
import NIMBUS_GANTT from '@salesforce/resourceUrl/nimbusgantt';
import NIMBUS_GANTT_APP from '@salesforce/resourceUrl/nimbusganttapp';
import CLOUDNIMBUS_CSS from '@salesforce/resourceUrl/cloudnimbustemplatecss';
import USER_ID from '@salesforce/user/Id';
import getProFormaTimelineData from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryGanttController.getProFormaTimelineData';
import getGanttDependencies from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryGanttController.getGanttDependencies';
import getTeamPool from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryGanttController.getTeamPool';
import updateWorkItemSortOrder from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryGanttController.updateWorkItemSortOrder';
import reorderWorkItemDense from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryGanttController.reorderWorkItemDense';
import updateWorkItemPriorityGroup from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryGanttController.updateWorkItemPriorityGroup';
import updateWorkItemParent from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryGanttController.updateWorkItemParent';
import createWorkItemDependency from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryGanttController.createWorkItemDependency';
import deleteWorkItemDependency from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryGanttController.deleteWorkItemDependency';
import updateWorkItemFields from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryGanttController.updateWorkItemFields';
import isBypassAuditPassEnabled from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryGanttController.isBypassAuditPassEnabled';
import commitGanttPatches from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryGanttController.commitGanttPatches';
import createTimelineItem from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryGanttController.createTimelineItem';
import getWorkflowConfig from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryWorkflowConfigService.getWorkflowConfig';
// NG 0.197.0+ Pacing subtab — DH is the forecast brain, NG renders. getPacing
// serializes DeliveryHoursAnalyticsController.getPortfolioPacing into NG's
// render-ready PacingData JSON; fed at mount via config.pacing.data so the
// in-gantt Pacing subtab shows DH's authoritative numbers, not NG's fallback.
import getPacing from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHoursAnalyticsController.getPacing';

// Tab DeveloperNames used by the fullscreen nav pair. Centralized here so the
// names are discoverable from a single search.
const EMBEDDED_TAB_API_NAME = 'Delivery_Timeline';
// Full_Bleed is the VF-wrapped chromeless tab (no SLDS header). The older
// Delivery_Gantt_Standalone is a FlexiPage with standard LEX chrome — that
// surface keeps the menu bar when navigated to, which is NOT the fullscreen
// UX. Always target Full_Bleed for the enter-fullscreen gesture.
const FULLSCREEN_TAB_API_NAME = 'Delivery_Gantt_Full_Bleed';

// Live updates channel — DeliveryWorkItemChange__e Platform Event.
// On `task_upsert` or `dependency_change` events the gantt schedules a
// debounced refetch via the existing `_scheduleRefetch` path (mirrors the
// chat LWC's refreshApex pattern; no separate per-row engine push).
// `stage_change` / `comment_*` values are owned by other LWCs and ignored.
const PE_CHANNEL = '/event/%%%NAMESPACE_DOT%%%DeliveryWorkItemChange__e';
// What a person may change on an item, as the detail panel and drags name it.
// 'Title' is capitalized because the library shows the key in its review list
// and keeps 'title' for the text on the bar, which may carry the guess mark.
const EDIT_KEYS = ['Title', 'stage', 'priority', 'estimatedHours', 'startDate', 'endDate'];
const DATE_KEYS = ['startDate', 'endDate'];
const GUESS_MARK = '≈ ';
const GANTT_REFRESH_CHANGE_TYPES = new Set(['task_upsert', 'dependency_change']);

export default class DeliveryProFormaTimeline extends NavigationMixin(LightningElement) {

    /**
     * Render mode — set from the FlexiPage config.
     * "embedded" (default) = Timeline tab inside Delivery Hub app, minimal chrome.
     * "fullscreen"         = Delivery_Gantt_Standalone tab in its own chromeless app.
     * The shell (window.NimbusGanttApp) reads this from the mount config and
     * renders the appropriate toolbar + the correct nav button (enter vs exit).
     */
    @api mode = 'embedded';

    /**
     * Outbound URL for NG's fullscreen button — set declaratively on the
     * Standalone FlexiPage (componentInstanceProperty fullscreenUrl). When set,
     * NG's shell renders a button that navigates to this URL on click. Left
     * unset on Delivery_Timeline (embedded) + VF Full_Bleed (/apex/) mounts.
     *
     * Value from FlexiPage is the unprefixed URL (/apex/DeliveryGanttStandalone);
     * subscriber orgs need the namespaced URL. The _mount() path applies the
     * runtime-resolved VF prefix before handing it to NG (CLAUDE.md VF-URL rule).
     */
    @api fullscreenUrl;

    /**
     * Whether NG's chrome (titlebar rows) is HIDDEN by default on mount.
     * Inverted name per LWC1503 — boolean @api props can't default to true.
     * Default false = chrome visible; set true on the Embedded FlexiPage to
     * surface a minimal-chrome view when SF already surrounds the component.
     * Forwarded as `chromeVisibleDefault: !chromeHiddenDefault` to NG 0.183+.
     */
    @api chromeHiddenDefault = false;

    /** Shows one project: this item and everything under it. Blank shows all work. */
    @api
    get projectId() { return this._projectId; }
    set projectId(value) {
        this._projectId = value || '';
        if (this._mounted) this._showChosen();
    }
    _projectId = '';
    _allTasks = []; // before the choice of project; _tasks is what is on screen
    _allLinks = [];

    _scriptLoaded = false;
    _mounted = false;
    _tasks = [];
    _dependencies = [];
    // NG 0.197.0+ authoritative PacingData (parsed from getPacing). Null until
    // _fetchPacingData resolves; null => NG draws its task-derived preview.
    _pacingData = null;
    _mountHandle = null;
    _refetchTimer = null;
    _viewportWriteTimer = null;
    _headerVisible = false;

    // Auto-Schedule modal state. Set by _openAutoScheduleModal; cleared by
    // handleAutoScheduleClose. Snapshots are passed to the child modal LWC
    // as @api props so the modal works on a stable view of the data.
    _showAutoScheduleModal = false;
    _autoScheduleTasksSnapshot = null;
    _autoScheduleDepsSnapshot = null;

    // 'loading' | 'ready' | 'empty' | 'error'. Drawn over the chart, never instead of it.
    loadState = 'loading';
    loadError = '';
    notice = null; // { title, lines }
    newItem = null; // the "Create here" form, while open
    newItemError = '';
    isCreating = false;
    _commitResults = null; // per-row results while a commit settles

    get isLoading() { return this.loadState === 'loading'; }
    get showsPicker() { return this.mode === 'embedded' && this.projectOptions.length > 1; }
    get fillClass() { return this.showsPicker ? 'timeline-fill timeline-fill_under' : 'timeline-fill'; }
    get projectOptions() {
        const parents = new Set(this._allTasks.map(t => t.parentWorkItemId));
        const projects = this._allTasks.filter(t => parents.has(t.id) && !t.parentWorkItemId)
            .map(t => ({ label: t.title || t.name, value: t.id }))
            .sort((a, b) => a.label.localeCompare(b.label));
        return [{ label: 'All work', value: '' }, ...projects];
    }

    handleProject(event) {
        this._projectId = event.detail.value;
        this._showChosen();
    }

    _showChosen() {
        this._takeTasks(this._allTasks);
        this._pushToNg();
    }

    // Keeps everything, and puts the chosen project on screen. One that is gone means all work again.
    _takeTasks(all) {
        this._allTasks = all || [];
        if (!this._allTasks.some(t => t.id === this._projectId)) this._projectId = '';
        const inside = new Set([this._projectId]);
        let before = 0;
        while (this._projectId && inside.size > before) {
            before = inside.size;
            this._allTasks.forEach(t => { if (inside.has(t.parentWorkItemId)) inside.add(t.id); });
        }
        this._tasks = this._projectId ? this._allTasks.filter(t => inside.has(t.id)) : this._allTasks;
        this._dependencies = this._mapDependenciesForNg(this._allLinks);
    }

    get isEmpty() { return this.loadState === 'empty'; }
    get isFailed() { return this.loadState === 'error'; }
    get hasGuesses() { return this.loadState === 'ready' && this._tasks.some(t => t.hasGuessedDates); }

    menuVisible = false;
    menuX = 0;
    menuY = 0;
    menuView = 'main';
    pickerFilter = '';
    _pickerMode = null; // 'add-successor' | 'add-predecessor' | 'remove-predecessor' | 'remove-successor'
    _menuTaskId = null;
    _menuTaskPriorityGroup = null;

    get menuStyle() {
        return `left:${this.menuX}px;top:${this.menuY}px;`;
    }
    get menuShowMain() { return this.menuView === 'main'; }
    get menuShowPriority() { return this.menuView === 'priority'; }
    get menuShowPicker() { return this.menuView === 'picker'; }

    get hasPredecessors() {
        return (this._dependencies || []).some(d => d.target === this._menuTaskId);
    }
    get hasSuccessors() {
        return (this._dependencies || []).some(d => d.source === this._menuTaskId);
    }

    get pickerHeading() {
        switch (this._pickerMode) {
            case 'add-successor': return 'Block which task?';
            case 'add-predecessor': return 'Blocked by which task?';
            case 'remove-predecessor': return 'Remove which predecessor?';
            case 'remove-successor': return 'Remove which successor?';
            default: return 'Select a task';
        }
    }

    get pickerOptions() {
        const filter = (this.pickerFilter || '').trim().toLowerCase();
        const all = this._tasks || [];
        const byId = new Map(all.map(t => [t.id, t]));
        const mode = this._pickerMode;
        const me = this._menuTaskId;
        let list = [];
        if (mode === 'add-successor' || mode === 'add-predecessor') {
            // Exclude self and any existing direct pairing in that direction.
            const existing = new Set();
            (this._dependencies || []).forEach(d => {
                if (mode === 'add-successor' && d.source === me) existing.add(d.target);
                if (mode === 'add-predecessor' && d.target === me) existing.add(d.source);
            });
            list = all.filter(t => t.id !== me && !existing.has(t.id)).map(t => ({
                id: t.id,
                label: `${t.name || t.id} — ${t.priorityGroup || 'proposed'}`,
            }));
        } else if (mode === 'remove-predecessor') {
            list = (this._dependencies || [])
                .filter(d => d.target === me)
                .map(d => {
                    const t = byId.get(d.source);
                    return { id: d.id, label: t ? `${t.name || t.id}` : d.source };
                });
        } else if (mode === 'remove-successor') {
            list = (this._dependencies || [])
                .filter(d => d.source === me)
                .map(d => {
                    const t = byId.get(d.target);
                    return { id: d.id, label: t ? `${t.name || t.id}` : d.target };
                });
        }
        if (filter) {
            list = list.filter(o => (o.label || '').toLowerCase().includes(filter));
        }
        return list;
    }

    get pickerEmpty() {
        return this.pickerOptions.length === 0;
    }

    connectedCallback() {
        // Fullscreen FlexiPage route renders a Salesforce-injected SLDS page-header
        // band (tab label + motif) above the FlexiPage region. That band can only
        // be suppressed by a document-head CSS rule (LWC shadow DOM can't reach
        // the parent chrome); inject it when mode === 'fullscreen' so the
        // FlexiPage route visually matches the VF Full_Bleed route.
        this._installFullscreenChromeHide();
        if (this.mode === 'fullscreen') {
            // These pages give the component no height to fill, so ask for the
            // window's (less Salesforce's own header on a Lightning tab).
            this.template.host.style.height = this._isInLightning ? 'calc(100vh - 110px)' : '100vh';
        }
        this._start();
    }

    async _start() {
        this.loadState = 'loading';
        try {
            // Load core first so window.NimbusGantt is available when the app shell
            // bundle runs. Locker Service may reject loadScript even when the
            // script actually executed — catch and continue.
            for (const script of [NIMBUS_GANTT, NIMBUS_GANTT_APP]) {
                try {
                    // eslint-disable-next-line no-await-in-loop
                    await loadScript(this, script);
                } catch (e) {
                    // eslint-disable-next-line no-console
                    console.warn('[DeliveryTimeline] script warning (may be Locker Service):', e && e.message);
                }
            }
            if (!window.NimbusGanttApp) {
                throw new Error('Part of the page could not be downloaded.');
            }
            // Macrotask so FlexiPage @api prop hydration (fullscreenUrl in
            // particular) is complete before the mount config snapshots it.
            await new Promise(resolve => setTimeout(resolve, 0));
            if (this.isConnected && !this._mounted) await this._loadAndMount();
        } catch (error) {
            // eslint-disable-next-line no-console
            console.error('[deliveryProFormaTimeline] load failed', error);
            this.loadError = this._reason(error);
            this.loadState = 'error';
        }
    }

    handleRetry() {
        this._start();
    }

    disconnectedCallback() {
        if (this._refetchTimer) {
            clearTimeout(this._refetchTimer);
            this._refetchTimer = null;
        }
        if (this._viewportWriteTimer) {
            clearTimeout(this._viewportWriteTimer);
            this._viewportWriteTimer = null;
        }
        if (this._empSubscription) {
            try { empUnsubscribe(this._empSubscription, () => {}); } catch (e) { /* best-effort */ }
            this._empSubscription = null;
        }
        if (this._mounted) {
            try {
                // Prefer the handle's destroy() if NG 0.183 exposes one; fall
                // back to the older container-based unmount API.
                if (this._mountHandle && typeof this._mountHandle.destroy === 'function') {
                    this._mountHandle.destroy();
                } else {
                    const container = this.refs.chart;
                    if (container && window.NimbusGanttApp) {
                        window.NimbusGanttApp.unmount(container);
                    }
                }
            } catch (e) { /* swallow */ }
            this._mounted = false;
            this._mountHandle = null;
        }
        this._uninstallCnEditBridge();
        this._uninstallFullscreenChromeHide();
    }

    _installFullscreenChromeHide() {
        // Default both embedded and fullscreen modes to chrome-hidden.
        // Maintainer spec: one Timeline tab, opens headerless by default.
        // A future toggle will let users reveal the SF page header.
        if (document.getElementById('dh-gantt-fs-chrome-hide')) return;
        const style = document.createElement('style');
        style.id = 'dh-gantt-fs-chrome-hide';
        // Real AppPage/FlexiPage chrome targets (confirmed via DevTools
        // on /lightning/n/Delivery_Gantt_Standalone): app_flexipage-header
        // custom element wrapping div.slds-page-header.header.flexipageHeader.
        // Earlier .forceAppHomePage selectors missed; kept for belt-and-
        // suspenders in case DOM shifts across LEX releases.
        style.textContent = [
            'app_flexipage-header,',
            '.flexipageHeader,',
            'div.slds-page-header.header.flexipageHeader,',
            '.forceAppHomePage section.slds-page-header,',
            '.appHomePage section.slds-page-header,',
            '[data-aura-class="forceAppHomePage"] section.slds-page-header,',
            '.forceHighlightsPanel { display: none !important; }'
        ].join(' ');
        document.head.appendChild(style);
    }

    _uninstallFullscreenChromeHide() {
        const s = document.getElementById('dh-gantt-fs-chrome-hide');
        if (s && s.parentNode) s.parentNode.removeChild(s);
    }

    // LEX closed-source (aura_prod.js) suppresses document-level contextmenu
    // for LWC hosts. Per-element listeners bound via the LWC template
    // (`oncontextmenu={handler}`) compile to elem.addEventListener and
    // bypass that document-proxy. Right-click on any NG-rendered child
    // bubbles up to .timeline-container, fires this handler, we call
    // handle.taskAt(x, y) for the hit-test (NG 0.185.32).
    handleCanvasContextMenu(e) {
        const handle = this._mountHandle;
        if (!handle || typeof handle.taskAt !== 'function') return;
        const task = handle.taskAt(e.clientX, e.clientY);
        if (!task) return;
        e.preventDefault();
        this._openContextMenu(task, e.clientX, e.clientY);
    }

    _openContextMenu(task, x, y) {
        const id = (task && task.id) || task;
        const full = (this._tasks || []).find(t => t.id === id) || task || {};
        this._menuTaskId = id;
        this._menuTaskPriorityGroup = full.priorityGroup || null;
        this.menuX = x;
        this.menuY = y;
        this.menuView = 'main';
        this.menuVisible = true;
    }

    _dismissMenu() {
        this.menuVisible = false;
        this.menuView = 'main';
        this._menuTaskId = null;
        this._menuTaskPriorityGroup = null;
        this._pickerMode = null;
        this.pickerFilter = '';
    }

    handleRootClick() {
        if (this.menuVisible) this._dismissMenu();
    }

    handleMenuClick(e) {
        // Prevent root-click from dismissing when clicking inside menu.
        e.stopPropagation();
    }

    async handleMenuAction(e) {
        const action = e.currentTarget.dataset.action;
        const taskId = this._menuTaskId;
        if (!taskId || !action) return;
        if (action === 'back') {
            this.menuView = 'main';
            this._pickerMode = null;
            this.pickerFilter = '';
            return;
        }
        if (action === 'change-priority') { this.menuView = 'priority'; return; }
        if (action === 'add-successor' || action === 'add-predecessor'
            || action === 'remove-predecessor' || action === 'remove-successor') {
            this._pickerMode = action;
            this.pickerFilter = '';
            this.menuView = 'picker';
            return;
        }

        if (action === 'copy-id') {
            try {
                await navigator.clipboard.writeText(taskId);
            } catch (err) {
                // eslint-disable-next-line no-console
                console.error('[DH ctx] clipboard.writeText failed', err);
            }
            this._dismissMenu();
            return;
        }

        if (action === 'move-top' || action === 'move-bottom') {
            const group = this._menuTaskPriorityGroup || 'proposed';
            const sortOrder = this._computeBucketEdgeSortOrder(group, action === 'move-top' ? 'top' : 'bottom');
            this._dismissMenu();
            await this._handlePatch({ id: taskId, sortOrder });
            this._scheduleRefetch();
            return;
        }

        if (action.startsWith('priority-')) {
            const newGroup = action.slice('priority-'.length);
            this._dismissMenu();
            await this._handlePatch({ id: taskId, priorityGroup: newGroup });
            this._scheduleRefetch();
            return;
        }
    }

    handlePickerFilter(e) {
        this.pickerFilter = e.target.value || '';
    }

    async handlePickerSelect(e) {
        const optId = e.currentTarget.dataset.optId;
        const mode = this._pickerMode;
        const taskId = this._menuTaskId;
        if (!optId || !mode || !taskId) { this._dismissMenu(); return; }
        try {
            if (mode === 'add-successor' || mode === 'add-predecessor') {
                const blocking = mode === 'add-successor' ? taskId : optId;
                const blocked = mode === 'add-successor' ? optId : taskId;
                const dto = await createWorkItemDependency({ blockingId: blocking, blockedId: blocked, depType: 'Blocks' });
                this._dependencies = [
                    ...this._dependencies,
                    ...this._mapDependenciesForNg([dto]),
                ];
                this._pushToNg();
            } else if (mode === 'remove-predecessor' || mode === 'remove-successor') {
                await deleteWorkItemDependency({ depId: optId });
                this._dependencies = (this._dependencies || []).filter(d => d.id !== optId);
                this._pushToNg();
            }
        } catch (err) {
            this._showError('Dependency action failed', err);
        } finally {
            this._dismissMenu();
        }
    }

    // The one way tasks and links reach the chart after it is mounted.
    _pushToNg() {
        if (this._mountHandle) {
            this._mountHandle.setData(this._tasksForNg(), this._dependencies);
        }
    }

    // Tasks as saved, with changes still waiting for "Review & commit" laid on
    // top. Without this a refresh moves staged bars back while they stay staged.
    _tasksForNg() {
        const mapped = this._mapTasksForNg(this._tasks);
        const byId = new Map(mapped.map(t => [t.id, t]));
        this._pendingEdits().forEach(p => {
            const task = byId.get(p.taskId);
            if (!task) return;
            if (p.kind === 'edit') {
                Object.assign(task, p.changes);
                if (DATE_KEYS.some(k => p.changes[k])) task.title = task.Title;
                return;
            }
            const { priorityGroup, sortOrder, parentId } = p.reorderPayload || {};
            if (priorityGroup !== undefined) task.priorityGroup = priorityGroup;
            if (sortOrder !== undefined) task.sortOrder = sortOrder;
            if (parentId !== undefined) Object.assign(task, { parentId, parentWorkItemId: parentId });
        });
        return mapped;
    }

    _pendingEdits() {
        return this._mountHandle ? this._mountHandle.getPendingEdits() : [];
    }

    // A parent's bar is drawn from the items under it; it has no dates of its own.
    _hasItemsUnder(taskId) {
        return this._tasks.some(t => t.parentWorkItemId === taskId);
    }

    _computeBucketEdgeSortOrder(group, edge) {
        const inBucket = (this._tasks || []).filter(t => (t.priorityGroup || 'proposed') === group);
        if (inBucket.length === 0) return 1000;
        const sorts = inBucket.map(t => Number(t.sortOrder) || 0);
        if (edge === 'top') return Math.min(...sorts) - 1000;
        return Math.max(...sorts) + 1000;
    }

    // Builds the host-contributed TitleBar buttons (NG 0.185.26+
    // titleBarButtons slot). DH contributes a Show/Hide Header toggle and
    // an Auto-Schedule button that opens deliveryGanttAutoScheduleModal.
    // Full Screen stays owned by NG via the existing fullscreen contract.
    _buildHostTitleBarButtons() {
        return [{
            id: 'dh-show-header',
            label: this._headerVisible ? 'Hide Header' : 'Show Header',
            pressed: this._headerVisible,
            onClick: () => this._toggleHeaderChrome(),
        }, {
            id: 'dh-auto-schedule',
            label: 'Auto-Schedule',
            onClick: () => this._openAutoScheduleModal(),
        }];
    }

    // ── Auto-Schedule modal wiring ──────────────────────────────────────────
    // The modal is a child LWC (deliveryGanttAutoScheduleModal) that:
    //   1. Collects scheduling direction (Stage 1)
    //   2. Calls window.NimbusGantt.computeSchedule + optional serialLevel/parallelLevel
    //   3. Renders a per-task delta checklist (Stage 2)
    //   4. On Apply, calls back into our dispatcher, which stages each change for
    //      "Review & commit", exactly like a drag.

    _openAutoScheduleModal() {
        this._autoScheduleTasksSnapshot = this._tasksForNg()
            .filter(t => !this._hasItemsUnder(t.id))
            .map(t => ({ ...t, name: t.title }));
        this._autoScheduleDepsSnapshot = this._dependencies || [];
        this._showAutoScheduleModal = true;
    }

    handleAutoScheduleClose() {
        this._showAutoScheduleModal = false;
        this._autoScheduleTasksSnapshot = null;
        this._autoScheduleDepsSnapshot = null;
    }

    handleAutoScheduleApplied(event) {
        this._announceApplied(event.detail.appliedCount);
    }

    _announceApplied(count) {
        const what = `${count} date change${count === 1 ? '' : 's'}`;
        this._succeed('Auto-Schedule', this._auditPassEnabled
            ? `${what} waiting. Nothing is saved until you press Review & commit.`
            : `${what} sent to be saved.`);
    }

    // Stages one change the way a drag does. Throws when it can't, so nothing
    // is ever announced as staged that isn't.
    autoScheduleDispatcher = ({ taskId, changes }) => {
        this._mountHandle.dispatch({ type: 'PATCH', patch: { id: taskId, ...changes } });
    }

    // The library's own Auto-Schedule hands its batch here only when changes are
    // saved as they are made; otherwise it stages them itself.
    _handleAutoSchedule(changes) {
        const moved = (changes || []).filter(c => !this._hasItemsUnder(c.id));
        moved.forEach(({ id, startDate, endDate }) => this.autoScheduleDispatcher({ taskId: id, changes: { startDate, endDate } }));
        if (moved.length > 0) this._announceApplied(moved.length);
    }

    /**
     * Fetches DH's authoritative pacing (getPacing serializes
     * getPortfolioPacing into NG's PacingData JSON) and caches the parsed
     * object on _pacingData. Graceful: on any failure we leave _pacingData
     * null so NG falls back to its task-derived preview — the board still
     * mounts. Uses NG 0.198's default granularity window (week) so the
     * authoritative buckets line up with NG's built-in default cut.
     */
    /**
     * Best-effort fetch of the org's team capacity pool via getTeamPool,
     * which resolves through DeliveryCapacityService (the single capacity
     * source: Developer Capacity records, else the Team Capacity Pool
     * setting, else one nameless default line — never empty). Stored on
     * this._teamPool for the mount's options.team. Resolves null only when
     * the call itself fails — NG then applies its own built-in fallback
     * pool, so a failed read can never break the timeline.
     */
    async _fetchTeamPool() {
        try {
            const pool = await getTeamPool();
            this._teamPool = Array.isArray(pool) && pool.length
                ? pool.map((m) => ({
                      name: m.name,
                      role: m.role,
                      hoursPerMonth: m.hoursPerMonth,
                      active: m.active !== false,
                  }))
                : null;
        } catch (e) {
            // eslint-disable-next-line no-console
            console.warn('[DeliveryTimeline] team pool fetch failed — NG fallback applies', e);
            this._teamPool = null;
        }
        return this._teamPool;
    }

    // Every stage of the workflow, so a move the rules allow is never missing
    // from the panel. If the read fails the panel offers what is on the chart.
    async _fetchStages() {
        try {
            const config = await getWorkflowConfig({ workflowTypeName: 'Software_Delivery' });
            this._workflowStages = config.stages.map(s => s.apiValue);
        } catch (e) {
            this._workflowStages = [];
        }
    }

    get _stages() {
        return [...new Set([...this._workflowStages, ...this._tasks.map(t => t.stage).filter(Boolean)])];
    }

    async _fetchPacingData() {
        try {
            const json = await getPacing({
                granularity: 'Week',
                periodsBack: 6,
                periodsForward: 6,
            });
            this._pacingData = json ? JSON.parse(json) : null;
        } catch (error) {
            // eslint-disable-next-line no-console
            console.warn('[deliveryProFormaTimeline] getPacing failed; NG pacing falls back to preview', error);
            this._pacingData = null;
        }
    }

    /**
     * NG 0.199.5 onPacingParamsChange({ bucket, range, customStart, customEnd }).
     * The user changed a Pacing parameter (bucket Week/Month/Quarter, range
     * preset, or custom window). NG previously fetched getPacing ONCE at mount
     * with Week granularity and never re-fetched, so switching the bucket to
     * Month/Quarter silently reverted to NG's task-derived preview. This recomputes
     * DH's authoritative PacingData at the new granularity and pushes it back via
     * handle.setPacingData so the bars keep showing DH's numbers.
     *
     * NG windows the displayed range CLIENT-SIDE (renderPacingView filters the
     * supplied buckets through rangeWindow()), so DH does NOT need to mirror the
     * range/custom window in the fetch — it only needs to supply ENOUGH buckets at
     * the chosen granularity for every preset (±6 spans, This-Qtr, YTD, Rest-of-yr,
     * All, Custom) to have data to slice from. We fetch a generous back 26 / forward
     * 52 buckets in the chosen granularity to cover the widest presets.
     *
     * Graceful: on any failure we leave the current _pacingData in place (no push),
     * so the view keeps whatever it last showed rather than blanking.
     */
    async _handlePacingParamsChange(params) {
        const bucket = (params && params.bucket) || 'week';
        const granularity = bucket === 'month' ? 'Month'
            : bucket === 'quarter' ? 'Quarter'
            : 'Week';
        try {
            const json = await getPacing({
                granularity,
                periodsBack: 26,
                periodsForward: 52,
            });
            const parsed = json ? JSON.parse(json) : null;
            if (!parsed) return; // keep current data — don't blank the view
            this._pacingData = parsed;
            if (this._mountHandle && typeof this._mountHandle.setPacingData === 'function') {
                this._mountHandle.setPacingData(parsed);
            }
        } catch (error) {
            // eslint-disable-next-line no-console
            console.warn('[deliveryProFormaTimeline] getPacing (params change) failed; keeping current pacing data', error);
        }
    }

    // Flips the SLDS page-header hide-CSS and re-pushes the TitleBar
    // buttons so NG updates the button label + pressed state in place.
    _toggleHeaderChrome() {
        if (document.getElementById('dh-gantt-fs-chrome-hide')) {
            this._uninstallFullscreenChromeHide();
            this._headerVisible = true;
        } else {
            this._installFullscreenChromeHide();
            this._headerVisible = false;
        }
        if (this._mountHandle && typeof this._mountHandle.setTitleBarButtons === 'function') {
            this._mountHandle.setTitleBarButtons(this._buildHostTitleBarButtons());
        }
    }

    // CLOUDNIMBUS_CSS resolves to `/resource/{ts}/cloudnimbustemplatecss` in a
    // non-namespaced scratch and `/resource/{ts}/delivery__cloudnimbustemplatecss`
    // in a subscriber org. Used to build the VF fullscreen URL so it resolves
    // correctly in both contexts (CLAUDE.md: never hardcode namespace in VF URL).
    _vfPrefix() {
        const m = /\/resource\/\d+\/([^/?]+?)__cloudnimbustemplatecss/.exec(CLOUDNIMBUS_CSS);
        return m ? `${m[1]}__` : '';
    }

    async _loadAndMount() {
        // Dependencies include completed-dependent tasks (showCompleted:true)
        // so dangling arrows don't disappear when the target task is hidden.
        // Bypass setting is read once at mount; an admin's change takes effect
        // on next page load. Pacing and team pool guard themselves: they
        // resolve to null on failure and never reject this batch.
        const [data, deps, bypass] = await Promise.all([
            getProFormaTimelineData({ showCompleted: false }),
            getGanttDependencies({ showCompleted: true }),
            isBypassAuditPassEnabled(),
            this._fetchPacingData(),
            this._fetchTeamPool(),
            this._fetchStages(),
        ]);
        this._allLinks = deps || [];
        this._takeTasks(data);
        this._auditPassEnabled = !bypass;
        // Give DOM a tick to render the container
        await new Promise(resolve => setTimeout(resolve, 0));
        if (!this.isConnected) return;
        this._subscribeToWorkItemChanges();
        this._mountOrSayEmpty();
    }

    _mountOrSayEmpty() {
        if (this._tasks.length > 0 && !this._mounted) this._mount();
        this.loadState = this._tasks.length > 0 ? 'ready' : 'empty';
    }

    // The server only sends 'Blocks' links, and a blocked item starts when its
    // blocker finishes: Finish-to-Start, the only type the scheduler gets.
    _mapDependenciesForNg(raw) {
        // NG's DependencyRenderer throws when a referenced task has no rendered
        // bar (missing dates or not in the tasks array). Filter defensively so
        // orphan or date-less dep rows never reach the renderer.
        const byId = new Map();
        (this._tasks || []).forEach(t => byId.set(t.id, t));
        const isRenderable = (taskId) => {
            const t = byId.get(taskId);
            return !!(t && t.startDate && t.endDate);
        };
        return (raw || [])
            .filter(d => d && d.source && d.target && isRenderable(d.source) && isRenderable(d.target))
            .map(d => ({
                id: d.id,
                source: d.source,
                target: d.target,
                type: 'FS',
            }));
    }

    _mount() {
        // By ref, not by class: the library replaces the element's class when it mounts.
        const container = this.refs.chart;
        const tasks = this._mapTasksForNg(this._tasks);

        const mountConfig = {
            mode: this.mode,
            tasks,
            // NG 0.185.34 shipped the defensive DependencyRenderer —
            // arrows draw between dated bars, missing endpoints skipped.
            dependencies: this._dependencies,
            // NG's own onTaskContextMenu callback never fires under LWS
            // (document captured inside the IIFE is sandboxed). DH installs
            // its own document-level contextmenu listener and calls
            // handle.taskAt(x, y) for the hit-test. See
            // _installContextMenuListener below.
            // Save-path routing is mode-conditional:
            //
            //   Embedded (Delivery_Timeline tab): NG emits legacy onPatch for
            //     date edits. A 12b6036a probe confirms one POST /aura
            //     fires per drag. _handlePatch → updateWorkItemDates works.
            //
            //   Fullscreen (Standalone FlexiPage + VF Full_Bleed): NG 0.183
            //     appears to emit ONLY onItemEdit (no legacy onPatch fallback).
            //     Removing onItemEdit at 12b6036a cut the save wire on both
            //     fullscreen surfaces (0 Apex fetches on drag). Restoring
            //     onItemEdit here for fullscreen only — inlined fully so NG's
            //     stub-detection heuristic (if that's what tripped earlier)
            //     can't misread a method-reference arrow as empty.
            // onPatch / onItemReorder are conditionally wired at the bottom of
            // this method — only when audit-pass is BYPASSED (drag = immediate
            // DML). When audit-pass is ON (default), the engine's batchMode
            // path buffers drags into pendingBuffer and we deliberately do
            // NOT wire these so there's zero chance the engine takes the
            // immediate-dispatch branch by mistake. See the
            // `if (!this._auditPassEnabled)` block below.
            // Hover tooltip is owned by nimbus-gantt's native TooltipManager
            // (0.193.0+) — it renders the work-item ID + sizing/actuals from the
            // estimatedHours/loggedHours fields _mapTasksForNg passes. No host
            // onTaskHover wiring so DH inherits the substrate tooltip uniformly.
            // NG 0.185.26 — generic TitleBar button slot. DH contributes a
            // Show/Hide Header toggle that reveals the SF page-header chrome
            // that the Timeline tab hides by default.
            titleBarButtons: this._buildHostTitleBarButtons(),
            onViewportChange: (state) => this._handleViewportChange(state),
            initialViewport: this._readInitialViewport(),
            // Dormant prop wiring — NG implements the handler in a future
            // release. When NG ships, fullscreen first-load lands on today
            // instead of dataset earliest date (scrollLeft:0). No-op on
            // current NG 0.185.0.1 (unknown prop, silently ignored).
            // Precedence (per NG-side spec): explicit initialViewport.scrollLeft
            // from localStorage wins over initialFocusDate — so returning
            // users keep their saved pan position, new users land on today.
            initialFocusDate: new Date().toISOString().slice(0, 10),
            // NG 0.185.4+ renders the task ID in DetailPanel as an <a target="_top">
            // with {id} replaced. Namespace-aware via _vfPrefix() so scratch gets
            // "/lightning/r/WorkItem__c/..." and subscriber gets
            // "/lightning/r/delivery__WorkItem__c/...". Library never navigates
            // itself — it just wraps the text; the browser handles the link.
            recordUrlTemplate: this._recordUrl('{id}'),
            chromeVisibleDefault: !this.chromeHiddenDefault,
            // NG 0.210.0 — pin the "Review & commit" pill to the VIEWPORT (not the
            // bottom of a tall board) so it's always reachable without scrolling.
            // Hit directly in use: on the embedded Timeline tab the pill sat
            // below the fold and was hard to get to. fixed:true keeps it on-screen.
            pendingPill: { fixed: true },
            features: {
                hoursColumn: true,
                budgetUsedColumn: true,
            },
            // NG 0.185.16 — vertical-dominant canvas bar drag (absY > absX × 1.5,
            // 12px threshold) emits onItemReorder. Horizontal drag still shifts
            // dates. Default ON for DH because sidebar drag-hit-testing has
            // known issues for distant rows (705 → 704 case) and bar-drag is
            // the reliable reprioritize gesture. Admin panel can still toggle.
            enableDragBarToReprioritize: true,
            // Drag-reparent ON — gates BOTH parent-change (drag onto another
            // work item) AND group-change (drag into a different priority-group
            // bucket header). Engine has them under one flag today; semantic
            // split into separate enableDragReparent vs enableDragGroupChange
            // is queued for nimbus-gantt repo. Until then, ON enables both —
            // the dominant user need is bucket-move (NOW / NEXT / PROPOSED),
            // which was unavailable while this defaulted to false.
            enableDragReparent: true,
            // DetailPanel fields. Every key must be one _mapTasksForNg emits, or the
            // panel shows a filled-in field as blank; and one EDIT_KEYS lists, or
            // it can't be saved. Details and acceptance criteria are rich text,
            // which this plain box would flatten: they are edited on the record.
            fieldSchema: [
                { key: 'Title', label: 'Title', type: 'text', placeholder: 'Short task description' },
                { key: 'stage', label: 'Stage', type: 'picklist', options: this._stages },
                { key: 'priority', label: 'Priority', type: 'picklist', options: ['Low','Medium','High'] },
                { key: 'estimatedHours', label: 'Estimated Hours', type: 'number', min: 0 },
                { key: 'startDate', label: 'Start Date', type: 'date' },
                { key: 'endDate', label: 'End Date', type: 'date' },
            ],
            // The library draws this plugin's dashed "future" shapes one row too
            // high, so items look as if they had a second bar with another item's dates.
            temporalAsymmetry: false,
            cssUrl: CLOUDNIMBUS_CSS,
            // Passed explicitly to avoid window-lookup races; the app shell
            // would otherwise reach for window.NimbusGantt at a point where
            // Locker Service proxies can still be settling.
            engine: window.NimbusGantt,
            // NG 0.189.x — zone-aware right-click context menu. Auto-installed
            // by IIFEApp; this block wires DH-side host callbacks per the
            // integration dispatch (docs/dispatch-context-menu-integration.md
            // in nimbus-gantt repo). Defaults render out of the box; we wire:
            //   - canvas-empty → onCreateTask (maintainer's "right-click empty
            //     space → new task" ask from 2026-04-30)
            //   - bar → onTaskAction('edit') opens the record page in same
            //     tab; we also override the bar menu via onContextMenu to
            //     ADD "Open in new tab" + "Chat about this"
            //   - date-header → scroll-here uses NG's scrollToDate
            //   - dependency → delete uses existing deleteWorkItemDependency
            // Agent (✦) items are deliberately not wired — no LLM endpoint
            // configured on DH side yet.
            contextMenu: {
                onContextMenu: (hit, pos) => this._customizeContextMenu(hit, pos),
                onCreateTask: (init, pos) => this._handleCtxCreateTask(init, pos),
                onTaskAction: (action, task, pos) => this._handleCtxTaskAction(action, task, pos),
                onDateAction: (action, date, pos) => this._handleCtxDateAction(action, date, pos),
                onDependencyAction: (action, depId, pos) => this._handleCtxDependencyAction(action, depId, pos),
            },
            // NG 0.197.0+ Pacing subtab config. `data` is DH's authoritative
            // PacingData (set below once getPacing resolves — see _pacingData).
            // `controls.dollars:false` hides the $ measure (hours-only clients;
            // the contract gates $ on this flag — dispatch-pacing-view-0195.md).
            // `defaults` left to NG's 0.198 built-in (week + span6) so we don't
            // fight the new default; saved-prefs precedence still wins per user.
            config: {
                pacing: {
                    data: this._pacingData || undefined,
                    // 6/11 de-clutter (maintainer feedback: the default Pacing view is "overwhelming /
                    // disorienting"): suppress the pill groups that add decisions without
                    // adding demo value, so row 2 collapses to just the Pace dial.
                    //   measure:false  — hours-only clients; a one-option Hours/$ group is noise
                    //   mode:false     — Per-period/Cumulative flattening confuses the ramp story
                    //   breakout:false — Cohort/Epic/Owner/Item restructures the whole chart +
                    //                    legend + drill-down on each toggle; off by default until
                    //                    a client asks (NG keeps full capability; this is config)
                    // Range/Bucket presets + the Series legend stay (the legend doubles as the
                    // color key). The remaining density (6-7 KPI cards, scope-banner alarm
                    // styling, actual-vs-greenlit color collision) is NG-substrate work, not
                    // host config — dispatched separately.
                    controls: { dollars: false, measure: false, mode: false, breakout: false },
                    // 0.271 — make Pacing drill-down rows clickable. NG fires onOpenItem
                    // with the WorkItem id; navigate to the record (same path the gantt
                    // bar/right-click menu uses). Without this the drill-down rows render
                    // but aren't clickable (NG only adds the pointer cursor + click
                    // handler when onOpenItem is wired) — maintainer flagged "can't click into
                    // any of the actual records" from the forecast drill-down.
                    onOpenItem: (taskId) => this._navigateRecord(taskId),
                },
            },
            // Bars, pacing drill-down rows and list-view titles all land here.
            onItemClick: (taskId) => this._handleItemClick(taskId),
            // NG 0.205/0.206 (B4): the org's team capacity pool as resolved
            // by DeliveryCapacityService (Developer Capacity records, else
            // the Team Capacity Pool setting, else one nameless default
            // line), so the Pace dial quotes the same capacity as every
            // other surface. Omitted (undefined) only if the read failed.
            team: this._teamPool || undefined,
            onAutoSchedule: ({ changes } = {}) => this._handleAutoSchedule(changes),
            // NG 0.199.5 Pacing onParamsChange. Fired when the user changes the
            // Pacing bucket (Week/Month/Quarter), range preset, or custom window.
            // We re-fetch DH's authoritative PacingData at the new granularity and
            // push it back via setPacingData — without this, switching to
            // Month/Quarter silently reverts to NG's task-derived preview (the
            // Week-only-revert bug). See _handlePacingParamsChange.
            onPacingParamsChange: (params) => this._handlePacingParamsChange(params),
        };

        // Audit-pass wiring: when DeliveryHubSettings__c.BypassAuditPassDateTime__c
        // is null (default, safe), buffer drag/reorder edits in nimbus-gantt's
        // pendingBuffer and let the operator review + Submit + commit in batch.
        // When the setting is set, drags DML immediately as before. The
        // setting is read once at mount; flipping it requires a refresh.
        if (this._auditPassEnabled) {
            mountConfig.batchMode = true;
            mountConfig.onAuditSubmit = (note) => this._commitStaged(note);
            // Edits are buffered before these are reached; only commitEdits()
            // calls them, once per row the person left ticked.
            mountConfig.onItemEdit = async (taskId) => this._settle(taskId, 'edit');
            mountConfig.onItemReorder = async (taskId) => this._settle(taskId, 'reorder');
        } else {
            // Audit pass bypassed: every change is saved as it is made.
            mountConfig.onPatch = (patch) => this._handlePatch(patch);
            mountConfig.onItemReorder = (taskId, payload) => this._handleItemReorder(taskId, payload);
            mountConfig.onItemReorderError = (taskId, error) => this._handleItemReorderError(taskId, error);
            // The library puts the bar back when this rejects.
            mountConfig.onItemEdit = (taskId, changes) => this._saveEdit(this._normalizeTaskId(taskId), changes);
            mountConfig.onItemEditError = (taskId, error) => this._showError('Failed to save change', error);
        }

        // Surface-aware fullscreen-button routing. Give NG's shell exactly one
        // signal per route so the button direction is unambiguous:
        //
        //   Embedded (Delivery_Timeline tab, mode=embedded, no @api fullscreenUrl)
        //     → onEnterFullscreen only: "↗ Full Screen" navigates to Standalone tab
        //   Standalone FlexiPage (mode=fullscreen, @api fullscreenUrl set by FlexiPage)
        //     → fullscreenUrl only: outbound button to VF Full_Bleed route
        //   VF Full_Bleed (/apex/, mode=fullscreen, no @api fullscreenUrl — LightningOut
        //                  mount doesn't set it)
        //     → onExitFullscreen only: "← Exit" back to embedded Delivery_Timeline tab
        //
        // The @api fullscreenUrl prop is the primary signal for Standalone
        // routing — set declaratively on the FlexiPage. onApexRoute is the
        // fallback discriminator for the fullscreen-mode-no-fullscreenUrl case
        // (VF Lightning Out mount).
        const pathname = (typeof window !== 'undefined' && window.location && typeof window.location.pathname === 'string')
            ? window.location.pathname : '';
        const onApexRoute = pathname.indexOf('/apex/') !== -1;
        // Standalone Aura app URL: /<ns>/<AppName>.app — renders at top level
        // outside /one/one.app, so we're the whole viewport. User entered here
        // via _handleEnterFullscreen navigation; NG's exit button must navigate
        // BACK, not call document.exitFullscreen() (browser isn't actually in
        // fullscreen mode — we just loaded a different URL).
        const onStandaloneAppRoute = /^\/[^/]+\/[^/]+\.app(\/|$|#)/.test(pathname)
            || /\.app$/.test(pathname);
        if (this.mode === 'embedded') {
            mountConfig.onEnterFullscreen = () => this._handleEnterFullscreen();
        } else if (this.fullscreenUrl) {
            // Apply namespace prefix to the FlexiPage-declared URL for
            // subscriber orgs (FlexiPage stores a static string; scratch
            // stores /apex/Name, subscriber needs /apex/delivery__Name).
            let url = this.fullscreenUrl;
            const prefix = this._vfPrefix();
            if (prefix && url.indexOf('/apex/') === 0 && url.indexOf('__') === -1) {
                url = url.replace('/apex/', `/apex/${prefix}`);
            }
            mountConfig.fullscreenUrl = url;
        } else if (onApexRoute || onStandaloneAppRoute) {
            // VF Full_Bleed mount (/apex/) OR standalone Aura app route (/c/...app)
            // — both top-level chromeless surfaces user entered via nav.
            // NG's toolbar button should fire our exit-nav callback.
            mountConfig.onExitFullscreen = () => this._handleExitFullscreen();
        } else {
            // Standalone FlexiPage without fullscreenUrl configured — fall
            // back to the Full_Bleed TAB URL (NOT /apex/ direct). Direct
            // /apex/ URLs routed through standard__webPage or NG's internal
            // window.location land in LEX's alohaPage wrapper which keeps
            // the menu bar; the tab URL renders chromeless because the VF
            // tab has showHeader=false + no standardStylesheets.
            mountConfig.fullscreenUrl = `/lightning/n/${this._vfPrefix()}${FULLSCREEN_TAB_API_NAME}`;
        }

        const mountSnapshot = {
            surface: (typeof window !== 'undefined' && window.location && window.location.pathname) || '',
            mode: mountConfig.mode,
            apiModeProp: this.mode,
            apiFullscreenUrlProp: this.fullscreenUrl,
            apiChromeHiddenDefaultProp: this.chromeHiddenDefault,
            resolvedFullscreenUrl: mountConfig.fullscreenUrl,
            hasOnEnter: !!mountConfig.onEnterFullscreen,
            hasOnExit: !!mountConfig.onExitFullscreen,
            hasOnPatch: !!mountConfig.onPatch,
            hasOnItemEdit: !!mountConfig.onItemEdit,
            hasOnItemReorder: !!mountConfig.onItemReorder,
            hasOnItemClick: !!mountConfig.onItemClick,
            hasOnViewportChange: !!mountConfig.onViewportChange,
            hasOnTaskHover: !!mountConfig.onTaskHover,
            hasOnAuditSubmit: !!mountConfig.onAuditSubmit,
            batchMode: mountConfig.batchMode === true,
            auditPassEnabled: this._auditPassEnabled === true,
            taskCount: mountConfig.tasks ? mountConfig.tasks.length : 0,
            chromeVisibleDefault: mountConfig.chromeVisibleDefault,
            features: mountConfig.features,
            initialViewport: mountConfig.initialViewport,
            initialFocusDate: mountConfig.initialFocusDate,
            recordUrlTemplate: mountConfig.recordUrlTemplate,
            mountedAt: new Date().toISOString(),
        };
        // Triple-publish so the probe has multiple reading paths that
        // don't all depend on the same LWS/Locker proxy behaving. Each
        // publish target gets its own try/catch — in LWS strict mode on
        // subscriber orgs (verified on client-prod 2026-04-19), globalThis
        // evaluates to undefined and throws "Cannot set properties of
        // undefined", which in a single-try block aborts the downstream
        // CustomEvent dispatch too. Individual try/catches prevent one
        // silent fail from cascading.
        try { window.__DH_MOUNT_STATE = mountSnapshot; } catch (e) { /* Locker/LWS proxy */ }
        try {
            if (typeof globalThis !== 'undefined' && globalThis) {
                globalThis.__DH_MOUNT_STATE = mountSnapshot;
            }
        } catch (e) { /* LWS strict — globalThis undefined */ }
        try {
            if (typeof document !== 'undefined' && document.body) {
                document.body.__DH_MOUNT_STATE = mountSnapshot;
            }
        } catch (e) { /* body attach blocked */ }
        try {
            document.dispatchEvent(new CustomEvent('dh:mount-ready', {
                detail: mountSnapshot,
                bubbles: true,
                composed: true,
            }));
        } catch (e) { /* dispatchEvent unavailable */ }
        // In full-screen mode the library makes itself as tall as the window. On a
        // Lightning tab there is less room than that, and the last rows were cut off.
        if (this._isInLightning) container.style.minHeight = '0';
        this._mountHandle = window.NimbusGanttApp.mount(container, mountConfig);
        // Triple-publish the mount handle for the same LWS reasons as
        // __cnEdit — DevTools can't see `window.*` writes in strict mode.
        try { window.__DH_HANDLE = this._mountHandle; } catch (e) { /* LWS proxy */ }
        try {
            if (typeof document !== 'undefined' && document.body) {
                document.body.__DH_HANDLE = this._mountHandle;
            }
        } catch (e) { /* body attach blocked */ }
        try {
            document.dispatchEvent(new CustomEvent('dh:handle-ready', {
                detail: this._mountHandle,
                bubbles: true,
                composed: true,
            }));
        } catch (e) { /* dispatchEvent unavailable */ }
        this._mounted = true;
        if (this.mode === 'embedded') {
            // The chart opens on its "Active" filter, which hides backlog items,
            // and this mode has no filter bar to say so or change it.
            this._mountHandle.dispatch({ type: 'SET_FILTER', id: 'all' });
        }
        // NG 0.197.0+ live push — if the handle exposes setPacingData and we
        // have authoritative data, push it (covers the case where the data
        // resolved after mount or config.pacing.data wasn't honored). Pure
        // additive; no-op when the method or data is absent. Never throws.
        try {
            if (this._pacingData && this._mountHandle
                && typeof this._mountHandle.setPacingData === 'function') {
                this._mountHandle.setPacingData(this._pacingData);
            }
        } catch (e) {
            // eslint-disable-next-line no-console
            console.warn('[deliveryProFormaTimeline] setPacingData push failed (preview retained)', e);
        }
        this._installCnEditBridge();
    }

    // On another person's change, refetch (debounced by _scheduleRefetch).
    _subscribeToWorkItemChanges() {
        if (this._empSubscription) return;
        empOnError((err) => {
            // eslint-disable-next-line no-console
            console.warn('[DeliveryTimeline] empApi error:', JSON.stringify(err));
        });
        empSubscribe(PE_CHANNEL, -1, (message) => {
            const payload = message && message.data && message.data.payload;
            if (!payload) {
                return;
            }
            // Namespace-aware key resolution — payloads expose unprefixed
            // or namespaced keys depending on context. Mirrors
            // deliveryWorkItemChat.js pattern.
            const changeType = payload.ChangeTypeTxt__c
                || payload[`${this._peNsPrefix()}ChangeTypeTxt__c`];
            if (!GANTT_REFRESH_CHANGE_TYPES.has(changeType)) {
                return;
            }
            this._scheduleRefetch();
        }).then((sub) => {
            this._empSubscription = sub;
        }).catch((err) => {
            // Live updates only; the full-screen pages may not have them.
            // eslint-disable-next-line no-console
            console.warn('[DeliveryTimeline] no live updates here:', err);
        });
    }

    _peNsPrefix() {
        if (this.__peNsPrefix !== undefined) {
            return this.__peNsPrefix;
        }
        const m = PE_CHANNEL.match(/\/event\/(.*?)DeliveryWorkItemChange__e/);
        this.__peNsPrefix = (m && m[1]) ? m[1] : '';
        return this.__peNsPrefix;
    }

    async _handlePatch(patch) {
        const { id, sortOrder, priorityGroup, parentId, ...changes } = patch;
        const ops = [];

        if (sortOrder !== undefined) {
            ops.push(updateWorkItemSortOrder({ workItemId: id, sortOrder }));
        }
        if (priorityGroup !== undefined) {
            ops.push(updateWorkItemPriorityGroup({ workItemId: id, priorityGroup }));
        }
        if ('parentId' in patch) {
            ops.push(updateWorkItemParent({ workItemId: id, parentId: parentId || '' }));
        }
        if (EDIT_KEYS.some(k => changes[k] !== undefined)) {
            ops.push(this._saveEdit(id, changes));
        }

        if (ops.length === 0) return;
        try {
            await Promise.all(ops);
            // No refetch — setTasks() rebuilds the whole gantt and causes
            // visual x-axis snap after every drop. NG's optimistic state
            // already reflects the patch; formula-field rollups refresh on
            // next page load.
        } catch (error) {
            this._showError('Failed to save change', error);
        }
    }

    // Saves one item's changes now. Rejects with the reason when it is refused.
    async _saveEdit(taskId, changes) {
        const kept = {};
        EDIT_KEYS.filter(k => changes[k] !== undefined).forEach(k => { kept[k] = changes[k]; });
        // A plain bar drag can arrive with no changes at all.
        if (Object.keys(kept).length === 0) return;
        const { results } = await this._send([{ taskId, kind: 'edit', changes: kept }], null);
        if (!results[0].ok) throw new Error(results[0].error);
    }

    _send(rows, note) {
        const patches = rows.map(({ taskId, kind, changes, reorderPayload }) => ({ taskId, kind, changes, reorderPayload }));
        return commitGanttPatches({ patchesJson: JSON.stringify(patches), commitNote: note });
    }

    // ── "Review & commit" ─────────────────────────────────────────────────
    // Only the library knows which rows the person unticked, and it tells
    // nobody: commitEdits() just leaves them out. So it runs twice. First every
    // row is turned down, which returns exactly the ticked ones, still staged.
    // Those are saved in one call. Then it runs again and each row settles by
    // its own result: saved rows leave the list, refused ones stay with their reason.
    async _commitStaged(note) {
        const handle = this._mountHandle;
        this.notice = null;
        try {
            this._commitResults = new Map();
            const { failed: ticked } = await handle.commitEdits({ continueOnError: true });
            ticked.forEach(p => { delete p.lastError; });

            const parentMoves = ticked.filter(p => p.kind === 'edit' && this._hasItemsUnder(p.taskId)
                && Object.keys(p.changes).every(k => DATE_KEYS.includes(k)));
            parentMoves.forEach(p => handle.removePendingPatch(p.taskId, p.kind));
            const rows = ticked.filter(p => !parentMoves.includes(p));

            const { results } = rows.length > 0 ? await this._send(rows, note || null) : { results: [] };
            this._commitResults = new Map(results.map(res => [`${res.taskId}::${res.kind}`, res]));
            await handle.commitEdits({ continueOnError: true });
            await this._refetchAfterPatch();
            return this._reportCommit(results, parentMoves.length);
        } catch (error) {
            this._showError('Nothing was saved', error);
            return { ok: false, msg: this._reason(error) };
        } finally {
            this._commitResults = null;
        }
    }

    _settle(taskId, kind) {
        const result = this._commitResults && this._commitResults.get(`${taskId}::${kind}`);
        if (!result) throw new Error('Not sent yet.');
        if (!result.ok) throw new Error(result.error);
    }

    // ok:true makes the library empty its list, so it is only for "nothing left".
    _reportCommit(results, parentCount) {
        const count = (rows) => new Set(rows.map(row => row.taskId)).size;
        const items = (n) => `${n} item${n === 1 ? '' : 's'}`;
        const refused = results.filter(res => !res.ok);
        const waiting = count(this._pendingEdits());
        const title = `${items(count(results.filter(res => res.ok)))} saved`;
        const lines = refused.map(res => {
            const task = this._tasks.find(t => t.id === res.taskId);
            return `Not saved: ${task ? task.title || task.name : res.taskId}. ${res.error}`;
        });
        if (parentCount > 0) {
            lines.push(`${items(parentCount)} put back: a parent's dates come from the items under it. Move those instead.`);
        }
        if (waiting > 0) lines.push(`${items(waiting)} still waiting for Review & commit.`);
        if (lines.length > 0) this.notice = { title, lines };
        else this._succeed(title, 'Everything you changed is saved.');
        return { ok: waiting === 0, msg: [title, ...lines].join(' ') };
    }

    /**
     * NG 0.183.1 onItemReorder(taskId, { newIndex, newParentId?, newPriorityGroup? }).
     * Payload object — the optional fields fire only when the drag gesture
     * crossed a boundary:
     *   - newParentId: re-parent within the same priority group
     *   - newPriorityGroup: drag across priority lanes (NOW ↔ NEXT ↔ PLANNED)
     * Asymmetric reprioritize ("NEXT → NOW works, NOW → NEXT doesn't") on
     * client-prod traced to this handler ignoring newPriorityGroup — sort updated
     * on both but lane only changed visually; on refresh items snapped back.
     */
    async _handleItemReorder(arg1, payload) {
        const taskId = this._normalizeTaskId(arg1);
        const p = payload || {};
        if (!taskId) { throw new Error('[DH] onItemReorder missing taskId'); }
        const { newIndex, newParentId, newPriorityGroup, startDate, endDate, position, beforeTaskId, afterTaskId } = p;
        // If NG smuggled date info through the reorder callback (happens when
        // the template framework misclassifies a horizontal canvas drag as a
        // row reorder), route to the date-edit Apex instead of corrupting
        // sortOrder. Confirmed client-prod 2026-04-19: users reported "won't let
        // me move it" when dragging bars horizontally.
        if (startDate || endDate) {
            await this._saveEdit(taskId, { startDate: startDate || undefined, endDate: endDate || undefined });
            // No refetch — setTasks() rebuilds the whole gantt and causes
            // visual x-axis snap. NG's optimistic state already reflects
            // the new dates.
            return;
        }
        const ops = [];
        // NG 0.185.35+ emits position/beforeTaskId/afterTaskId for dense 1..N
        // server-side renumber. When present, skip the legacy sparse-sort write
        // and call reorderWorkItemDense instead — the server deterministically
        // splices the task and rewrites the whole bucket to contiguous integers,
        // so no more -964/-481 drift. Legacy (pre-0.185.35) NG bundles still
        // fall through to updateWorkItemSortOrder via the else branch.
        // newPriorityGroup still writes separately if NG also sent it (bucket
        // change + drop in one gesture).
        const hasDensePayload = position && newPriorityGroup;
        if (hasDensePayload) {
            // Apply bucket change first so reorderWorkItemDense sees the task
            // in its target bucket when it queries.
            ops.push(updateWorkItemPriorityGroup({ workItemId: taskId, priorityGroup: newPriorityGroup })
                .then(() => reorderWorkItemDense({
                    workItemId: taskId,
                    position,
                    beforeTaskId: beforeTaskId || null,
                    afterTaskId: afterTaskId || null,
                    priorityGroup: newPriorityGroup,
                })));
        } else if (position) {
            // Same-bucket dense reorder — no priorityGroup change. Derive from
            // the task's current bucket on the server.
            const currentGroup = this._tasks.find((t) => t.id === taskId)?.priorityGroup;
            if (currentGroup) {
                ops.push(reorderWorkItemDense({
                    workItemId: taskId,
                    position,
                    beforeTaskId: beforeTaskId || null,
                    afterTaskId: afterTaskId || null,
                    priorityGroup: currentGroup,
                }));
            } else {
                // Defensive fallback: no bucket known, punt to legacy sparse write.
                if (Number.isFinite(Number(newIndex))) {
                    ops.push(updateWorkItemSortOrder({ workItemId: taskId, sortOrder: Number(newIndex) }));
                }
            }
        } else {
            // LEGACY PATH (pre-0.185.35 NG bundle): sparse midpoint write.
            // Number(undefined) is NaN, NaN || 0 is 0 — so the prior code
            // silently zeroed sortOrder on every reorder with no newIndex. Only
            // call the sort-order API when we have a real numeric index.
            if (newIndex !== undefined && newIndex !== null && Number.isFinite(Number(newIndex))) {
                ops.push(updateWorkItemSortOrder({ workItemId: taskId, sortOrder: Number(newIndex) }));
            }
            if (newParentId !== undefined) {
                ops.push(updateWorkItemParent({ workItemId: taskId, parentId: newParentId || '' }));
            }
            if (newPriorityGroup !== undefined && newPriorityGroup !== null) {
                ops.push(updateWorkItemPriorityGroup({ workItemId: taskId, priorityGroup: newPriorityGroup }));
            }
        }
        if (ops.length === 0) {
            // eslint-disable-next-line no-console
            console.warn('[DH onItemReorder] empty payload — skipping Apex calls to avoid corrupting sortOrder');
            return;
        }
        await Promise.all(ops);
        // No refetch — setTasks() rebuilds the whole gantt and causes
        // visual x-axis snap after every drop. NG's optimistic state
        // already reflects the reorder; Apex collision-nudges show up
        // on next page load.
    }

    _handleItemReorderError(taskId, error) {
        this._showError('Failed to save reorder', error);
    }

    // Full screen: the click has just opened the library's detail panel, which
    // has its own link to the record, so stay. Elsewhere there is no panel.
    _handleItemClick(arg1) {
        const taskId = this._normalizeTaskId(arg1);
        const container = this.refs.chart;
        if (!taskId || container.querySelector(`[data-slot="DetailPanel"][data-task-id="${taskId}"]`)) return;
        this._navigateRecord(taskId);
    }

    // Hover tooltip is owned by nimbus-gantt's native TooltipManager (0.193.0+),
    // which renders the work-item ID + sizing/actuals (estimate / logged / used%)
    // from the estimatedHours/loggedHours fields _mapTasksForNg passes. DH no
    // longer renders its own tooltip — the onTaskHover wiring + custom div were
    // removed so the hover experience is inherited uniformly from the NG substrate.
    // (Pending one live check: confirm NG's DOM-append tooltip renders under LWS.)

    // ── Context-menu host callbacks (NG 0.189.x) ──────────────────────────
    //
    // Default-menu items render out of the box; these hooks make them DO
    // things. Order in defaultMenu (per NG dispatch):
    //   bar         → edit / reparent / change-bucket / mark-complete / delete
    //   row-label   → same as bar (minus reparent menu)
    //   date-header → scroll-here / zoom-to / add-milestone
    //   canvas-empty→ create-here
    //   bucket-header → add-task-to-bucket / collapse / expand
    //   dependency  → change-type-* / delete

    /**
     * Customize the default menu per zone. A link only offers removal: the
     * library's "change type" choices have nothing behind them here. A bar gets
     * its own list, which replaces the library's. Everything else keeps the
     * library's menu.
     */
    _customizeContextMenu(hit, _pos) {
        if (hit.zone === 'dependency') {
            return [{ id: 'delete', label: 'Remove this link', icon: '×', onClick: () => this._handleCtxDependencyAction('delete', hit.depId, _pos) }];
        }
        if (hit.zone !== 'bar') {
            // For all other zones, return undefined → NG renders its
            // default menu and our onTaskAction / onCreateTask / etc.
            // callbacks fire on selection.
            return undefined;
        }
        const t = hit.task;
        const recordUrl = this._recordUrl(t.id);
        return [
            { id: 'open-record', label: 'Open record', icon: '↗', onClick: () => window.open(recordUrl, '_blank') },
            { id: 'open-here', label: 'Open record (this tab)', onClick: () => this._navigateRecord(t.id) },
            { id: 'div0', label: '', divider: true },
            { id: 'edit', label: 'Edit details…', icon: '✎', onClick: () => this._handleCtxTaskAction('edit', t, _pos) },
            { id: 'mark-complete', label: 'Mark complete', icon: '✓', onClick: () => this._handleCtxTaskAction('mark-complete', t, _pos) },
            { id: 'div1', label: '', divider: true },
            { id: 'chat', label: 'Chat about this', icon: '💬', onClick: () => this._dispatchChatRequest(t.id) },
            { id: 'div2', label: '', divider: true },
            { id: 'soft-delete', label: 'Deactivate (remove from gantt)', icon: '×', onClick: () => this._handleCtxTaskAction('soft-delete', t, _pos) },
        ];
    }

    /**
     * "Create here" on an empty spot, a group header or below the rows. Opens a
     * small form in place. Salesforce's New page can't be prefilled safely: in a
     * namespaced org it needs prefixed field names, and a prefilled date-time
     * makes it refuse to open.
     */
    _handleCtxCreateTask(init, _pos) {
        // On a group header the library sends the group's own id as the parent.
        const parent = this._tasks.find(t => t.id === init.parentId);
        this.newItemError = '';
        this.newItem = {
            title: '',
            hours: null,
            startDate: init.startDate,
            endDate: init.endDate,
            priorityGroup: init.bucket || null,
            parentId: parent ? parent.id : null,
            under: parent ? `Goes under "${parent.title || parent.name}".` : '',
        };
    }

    handleCreateFirst() {
        const day = (n) => new Date(Date.now() + n * 86400000).toISOString().slice(0, 10);
        this._handleCtxCreateTask({ startDate: day(0), endDate: day(5) });
    }

    handleNewItemChange(e) {
        this.newItem = { ...this.newItem, [e.target.name]: e.target.value };
    }

    handleNewItemCancel() {
        this.newItem = null;
    }

    async handleNewItemSave() {
        const { title, hours, startDate, endDate, priorityGroup, parentId } = this.newItem;
        this.isCreating = true;
        this.newItemError = '';
        try {
            await createTimelineItem({
                title, startDate, endDate,
                hours: hours === null || hours === '' ? null : Number(hours),
                placement: { priorityGroup, parentId },
            });
            this.newItem = null;
            await this._refetchAfterPatch();
            // New items start in Backlog, which the "Active" filter hides.
            this._mountHandle?.dispatch({ type: 'SET_FILTER', id: 'all' });
            this._succeed('Work item added', `"${title}" is on the timeline, in Backlog.`);
        } catch (error) {
            this.newItemError = this._reason(error);
        } finally {
            this.isCreating = false;
        }
    }

    /**
     * Bar / row-label menu items routed here by NG. 'reparent' and
     * 'change-bucket' are no-ops at the host — NG handles them via its
     * own gestures (drag-reparent, drag-into-bucket-header). The host
     * doesn't need to surface a picker.
     */
    _handleCtxTaskAction(action, task, _pos) {
        if (action === 'edit') {
            this._navigateRecord(task.id, 'edit');
        } else if (action === 'mark-complete') {
            this._setStageThenRefetch(task.id, 'Done');
        } else if (action === 'soft-delete' || action === 'delete') {
            // 'delete' is the default item label; we treat it as soft-delete
            // (clear ActivatedDateTime__c) to keep the row in the org but
            // off the gantt. Real hard-delete would need an Apex method
            // and a confirm modal — out of scope for this PR.
            this._setActivatedThenRefetch(task.id, null);
        }
        // 'reparent' / 'change-bucket' fall through — NG handles via drag.
    }

    /**
     * Date-header menu items routed here. 'scroll-here' uses NG's own
     * scrollToDate API; the others (zoom-to, add-milestone) are surfaced by
     * NG's defaults but we no-op them today (no DH milestone object,
     * zoom-to is already covered by the chrome's zoom selector).
     */
    _handleCtxDateAction(action, date, _pos) {
        if (action === 'scroll-here' && this._mountHandle && typeof this._mountHandle.scrollToDate === 'function') {
            this._mountHandle.scrollToDate(date);
        }
        // Others ignored deliberately.
    }

    /**
     * Dependency-arrow menu items routed here. 'delete' calls existing
     * Apex with optimistic local update + setData (per NG 0.191.0
     * cascade brief — avoids the full refetch round-trip).
     *
     * 'change-type-*' (FS/SS/FF/SF from NG's auto-installed
     * ContextMenuPlugin) intentionally deferred: DH's TypePk__c picklist
     * is semantic (Blocks / Relates To / Clones), not scheduler-style.
     * Wiring change-type without first deciding the DH dep model would
     * either silently mis-translate or surface confusing errors.
     */
    _handleCtxDependencyAction(action, depId, _pos) {
        if (action === 'delete' && depId) {
            // Snapshot for revert-on-failure.
            const previousDeps = this._dependencies;
            this._dependencies = (previousDeps || []).filter(d => d.id !== depId);
            this._pushToNg();
            deleteWorkItemDependency({ depId })
                .catch((err) => {
                    // Revert local state if Apex rejected.
                    this._dependencies = previousDeps;
                    this._pushToNg();
                    this._showError('Could not delete dependency', err);
                });
        }
        // change-type-* deferred — see method docstring.
    }

    _navigateRecord(taskId, actionName = 'view') {
        if (!taskId) return;
        // Outside the Lightning app nothing answers NavigationMixin, and leaving
        // the page would throw away changes that are still staged.
        if (!this._isInLightning || this._pendingEdits().length > 0) {
            window.open(this._recordUrl(taskId, actionName), '_blank');
            return;
        }
        this[NavigationMixin.Navigate]({
            type: 'standard__recordPage',
            attributes: { recordId: taskId, objectApiName: `${this._vfPrefix()}WorkItem__c`, actionName },
        });
    }

    get _isInLightning() {
        return window.location.pathname.indexOf('/lightning/') === 0;
    }

    _recordUrl(taskId, actionName = 'view') {
        return this._lightningUrl(`/lightning/r/${this._vfPrefix()}WorkItem__c/${taskId}/${actionName}`);
    }

    // A Visualforce host has no /lightning path, so go to the org's Lightning
    // host: drop the namespace (the last "--" part) and swap the domain.
    _lightningUrl(path) {
        const { hostname, protocol } = window.location;
        if (hostname.indexOf('.vf.force.com') === -1) return path;
        const host = hostname.replace(/--[^.-]+\./, '.').replace('.vf.force.com', '.lightning.force.com');
        return `${protocol}//${host}${path}`;
    }

    _setStageThenRefetch(taskId, newStage) {
        updateWorkItemFields({ workItemId: taskId, fields: { StageNamePk__c: newStage } })
            .then(() => this._scheduleRefetch())
            .catch((err) => this._showError('Could not update stage', err));
    }

    _setActivatedThenRefetch(taskId, value) {
        updateWorkItemFields({ workItemId: taskId, fields: { ActivatedDateTime__c: value } })
            .then(() => this._scheduleRefetch())
            .catch((err) => this._showError('Could not deactivate', err));
    }

    /**
     * Fire a custom DOM event the host page can listen for to mount its own
     * chat panel scoped to the work item. Page wiring is host-side
     * (FlexiPage component listens for 'dh:chat-request' and surfaces the
     * appropriate UI). For now this is a no-op-when-not-listened pattern.
     */
    _dispatchChatRequest(taskId) {
        try {
            this.dispatchEvent(new CustomEvent('chatrequest', {
                detail: { workItemId: taskId },
                bubbles: true,
                composed: true,
            }));
        } catch (e) { /* dispatchEvent unavailable */ }
    }

    /**
     * NG 0.183 API is documented as (taskId, ...) but signature drift has
     * been observed (onItemReorder shipped with a payload object, not bare
     * newIndex). Normalize arg 1 to a string id: accept either a string id
     * or a task object with .id.
     */
    _normalizeTaskId(arg) {
        if (!arg) return null;
        if (typeof arg === 'string') return arg;
        if (typeof arg === 'object' && arg.id) return String(arg.id);
        return null;
    }

    _mapTasksForNg(rawTasks) {
        return (rawTasks || []).map(r => {
            const estimated = Number(r.estimatedHours) || 0;
            const logged = Number(r.loggedHours) || 0;
            // DM-3: per-row column value. Guard against div-by-zero; 0-estimate
            // items show 0% even when hours are logged (matches v9 behavior).
            const budgetUsedPercent = estimated > 0
                ? Math.round((logged / estimated) * 1000) / 10
                : 0;
            return {
                id: r.id,
                title: (r.hasGuessedDates ? GUESS_MARK : '') + (r.title || r.name),
                Title: r.title || '',
                priorityGroup: r.priorityGroup || 'follow-on',
                stage: r.stage || '',
                priority: r.priority || 'Medium',
                startDate: r.startDate || null,
                endDate: r.endDate || null,
                // Nullable (not ||0) so NG's tooltip hides the sizing block for
                // unsized items instead of showing a misleading "0h". budgetUsedPercent
                // above still uses the coerced locals.
                estimatedHours: estimated > 0 ? estimated : null,
                loggedHours: estimated > 0 ? logged : null,
                budgetUsedPercent,
                developerName: r.developerName || '',
                entityName: r.entityName || '',
                // NG's TaskData spec uses `parentId`. Prior code emitted
                // `parentWorkItemId` (mirroring the Apex field name), which
                // NG silently ignored — tasks with parents always appeared
                // root-level, so drag-to-parent saved to DB but never
                // rendered as nested. Use NG's name. Keep parentWorkItemId
                // alias too in case a plugin still reads the old key.
                parentId: r.parentWorkItemId || null,
                parentWorkItemId: r.parentWorkItemId || null,
                sortOrder: Number(r.sortOrder) || 0,
                isInactive: !!r.isInactive,
            };
        });
    }

    /**
     * IM-7 viewport persistence. Per-mode key so Embedded and Standalone
     * don't clobber each other. localStorage is per-browser (not cross-device);
     * acceptable tradeoff vs. a UserPreference__c sObject. Try/catch guards
     * Locker Service / private-mode restrictions.
     */
    get _viewportStorageKey() {
        return `dh.gantt.viewport.v3.${this.mode || 'embedded'}`;
    }

    _readInitialViewport() {
        try {
            const raw = window.localStorage.getItem(this._viewportStorageKey);
            if (!raw) return undefined;
            const parsed = JSON.parse(raw);
            if (!parsed || typeof parsed !== 'object') return undefined;
            // TTL-bounded pan memory: within 10 min of the last persist, restore
            // the user's scroll so tab-flip feels sticky. Past that, drop it and
            // fall through to initialFocusDate today-landing. This kills the
            // self-reinforcing trap where every load anchored to an old pan
            // (scrollLeft:388 pointed at "today when it was written" — once
            // today moves on or the dataset shifts, that pixel is no longer
            // today, and today-landing silently breaks).
            const age = Date.now() - Number(parsed.savedAt || 0);
            if (!Number.isFinite(age) || age < 0 || age > 600000) return undefined;
            if (!parsed.state || typeof parsed.state !== 'object') return undefined;
            return parsed.state;
        } catch (e) { /* storage unavailable — first mount, fall through */ }
        return undefined;
    }

    _handleViewportChange(state) {
        if (this._viewportWriteTimer) clearTimeout(this._viewportWriteTimer);
        this._viewportWriteTimer = setTimeout(() => {
            this._viewportWriteTimer = null;
            try {
                const payload = { state, savedAt: Date.now() };
                window.localStorage.setItem(this._viewportStorageKey, JSON.stringify(payload));
            } catch (e) { /* storage full / disabled — swallow */ }
        }, 500);
    }

    /**
     * Debounced post-save re-fetch. After a successful write, pull fresh
     * WorkItem__c data so rollups/formula fields (TotalLoggedHoursSum__c,
     * SLA dates, etc.) re-render with server-computed values. 500ms debounce
     * prevents Apex storms under rapid drag/patch sequences.
     *
     * Pushes fresh tasks into NG via the mount handle if 0.183+ exposes an
     * updateTasks() method; otherwise caches locally for next mount cycle.
     */
    _scheduleRefetch() {
        if (this._refetchTimer) clearTimeout(this._refetchTimer);
        this._refetchTimer = setTimeout(() => {
            this._refetchTimer = null;
            this._refetchAfterPatch();
        }, 500);
    }

    async _refetchAfterPatch() {
        try {
            // Links are filtered again too: an arrow whose item just dropped out of
            // view throws in DependencyRenderer. It is a new array every time, which
            // NG relies on for layoutMap invalidation.
            this._takeTasks(await getProFormaTimelineData({ showCompleted: false }));
            this._pushToNg();
            this._mountOrSayEmpty();
        } catch (error) {
            this._showError('The timeline could not be refreshed. What you see may be out of date', error);
        }
    }

    _handleEnterFullscreen() {
        // Navigate to the standalone Aura application URL. An <aura:application>
        // extending force:slds is served at /<ns>/AppName.app as a TOP-LEVEL
        // page — outside /one/one.app, so no LEX chrome (no app launcher, no
        // nav tabs, no global header, no sidebar). Browser URL is the app;
        // viewport is 100% the gantt. User navigates back via browser Back
        // button or a Back-to-SF link inside the gantt.
        //
        // Prior attempts:
        //  - document.documentElement.requestFullscreen() → in-iframe only,
        //    LEX chrome stays visible outside the iframe. Doesn't work.
        //  - /lightning/n/Delivery_Gantt_Full_Bleed (VF tab) → wraps in LEX
        //    alohaPage, keeps menu bar. Doesn't work.
        //  - /apex/DeliveryGanttStandalone (raw VF) → same alohaPage wrap
        //    when routed through standard__webPage. Doesn't work.
        //
        // Standalone aura:app URL is the canonical Salesforce-documented
        // pattern for chromeless rendering inside a SF org session.
        const prefix = this._vfPrefix();
        const nsSegment = prefix ? prefix.replace('__', '') : 'c';
        const url = `/${nsSegment}/DeliveryTimelineStandalone.app`;
        // Use window.top so navigation escapes any iframe context (Lightning
        // Out, sub-frames). Falls back to window.location if top is blocked.
        try {
            if (window.top && window.top !== window) {
                window.top.location.href = url;
                return;
            }
        } catch (e) { /* fall through */ }
        window.location.href = url;
    }

    _handleExitFullscreen() {
        const url = this._lightningUrl(`/lightning/n/${this._vfPrefix()}${EMBEDDED_TAB_API_NAME}`);
        try {
            if (window.top && window.top !== window) {
                window.top.location.href = url;
                return;
            }
        } catch (e) { /* cross-origin; fall through */ }
        // Standalone VF or same-origin iframe — direct nav.
        window.location.href = url;
    }

    // Stays on screen until closed. Toasts vanish, and the full-screen pages have none.
    _showError(prefix, error) {
        // eslint-disable-next-line no-console
        console.error('[deliveryProFormaTimeline]', prefix, error);
        this.notice = { title: prefix, lines: [this._reason(error)] };
    }

    _reason(error) {
        return (error && error.body && error.body.message) || (error && error.message) || 'Unknown error';
    }

    _succeed(title, message) {
        if (this._isInLightning) {
            this.dispatchEvent(new ShowToastEvent({ title, message, variant: 'success' }));
        } else {
            this.notice = { title, lines: [message] };
        }
    }

    handleNoticeClose() {
        this.notice = null;
    }

    // ------------------------------------------------------------------
    // __cnEdit bridge — window.__cnEdit publishes a programmatic edit API
    // so an external driver (Claude, a devtools scratchpad, a Lightning
    // console shortcut) can push the same patches our drag/reorder
    // handlers emit. Each mutation routes through _handlePatch so it
    // writes immediately to Apex and triggers a refetch.
    //
    // Shape (mirrors CN's useCnEditBridge):
    //   window.__cnEdit.help()
    //   window.__cnEdit.whoami()                 -> Promise<email|null>
    //   window.__cnEdit.getState()               -> { tasks, mounted, surface }
    //   window.__cnEdit.moveTask(id, startISO, endISO)
    //   window.__cnEdit.moveToGroup(id, group)
    //   window.__cnEdit.reorder(id, newIndex)
    //   window.__cnEdit.setParent(id, parentId|null)
    //   window.__cnEdit.submit(note?)            -> informational no-op (DH
    //                                               persists each patch
    //                                               immediately; there is
    //                                               no batched submit)
    //   window.__cnEdit.reset()                  -> informational no-op
    //                                               (reload the page to
    //                                               refetch from server)
    //
    // CN and DH deliberately share the same verb names so cross-context
    // scripts don't have to branch on surface.
    _installCnEditBridge() {
        if (typeof window === 'undefined') return;
        const self = this;
        const VERSION = '0.1.0';
        const HELP_TEXT = [
            '',
            'cn-edit v' + VERSION + ' (DH/Salesforce) — per-patch Apex write-back',
            '',
            '  __cnEdit.help()',
            '  __cnEdit.whoami()          -> running user Id',
            '  __cnEdit.getState()        -> { tasks, mounted, surface }',
            '  __cnEdit.moveTask(id, startISO, endISO)',
            '  __cnEdit.moveToGroup(id, group)',
            '  __cnEdit.reorder(id, newIndex)',
            '  __cnEdit.setParent(id, parentId|null)',
            '  __cnEdit.scrollToDate(date) -> scroll timeline to focus on date (NG 0.185.1+)',
            '  __cnEdit.toggleHeader()   -> show/hide the Salesforce page header chrome',
            '  __cnEdit.submit(note?)    -> no-op (DH writes every patch immediately)',
            '  __cnEdit.reset()          -> no-op (reload page to refetch)',
            '',
            'Each mutation calls _handlePatch which POSTs directly to Apex',
            '(commitGanttPatches / SortOrder / PriorityGroup / Parent).',
            ''
        ].join('\n');

        const bridge = {
            version: VERSION,
            help: function () {
                // Returned (not console.log'd) — DevTools echoes the return
                // value of an interactive call, so help() still reads fine.
                return HELP_TEXT;
            },
            whoami: function () {
                // LWC rule (LWC1503): $A is banned. Use @salesforce/user/Id
                // — synchronous static import, returns the running user's
                // 18-char Id. Email would require a @wire(getRecord) round
                // trip; Id is enough for the Aura-parity contract.
                return Promise.resolve(USER_ID || null);
            },
            getState: function () {
                return {
                    tasks: self._tasks || [],
                    mounted: !!self._mounted,
                    surface: (typeof window !== 'undefined' && window.location && window.location.pathname) || '',
                };
            },
            moveTask: function (id, startISO, endISO) {
                return self._handlePatch({ id: id, startDate: startISO, endDate: endISO });
            },
            moveToGroup: function (id, group) {
                return self._handlePatch({ id: id, priorityGroup: group });
            },
            reorder: function (id, newIndex) {
                return self._handlePatch({ id: id, sortOrder: Number(newIndex) || 0 });
            },
            setParent: function (id, parentId) {
                return self._handlePatch({ id: id, parentId: parentId || null });
            },
            toggleHeader: function () {
                // Toggles the SLDS page header / FlexiPage chrome hide-CSS.
                // Shared code path with the NG TitleBar button (0.185.26
                // titleBarButtons slot). Console still works as a backup.
                self._toggleHeaderChrome();
                return { ok: true, headerVisible: self._headerVisible };
            },
            scrollToDate: function (date) {
                // NG 0.185.1+ exposes scrollToDate on the mount handle.
                // Accepts Date object or ISO 'YYYY-MM-DD' string. Snaps
                // to start-of-period for the current zoom (week/month/quarter).
                // No-op on older bundles — handle method absent.
                if (!self._mountHandle || typeof self._mountHandle.scrollToDate !== 'function') {
                    const msg = 'scrollToDate unavailable — requires NG 0.185.1+ bundle';
                    // eslint-disable-next-line no-console
                    console.warn('[cn-edit]', msg);
                    return { ok: false, msg: msg };
                }
                const arg = date instanceof Date ? date : new Date(date || Date.now());
                self._mountHandle.scrollToDate(arg);
                return { ok: true };
            },
            submit: function (_note) {
                const msg = 'submit() is a no-op in DH: each patch is already persisted. Reload to refetch.';
                return Promise.resolve({ ok: true, msg: msg });
            },
            reset: function () {
                const msg = 'reset() is a no-op in DH: there are no local overrides. Reload the page to refetch.';
                return msg;
            }
        };

        this._cnEditBridge = bridge;
        // Triple-publish: LWS strict mode (client-prod, verified 2026-04-19)
        // sandboxes `window.*` writes so they're invisible to DevTools —
        // `window.__cnEdit = bridge` lands in a distorted window the user
        // can't reach. Fallbacks:
        //   1. window.__cnEdit       — works on non-LWS orgs (scratch, older prod)
        //   2. document.body.__cnEdit — DOM-property attach; survives LWS because
        //                               document.body is a real Element reference
        //   3. CustomEvent dispatch  — bridge-ready signal for consumers that
        //                               prefer event-driven discovery
        // Each in its own try/catch so one failure doesn't cascade.
        try { window.__cnEdit = bridge; } catch (e) { /* LWS proxy */ }
        try {
            if (typeof document !== 'undefined' && document.body) {
                document.body.__cnEdit = bridge;
            }
        } catch (e) { /* body attach blocked */ }
        try {
            document.dispatchEvent(new CustomEvent('dh:bridge-ready', {
                detail: bridge,
                bubbles: true,
                composed: true,
            }));
        } catch (e) { /* dispatchEvent unavailable */ }
    }

    _uninstallCnEditBridge() {
        try {
            if (typeof window !== 'undefined' && window.__cnEdit && window.__cnEdit === this._cnEditBridge) {
                delete window.__cnEdit;
            }
        } catch (_e) { /* swallow */ }
        try {
            if (typeof document !== 'undefined' && document.body && document.body.__cnEdit === this._cnEditBridge) {
                delete document.body.__cnEdit;
            }
        } catch (_e) { /* swallow */ }
        this._cnEditBridge = null;
    }
}
