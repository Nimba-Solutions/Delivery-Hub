/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Jest coverage for deliveryDraftItems: grouping by note, own
 *               words and waits shown, accept, reject with a required reason,
 *               edit, the whole note, and the count event.
 * @author       Cloud Nimbus LLC
 */
import { createElement } from "lwc";
import DeliveryDraftItems from "c/deliveryDraftItems";
import getOpenDrafts from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryDraftItemController.getOpenDrafts";
import getSourceNote from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryDraftItemController.getSourceNote";
import saveDraft from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryDraftItemController.saveDraft";
import acceptDraft from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryDraftItemController.acceptDraft";
import rejectDraft from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryDraftItemController.rejectDraft";

const DRAFTS = [
    { draftId: "a01", batchKey: "b1", sourceLabel: "Voice note, 27 Dec", briefDescription: "First", sourceQuote: "my words", details: "the details", acceptanceCriteria: "it runs", estimatedHours: 40, hasNote: true, waitsOn: [] },
    { draftId: "a02", batchKey: "b1", sourceLabel: "Voice note, 27 Dec", briefDescription: "Second", details: "d", waitsOn: ["First"], waitsOnDrafts: ["First"] },
    { draftId: "a03", batchKey: "b2", sourceLabel: "Call", briefDescription: "Third", waitsOn: [] }
];
// eslint-disable-next-line @lwc/lwc/no-async-operation
const flush = () => new Promise((resolve) => setTimeout(resolve, 0));

async function mount(data = DRAFTS) {
    const el = createElement("c-delivery-draft-items", { is: DeliveryDraftItems });
    const counts = [];
    const toasts = [];
    el.addEventListener("draftcount", (e) => counts.push(e.detail));
    el.addEventListener("lightning__showtoast", (e) => toasts.push(e.detail));
    document.body.appendChild(el);
    getOpenDrafts.emit(data);
    await flush();
    return { el, counts, toasts };
}
const button = (el, label, n = 0) => [...el.shadowRoot.querySelectorAll("lightning-button")].filter((b) => b.label === label)[n];

describe("c-delivery-draft-items", () => {
    beforeEach(() => {
        [acceptDraft, rejectDraft, saveDraft].forEach((m) => m.mockResolvedValue(null));
        getSourceNote.mockResolvedValue("the whole note");
    });
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it("groups by note and shows own words and waits", async () => {
        const { el, counts } = await mount();
        const titles = [...el.shadowRoot.querySelectorAll(".draft-group-title")].map((n) => n.textContent);
        expect(titles).toEqual(["2 drafts from: Voice note, 27 Dec", "1 draft from: Call"]);
        expect(el.shadowRoot.querySelector(".draft-quote").textContent).toContain("my words");
        const waits = [...el.shadowRoot.querySelectorAll(".draft-waits")].map((n) => n.textContent);
        expect(waits).toEqual(["Waits on: nothing", "Waits on: First", "Waits on: nothing"]);
        expect(counts).toEqual([3]);
    });

    it("shows everything accept will publish, before accept", async () => {
        const { el } = await mount();
        const text = el.shadowRoot.querySelector(".draft-row").textContent;
        ["the details", "it runs", "40 hours"].forEach((part) => expect(text).toContain(part));
    });

    it("keeps the quote in view while editing and offers a note only when there is one", async () => {
        const { el } = await mount();
        expect(el.shadowRoot.querySelectorAll(".draft-note")).toHaveLength(1);
        button(el, "Edit").click();
        await flush();
        expect(el.shadowRoot.querySelector(".draft-form .draft-quote").textContent).toContain("my words");
    });

    it("shows a message's one suggested next step, and whose words they are", async () => {
        const { el } = await mount([{ ...DRAFTS[0], sourceLabel: "Email from the owner", nextStep: "Size it and offer it." }, DRAFTS[2]]);
        const steps = [...el.shadowRoot.querySelectorAll(".draft-next")].map((n) => n.textContent);
        expect(steps).toEqual(["Suggested next step: Size it and offer it."]);
        expect(el.shadowRoot.querySelector(".draft-quote").textContent).toContain("They wrote:");
        button(el, "Edit").click();
        await flush();
        expect(el.shadowRoot.querySelector(".draft-form .draft-next")).not.toBeNull();
    });

    it("shows nothing when there are no drafts", async () => {
        const { el, counts } = await mount([]);
        expect(el.shadowRoot.querySelector(".draft-group")).toBeNull();
        expect(counts).toEqual([0]);
    });

    it("accepts a draft", async () => {
        const { el, toasts } = await mount();
        button(el, "Accept", 1).click();
        await flush();
        expect(acceptDraft).toHaveBeenCalledWith({ draftId: "a02" });
        expect(toasts[0].variant).toBe("success");
        expect(toasts[0].message).toContain("It waits on First, still a draft");
    });

    it("says nothing changed when accept fails", async () => {
        acceptDraft.mockRejectedValue({ body: { message: "This draft was already decided, or it is not yours." } });
        const { el, toasts } = await mount();
        button(el, "Accept").click();
        await flush();
        expect(toasts[0].variant).toBe("error");
        expect(toasts[0].message).toContain("already decided");
    });

    it("does not reject without a reason, then keeps the reason", async () => {
        const { el } = await mount();
        button(el, "Reject").click();
        await flush();
        const input = el.shadowRoot.querySelector('[data-field="reason"]');
        input.value = "  ";
        button(el, "Confirm reject").click();
        await flush();
        expect(rejectDraft).not.toHaveBeenCalled();
        expect(el.shadowRoot.querySelector(".draft-form-error").textContent).toContain("Say why");
        input.value = "Already have this";
        button(el, "Confirm reject").click();
        await flush();
        expect(rejectDraft).toHaveBeenCalledWith({ draftId: "a01", reason: "Already have this" });
    });

    it("saves an edit", async () => {
        const { el } = await mount();
        button(el, "Edit", 1).click();
        await flush();
        const title = el.shadowRoot.querySelector('[data-field="title"]');
        title.reportValidity = jest.fn(() => true);
        title.value = "Better";
        const hours = el.shadowRoot.querySelector('[data-field="hours"]');
        hours.value = "2.5";
        button(el, "Save").click();
        await flush();
        expect(saveDraft).toHaveBeenCalledWith({ draftId: "a02", briefDescription: "Better", details: "d", acceptanceCriteria: undefined, estimatedHours: 2.5 });
    });

    it("refuses hours it would have to guess at", async () => {
        const { el } = await mount();
        button(el, "Edit").click();
        await flush();
        el.shadowRoot.querySelector('[data-field="title"]').reportValidity = jest.fn(() => true);
        for (const typed of ["1,5", "-5", "abc", "2.3", "1e3", "99999"]) {
            el.shadowRoot.querySelector('[data-field="hours"]').value = typed;
            button(el, "Save").click();
            // eslint-disable-next-line no-await-in-loop
            await flush();
            expect(el.shadowRoot.querySelector(".draft-form-error").textContent).toContain("Nothing was saved");
        }
        expect(saveDraft).not.toHaveBeenCalled();
        el.shadowRoot.querySelector('[data-field="hours"]').value = "";
        button(el, "Save").click();
        await flush();
        expect(saveDraft.mock.calls[0][0].estimatedHours).toBeNull();
    });

    it("says when text is too long instead of cutting it", async () => {
        const { el } = await mount();
        button(el, "Edit").click();
        await flush();
        const title = el.shadowRoot.querySelector('[data-field="title"]');
        title.reportValidity = jest.fn(() => true);
        const over = { title: 101, details: 32001, criteria: 32001 };
        for (const [name, size] of Object.entries(over)) {
            const field = el.shadowRoot.querySelector(`[data-field="${name}"]`);
            const was = field.value;
            field.value = "x".repeat(size);
            button(el, "Save").click();
            // eslint-disable-next-line no-await-in-loop
            await flush();
            expect(el.shadowRoot.querySelector(".draft-form-error").textContent).toContain("1 too many. Nothing was saved.");
            field.value = was;
        }
        expect(saveDraft).not.toHaveBeenCalled();
        button(el, "Cancel").click();
        await flush();
        button(el, "Reject").click();
        await flush();
        el.shadowRoot.querySelector('[data-field="reason"]').value = "x".repeat(256);
        button(el, "Confirm reject").click();
        await flush();
        expect(el.shadowRoot.querySelector(".draft-form-error").textContent).toContain("Nothing was rejected");
        expect(rejectDraft).not.toHaveBeenCalled();
    });

    it("does not drop unsaved typing when another draft is clicked", async () => {
        const { el, toasts } = await mount();
        button(el, "Edit").click();
        await flush();
        el.shadowRoot.querySelector('[data-field="details"]').value = "typed";
        ["Edit", "Accept", "Reject"].forEach((label) => button(el, label).click());
        await flush();
        expect(toasts).toHaveLength(3);
        expect(toasts[0].message).toContain("First");
        expect(acceptDraft).not.toHaveBeenCalled();
        expect(el.shadowRoot.querySelector('[data-field="details"]').value).toBe("typed");
    });

    it("does not call an accepted item a draft because another draft shares its title", async () => {
        const { el, toasts } = await mount([DRAFTS[0], { ...DRAFTS[1], waitsOnDrafts: [] }]);
        button(el, "Accept", 1).click();
        await flush();
        expect(toasts[0].message).not.toContain("still a draft");
    });

    it("opens and hides the whole note", async () => {
        const { el } = await mount();
        button(el, "Read the whole note").click();
        await flush();
        expect(el.shadowRoot.querySelector(".draft-note-text").textContent).toBe("the whole note");
        button(el, "Hide the note").click();
        await flush();
        expect(el.shadowRoot.querySelector(".draft-note-text")).toBeNull();
    });

    it("says so when drafts cannot load", async () => {
        const { el } = await mount();
        getOpenDrafts.error();
        await flush();
        expect(el.shadowRoot.querySelector(".draft-error").textContent).toContain("could not be loaded");
    });
});
