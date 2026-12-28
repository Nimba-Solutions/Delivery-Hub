/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Jest coverage for deliveryHoursApproval: totals, approving one
 *               item or everything in batches, a stop part way, and the switch
 *               with the server's refusal shown.
 * @author       Cloud Nimbus LLC
 */
import { createElement } from "lwc";
import DeliveryHoursApproval from "c/deliveryHoursApproval";
import getUnmarked from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHoursApprovalController.getUnmarked";
import approveUnmarked from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHoursApprovalController.approveUnmarked";
import setApprovedOnly from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHoursApprovalController.setApprovedOnly";

const DATA = {
    asOf: "2026-12-27T10:00:00Z", approvedOnly: false, lines: 14, hours: 31,
    rows: [
        { workItemId: "w1", itemLabel: "Order form", clientName: "Acme Bakery", lines: 6, hours: 12, firstDay: "2026-11-02", lastDay: "2026-11-28" },
        { workItemId: "w2", itemLabel: "Menu page", lines: 8, hours: 19, firstDay: "2026-11-05", lastDay: "2026-11-05" }
    ]
};
const EMPTY = { ...DATA, lines: 0, hours: 0, rows: [] };
// eslint-disable-next-line @lwc/lwc/no-async-operation
const flush = () => new Promise((resolve) => setTimeout(resolve, 0));
async function mount(data = DATA) {
    const el = createElement("c-delivery-hours-approval", { is: DeliveryHoursApproval });
    document.body.appendChild(el);
    getUnmarked.emit(data);
    await flush();
    return el;
}
const button = (el, label) => [...el.shadowRoot.querySelectorAll("lightning-button")].find((b) => b.label.startsWith(label));
const text = (el) => el.shadowRoot.textContent;

describe("c-delivery-hours-approval", () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.resetAllMocks();
    });

    it("lists unmarked hours and warns before the switch", async () => {
        const el = await mount();
        expect(text(el)).toContain("14 lines, 31 hours. Unless they were put off, they are billed today as if approved.");
        expect(text(el)).toContain("Acme Bakery. 6 lines, 12 hours. 2 Nov 2026 to 28 Nov 2026");
        expect(text(el)).toContain("No client. 8 lines, 19 hours. 5 Nov 2026");
        expect(text(el)).toContain("Approve the 31 hours above first");
        expect(button(el, "Approve all 14 lines, 31 hours")).toBeTruthy();
    });

    it("keeps approving batches until what was shown is done", async () => {
        approveUnmarked.mockResolvedValueOnce({ lines: 10, hours: 20, left: 4 }).mockResolvedValueOnce({ lines: 4, hours: 11, left: 0 });
        const el = await mount();
        button(el, "Approve all").click();
        await flush();
        expect(approveUnmarked).toHaveBeenCalledTimes(2);
        expect(approveUnmarked).toHaveBeenCalledWith({ workItemId: null, everything: true, asOf: DATA.asOf });
        expect(text(el)).toContain("Approved 14 lines, 31 hours.");
    });

    it("approves one item, and says where it stopped", async () => {
        approveUnmarked.mockResolvedValueOnce({ lines: 5, hours: 10, left: 1 }).mockRejectedValueOnce({ body: { message: "Row locked." } });
        const el = await mount();
        [...el.shadowRoot.querySelectorAll("lightning-button")].find((b) => b.label === "Approve").click();
        await flush();
        expect(approveUnmarked).toHaveBeenCalledWith({ workItemId: "w1", everything: false, asOf: DATA.asOf });
        expect(text(el)).toContain("Approved 5 lines, 10 hours. Stopped there: Row locked.");
    });

    it("does not loop forever when nothing more can be approved", async () => {
        approveUnmarked.mockResolvedValue({ lines: 0, hours: 0, left: 3 });
        const el = await mount();
        button(el, "Approve all").click();
        await flush();
        expect(approveUnmarked).toHaveBeenCalledTimes(1);
    });

    it("turns the switch on and off and shows a refusal", async () => {
        setApprovedOnly.mockRejectedValueOnce({ body: { message: "31 hours have no approval mark." } }).mockResolvedValue();
        const el = await mount();
        button(el, "Turn on").click();
        await flush();
        expect(setApprovedOnly).toHaveBeenCalledWith({ turnOn: true });
        expect(text(el)).toContain("31 hours have no approval mark.");
        getUnmarked.emit({ ...EMPTY, approvedOnly: true });
        await flush();
        expect(text(el)).toContain("Bill only approved hours: On");
        button(el, "Turn off").click();
        await flush();
        expect(setApprovedOnly).toHaveBeenLastCalledWith({ turnOn: false });
    });

    it("says when there are none, and when it can't load", async () => {
        const el = await mount(EMPTY);
        expect(text(el)).toContain("None. No hours are missing an approval mark.");
        getUnmarked.error();
        await flush();
        expect(text(el)).toContain("could not be loaded");
        expect(button(el, "Turn on")).toBeUndefined();
    });
});
