/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Jest coverage for deliveryHoursDrafts: what each line says,
 *               one press for the good lines only, look-alikes and reasons,
 *               changing a line, and never dropping typing.
 * @author       Cloud Nimbus LLC
 */
import { createElement } from "lwc";
import DeliveryHoursDrafts from "c/deliveryHoursDrafts";
import getOpenDrafts from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHoursDraftController.getOpenDrafts";
import acceptDrafts from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHoursDraftController.acceptDrafts";
import saveDraft from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHoursDraftController.saveDraft";
import rejectDraft from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHoursDraftController.rejectDraft";

const ROWS = [
    { draftId: "h1", workItemId: "w1", itemLabel: "Order form", workDate: "2026-12-01", hours: 3, description: "Date check", basis: "5 saved changes", status: "ready" },
    { draftId: "h2", workItemId: "w2", itemLabel: "Menu page", workDate: "2026-12-22", hours: 1.5, status: "ready" },
    { draftId: "h3", workItemId: "w1", itemLabel: "Order form", workDate: "2026-12-22", hours: 2, status: "held", reason: "The same item, day and hours are already logged." },
    { draftId: "h4", itemLabel: "(no item) Gift cards", workDate: "2026-12-23", hours: 1, status: "bad", reason: "Choose the work item first." }
];
// eslint-disable-next-line @lwc/lwc/no-async-operation
const flush = () => new Promise((resolve) => setTimeout(resolve, 0));

async function mount(rows = ROWS, total = rows.length) {
    const el = createElement("c-delivery-hours-drafts", { is: DeliveryHoursDrafts });
    const toasts = [];
    el.addEventListener("lightning__showtoast", (e) => toasts.push(e.detail));
    document.body.appendChild(el);
    getOpenDrafts.emit({ rows, total });
    await flush();
    return { el, toasts };
}
const buttons = (el, label) => [...el.shadowRoot.querySelectorAll("lightning-button")].filter((b) => b.label.startsWith(label));
const field = (el, name) => el.shadowRoot.querySelector(`[data-field="${name}"]`);
const text = (el) => el.shadowRoot.textContent;

describe("c-delivery-hours-drafts", () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it("shows item, day, hours, basis and reason on each line", async () => {
        const { el } = await mount();
        expect(text(el)).toContain("4 lines, 7.5 hours.");
        expect(text(el)).toContain("Order form, 1 Dec 2026: 3 hours");
        expect(text(el)).toContain("Based on 5 saved changes");
        expect(text(el)).toContain("Looks like hours already logged:");
        expect(text(el)).toContain("Choose the work item first.");
        expect(buttons(el, "Load it anyway").length).toBe(1);
        expect(buttons(el, "Accept all 2 lines, 4.5 hours").length).toBe(1);
    });

    it("loads only the good lines and says what happened to the rest", async () => {
        acceptDrafts.mockResolvedValue({ loadedLines: 1, loadedHours: 3, alreadyLoaded: 0, notLoaded: { h2: "Over the cap" } });
        const { el } = await mount();
        buttons(el, "Accept all")[0].click();
        await flush();
        expect(acceptDrafts).toHaveBeenCalledWith({ draftIds: ["h1", "h2"], evenIfTwin: false });
        expect(text(el)).toContain("Loaded 1 line, 3 hours. 1 line was not loaded. The reason is next to it.");
        expect(text(el)).toContain("Over the cap");
    });

    it("counts the lines it left behind, says so in a pop-up too, and names work past its approved hours", async () => {
        acceptDrafts.mockResolvedValue({ loadedLines: 2, loadedHours: 4.5, alreadyLoaded: 0, notLoaded: {}, overApproved: ["Menu page: Now at 6.5 hours used, past the 5 approved."] });
        const { el, toasts } = await mount();
        buttons(el, "Accept all")[0].click();
        await flush();
        expect(text(el)).toContain("Loaded 2 lines, 4.5 hours. 2 lines are still in the list.");
        expect(text(el)).toContain("Menu page: Now at 6.5 hours used, past the 5 approved.");
        expect(toasts[0].message).toContain("Loaded 2 lines, 4.5 hours.");
        expect(toasts[0].variant).toBe("warning");
        buttons(el, "Refresh")[0].click();
        await flush();
        expect(text(el)).not.toContain("Now at 6.5");
    });

    it("shows the warning on a line that would go past the approved hours, and still offers Accept", async () => {
        const { el } = await mount([{ ...ROWS[0], warning: "This takes the item to 6.5 hours used, past the 5 approved." }]);
        expect(text(el)).toContain("Check first: This takes the item to 6.5 hours used, past the 5 approved.");
        expect(buttons(el, "Accept").length).toBe(2);
    });

    it("does not save more than a day of hours", async () => {
        const { el } = await mount();
        buttons(el, "Change")[0].click();
        await flush();
        field(el, "hours").value = "25";
        buttons(el, "Save")[0].click();
        await flush();
        expect(saveDraft).not.toHaveBeenCalled();
        expect(text(el)).toContain("more than 24 hours in one day");
    });

    it("says when nothing was added because it was loaded before", async () => {
        acceptDrafts.mockResolvedValue({ loadedLines: 0, loadedHours: 0, alreadyLoaded: 2, notLoaded: {} });
        const { el } = await mount();
        buttons(el, "Accept all")[0].click();
        await flush();
        expect(text(el)).toContain("Loaded 0 lines, 0 hours. 2 lines were loaded before, so nothing was added for them.");
    });

    it("loads a look-alike only when asked", async () => {
        acceptDrafts.mockResolvedValue({ loadedLines: 1, loadedHours: 2, alreadyLoaded: 0, notLoaded: {} });
        const { el } = await mount();
        buttons(el, "Load it anyway")[0].click();
        await flush();
        expect(acceptDrafts).toHaveBeenCalledWith({ draftIds: ["h3"], evenIfTwin: true });
    });

    it("changes a line, and refuses hours it would have to guess at", async () => {
        saveDraft.mockResolvedValue();
        const { el } = await mount();
        buttons(el, "Change")[3].click();
        await flush();
        el.shadowRoot.querySelector("lightning-record-picker").dispatchEvent(new CustomEvent("change", { detail: { recordId: "w9" } }));
        field(el, "hours").value = "1,5";
        buttons(el, "Save")[0].click();
        await flush();
        expect(saveDraft).not.toHaveBeenCalled();
        expect(text(el)).toContain("Nothing was saved.");
        field(el, "hours").value = "1.5";
        field(el, "text").value = " Cards ";
        buttons(el, "Save")[0].click();
        await flush();
        expect(saveDraft).toHaveBeenCalledWith({ draftId: "h4", workItemId: "w9", workDate: "2026-12-23", hours: 1.5, description: "Cards" });
    });

    it("does not drop typing when another button is pressed", async () => {
        const { el, toasts } = await mount();
        buttons(el, "Change")[0].click();
        await flush();
        field(el, "hours").value = "9";
        buttons(el, "Accept all")[0].click();
        buttons(el, "Reject")[0].click();
        await flush();
        expect(acceptDrafts).not.toHaveBeenCalled();
        expect(rejectDraft).not.toHaveBeenCalled();
        expect(toasts[0].message).toContain("unsaved typing");
        buttons(el, "Cancel")[0].click();
        await flush();
        expect(field(el, "hours")).toBeNull();
    });

    it("rejects a line, and says when something went wrong", async () => {
        rejectDraft.mockResolvedValueOnce().mockRejectedValueOnce({ body: { message: "Already decided." } });
        const { el, toasts } = await mount();
        buttons(el, "Reject")[0].click();
        await flush();
        expect(rejectDraft).toHaveBeenCalledWith({ draftId: "h1" });
        expect(toasts[0].variant).toBe("success");
        buttons(el, "Reject")[1].click();
        await flush();
        expect(toasts[1].message).toBe("Already decided.");
    });

    it("handles an empty list, a long list and a failed load", async () => {
        const { el } = await mount([]);
        expect(text(el)).toContain("Nothing to look at.");
        getOpenDrafts.emit({ rows: ROWS, total: 250 });
        await flush();
        expect(text(el)).toContain("Showing the first 4 of 250.");
        getOpenDrafts.error();
        await flush();
        expect(text(el)).toContain("could not be loaded");
    });
});
