/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Jest coverage for deliveryProFormaTimeline. Runs against the REAL
 *               vendored app shell (nimbusganttapp.resource) with only the canvas
 *               engine stubbed: a hand-written double of the shell would agree with
 *               whatever shape we send it, which is how Auto-Schedule stayed broken.
 * @author       Cloud Nimbus LLC
 */
import { createElement } from 'lwc';
import fs from 'fs';
import path from 'path';
import getProFormaTimelineData from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryGanttController.getProFormaTimelineData';
import getGanttDependencies from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryGanttController.getGanttDependencies';
import isBypassAuditPassEnabled from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryGanttController.isBypassAuditPassEnabled';
import commitGanttPatches from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryGanttController.commitGanttPatches';
import createTimelineItem from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryGanttController.createTimelineItem';
import getWorkflowConfig from '@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryWorkflowConfigService.getWorkflowConfig';
import DeliveryProFormaTimeline from 'c/deliveryProFormaTimeline';

jest.mock('@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryWorkflowConfigService.getWorkflowConfig', () => ({ __esModule: true, default: jest.fn() }));

const SHELL = fs.readFileSync(path.resolve(__dirname, '../../../staticresources/nimbusganttapp.resource'), 'utf8');

class StubEngine {
    use() {}
    setData() {}
    expandAll() {}
    emit() {}
    on() { return () => {}; }
    destroy() {}
}

const row = (id, extra) => ({
    id, name: `T-${id}`, title: `Item ${id}`, stage: 'In Development', priority: 'High', priorityGroup: 'active',
    startDate: '2027-01-04', endDate: '2027-01-08', estimatedHours: 8, loggedHours: 0, sortOrder: 1, ...extra
});
const rows = () => [
    row('parent'), row('a', { parentWorkItemId: 'parent' }), row('b'), row('c', { hasGuessedDates: true })
];

const flush = async (times = 6) => {
    for (let i = 0; i < times; i++) {
        // eslint-disable-next-line no-await-in-loop
        await new Promise((resolve) => setTimeout(resolve, 0));
    }
};
const handle = () => window.__DH_HANDLE;
const stage = (id, changes) => handle().dispatch({ type: 'PATCH', patch: { id, ...changes } });
const staged = () => handle().getPendingEdits().map((p) => p.taskId);
const sent = () => JSON.parse(commitGanttPatches.mock.calls[0][0].patchesJson);
const answer = (refusals = {}) => commitGanttPatches.mockImplementation(({ patchesJson }) => {
    const results = JSON.parse(patchesJson).map(({ taskId, kind }) => ({ taskId, kind, ok: !refusals[taskId], error: refusals[taskId] || null }));
    return Promise.resolve({ ok: results.every((r) => r.ok), results });
});

async function mount(props = {}) {
    const element = createElement('c-delivery-pro-forma-timeline', { is: DeliveryProFormaTimeline });
    Object.assign(element, props);
    document.body.appendChild(element);
    await flush();
    return element;
}

// Presses the library's own purple pill, unticks rows, confirms.
async function reviewAndCommit(element, untick = []) {
    element.shadowRoot.querySelector('.nga-root').querySelector('[data-testid="dirty-pill-review"]').click();
    untick.forEach((id) => document.querySelector(`[data-testid="audit-preview-include"][data-task-id="${id}"]`).click());
    document.querySelector('[data-testid="audit-preview-confirm"]').click();
    await flush();
}
const noticeText = (element) => {
    const notice = element.shadowRoot.querySelector('.dh-notice');
    return notice ? notice.textContent : '';
};

describe('c-delivery-pro-forma-timeline', () => {
    beforeEach(() => {
        ['log', 'warn', 'error'].forEach((level) => jest.spyOn(console, level).mockImplementation(() => {}));
        window.NimbusGantt = { NimbusGantt: StubEngine };
        // eslint-disable-next-line no-new-func
        new Function(SHELL)();
        getProFormaTimelineData.mockImplementation(() => Promise.resolve(rows()));
        getGanttDependencies.mockResolvedValue([{ id: 'd1', source: 'a', target: 'b', dependencyType: 'Blocks' }]);
        isBypassAuditPassEnabled.mockResolvedValue(false);
        getWorkflowConfig.mockResolvedValue({ stages: [{ apiValue: 'Backlog' }, { apiValue: 'Deploying' }] });
        answer();
    });

    afterEach(() => {
        while (document.body.firstChild) document.body.removeChild(document.body.firstChild);
        delete window.NimbusGanttApp;
        window.__DH_HANDLE = undefined;
        jest.restoreAllMocks();
        jest.clearAllMocks();
    });

    describe('loading', () => {
        it('shows a spinner until the items arrive, then the chart', async () => {
            let deliver;
            getProFormaTimelineData.mockReturnValue(new Promise((resolve) => { deliver = resolve; }));
            const element = await mount();
            expect(element.shadowRoot.querySelector('lightning-spinner')).not.toBeNull();
            deliver(rows());
            await flush();
            expect(element.shadowRoot.querySelector('.dh-cover')).toBeNull();
            expect(handle()).toBeDefined();
        });

        it('says why it failed, and Try again works', async () => {
            getProFormaTimelineData.mockRejectedValueOnce({ body: { message: 'No access to work items' } });
            const element = await mount();
            const cover = element.shadowRoot.querySelector('.dh-cover');
            expect(cover.textContent).toContain('No access to work items');
            cover.querySelector('lightning-button').click();
            await flush();
            expect(element.shadowRoot.querySelector('.dh-cover')).toBeNull();
        });

        it('says so when the chart library is missing', async () => {
            delete window.NimbusGanttApp;
            const element = await mount();
            expect(element.shadowRoot.querySelector('.dh-cover').textContent).toContain('could not be downloaded');
        });

        it('says what to do when there is nothing, and adds the first item', async () => {
            getProFormaTimelineData.mockResolvedValueOnce([]);
            createTimelineItem.mockResolvedValue('new');
            const element = await mount();
            expect(element.shadowRoot.querySelector('.dh-cover').textContent).toContain('Accept a request in Intake');
            element.shadowRoot.querySelector('.dh-cover lightning-button').click();
            await flush();
            const title = element.shadowRoot.querySelector('.dh-form lightning-input');
            title.name = 'title';
            title.value = 'First thing';
            title.dispatchEvent(new CustomEvent('change'));
            element.shadowRoot.querySelectorAll('.dh-form-buttons lightning-button')[1].click();
            await flush();
            expect(createTimelineItem.mock.calls[0][0]).toMatchObject({ title: 'First thing', hours: null, placement: { parentId: null } });
            expect(element.shadowRoot.querySelector('.dh-form')).toBeNull();
            expect(element.shadowRoot.querySelector('.dh-cover')).toBeNull();
        });

        it('marks bars whose dates are a guess', async () => {
            const element = await mount();
            stage('c', { priority: 'Low' });
            await flush();
            element.shadowRoot.querySelector('.nga-root').querySelector('[data-testid="dirty-pill-review"]').click();
            expect(document.querySelector('#ng-audit-preview-modal').textContent).toContain('≈ Item c');
            expect(element.shadowRoot.querySelector('.dh-guess-key')).not.toBeNull();
        });
    });

    describe('auto-schedule', () => {
        async function open(element) {
            const button = Array.from(element.shadowRoot.querySelector('.nga-root').querySelectorAll('button'))
                .find((b) => b.textContent === 'Auto-Schedule');
            button.click();
            await flush();
            return element.shadowRoot.querySelector('c-delivery-gantt-auto-schedule-modal');
        }

        it('stages a change for review and leaves out parents', async () => {
            const modal = await open(await mount({ mode: 'fullscreen' }));
            expect(modal.tasks.map((t) => t.id)).toEqual(['a', 'b', 'c']);
            expect(modal.dependencies[0].type).toBe('FS');
            modal.dispatcher({ taskId: 'b', changes: { startDate: '2027-02-01', endDate: '2027-02-05' } });
            expect(handle().getPendingEdits()).toHaveLength(1);
            expect(handle().getPendingEdits()[0]).toMatchObject({ taskId: 'b', kind: 'edit', changes: { startDate: '2027-02-01', endDate: '2027-02-05' } });
            expect(commitGanttPatches).not.toHaveBeenCalled();
        });

        it('throws rather than claim a change it could not pass on', async () => {
            const modal = await open(await mount({ mode: 'fullscreen' }));
            const { dispatcher } = modal;
            handle().dispatch = () => { throw new Error('no'); };
            expect(() => dispatcher({ taskId: 'b', changes: {} })).toThrow('no');
        });
    });

    describe('review and commit', () => {
        it('saves every ticked row and empties the list', async () => {
            const element = await mount();
            stage('a', { startDate: '2027-02-01' });
            stage('b', { Title: 'New name', stage: 'Ready for QA', estimatedHours: 12 });
            await reviewAndCommit(element);
            expect(commitGanttPatches).toHaveBeenCalledTimes(1);
            expect(sent()).toEqual([
                { taskId: 'a', kind: 'edit', changes: { startDate: '2027-02-01' } },
                { taskId: 'b', kind: 'edit', changes: { Title: 'New name', stage: 'Ready for QA', estimatedHours: 12 } }
            ]);
            expect(staged()).toEqual([]);
            expect(noticeText(element)).toContain('2 items saved');
        });

        it('does not send an unticked row, and keeps it waiting', async () => {
            const element = await mount();
            stage('a', { startDate: '2027-02-01' });
            stage('b', { startDate: '2027-02-01' });
            await reviewAndCommit(element, ['b']);
            expect(sent().map((p) => p.taskId)).toEqual(['a']);
            expect(staged()).toEqual(['b']);
            expect(noticeText(element)).toContain('1 item still waiting');
        });

        it('keeps a refused row with its reason and never calls it saved', async () => {
            answer({ b: 'It is blocked by: Item a' });
            const element = await mount();
            stage('a', { startDate: '2027-02-01' });
            stage('b', { stage: 'Ready for QA' });
            await reviewAndCommit(element);
            expect(staged()).toEqual(['b']);
            expect(handle().getPendingEdits()[0].lastError).toBe('It is blocked by: Item a');
            expect(noticeText(element)).toContain('1 item saved');
            expect(noticeText(element)).toContain('Not saved: Item b. It is blocked by: Item a');
        });

        it('keeps everything when the save itself fails', async () => {
            commitGanttPatches.mockRejectedValue({ body: { message: 'Too many changes' } });
            const element = await mount();
            stage('a', { startDate: '2027-02-01' });
            await reviewAndCommit(element);
            expect(staged()).toEqual(['a']);
            expect(noticeText(element)).toContain('Nothing was saved');
            expect(noticeText(element)).toContain('Too many changes');
        });

        it('says a parent has no dates of its own instead of saving some', async () => {
            const element = await mount();
            stage('parent', { startDate: '2027-02-01' });
            await reviewAndCommit(element);
            expect(commitGanttPatches).not.toHaveBeenCalled();
            expect(staged()).toEqual([]);
            expect(noticeText(element)).toContain('0 items saved');
            expect(noticeText(element)).toContain('1 item put back');
        });

        it('keeps a waiting change on the chart through a refresh', async () => {
            const element = await mount();
            stage('a', { startDate: '2027-02-01' });
            stage('b', { startDate: '2027-03-01' });
            const setData = jest.spyOn(handle(), 'setData');
            await reviewAndCommit(element, ['b']);
            const pushed = setData.mock.calls[0][0];
            expect(pushed.find((t) => t.id === 'b').startDate).toBe('2027-03-01');
            expect(pushed.find((t) => t.id === 'a').startDate).toBe('2027-01-04');
        });
    });

    it('offers every stage of the workflow, and the ones already on the chart', async () => {
        const mountShell = jest.spyOn(window.NimbusGanttApp, 'mount');
        await mount();
        const { fieldSchema } = mountShell.mock.calls[0][1];
        expect(fieldSchema.find((f) => f.key === 'stage').options).toEqual(['Backlog', 'Deploying', 'In Development']);
    });

    describe('with review switched off', () => {
        it('saves a detail-panel change at once and shows a refusal', async () => {
            isBypassAuditPassEnabled.mockResolvedValue(true);
            answer({ b: 'Stage can\'t be blank.' });
            const element = await mount();
            stage('b', { stage: '', Title: 'x' });
            await flush();
            expect(sent()).toEqual([{ taskId: 'b', kind: 'edit', changes: { Title: 'x', stage: '' } }]);
            expect(noticeText(element)).toContain('Stage can\'t be blank.');
        });
    });

    it('shows one project and everything under it, then all work again', async () => {
        const element = await mount();
        const picker = element.shadowRoot.querySelector('lightning-combobox[name="project"]') || element.shadowRoot.querySelector('.dh-pick lightning-combobox');
        expect(picker.options).toEqual([{ label: 'All work', value: '' }, { label: 'Item parent', value: 'parent' }]);
        const update = jest.spyOn(handle(), 'setData');
        picker.dispatchEvent(new CustomEvent('change', { detail: { value: 'parent' } }));
        await flush();
        expect(update.mock.calls.pop()[0].map((t) => t.id)).toEqual(['parent', 'a']);
        picker.dispatchEvent(new CustomEvent('change', { detail: { value: '' } }));
        await flush();
        expect(update.mock.calls.pop()[0]).toHaveLength(4);
    });

    it('goes back to all work when the chosen project is gone', async () => {
        const element = await mount({ projectId: 'finished' });
        expect(element.projectId).toBe('');
    });
});
