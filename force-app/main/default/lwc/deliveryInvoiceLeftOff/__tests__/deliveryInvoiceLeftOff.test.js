/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Jest coverage for deliveryInvoiceLeftOff: reasons, a clean
 *               invoice, and nothing at all for someone the server refuses.
 * @author       Cloud Nimbus LLC
 */
import { createElement } from "lwc";
import Subject from "c/deliveryInvoiceLeftOff";
import getLeftOff from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryInvoiceCheckController.getLeftOff";

// eslint-disable-next-line @lwc/lwc/no-async-operation
const flush = () => new Promise((resolve) => setTimeout(resolve, 0));
const text = (el) => el.shadowRoot.textContent;

async function mount() {
    const el = createElement("c-delivery-invoice-left-off", { is: Subject });
    el.documentId = "d1";
    document.body.appendChild(el);
    await flush();
    return el;
}

describe("c-delivery-invoice-left-off", () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.resetAllMocks();
    });

    it("names each item, its hours and why", async () => {
        getLeftOff.mockResolvedValue({
            canCheck: true, hours: 6,
            rows: [{ workItemId: "w1", itemLabel: "Gift cards", hours: 4, reason: "The item has no client" }, { workItemId: "w2", itemLabel: "Order form", hours: 2, reason: "Not approved yet" }],
            notes: [{ workItemId: "w3", itemLabel: "Logo fix", hours: 1, reason: "Billed at $0: no hourly rate is set" }]
        });
        const el = await mount();
        expect(getLeftOff).toHaveBeenCalledWith({ documentId: "d1" });
        expect(text(el)).toContain("Not on this invoice: 6 hours");
        expect(text(el)).toContain("Gift cards: 4 hours. The item has no client.");
        expect(text(el)).toContain("Logo fix: 1 hour. Billed at $0: no hourly rate is set.");
    });

    it("says when nothing was left off", async () => {
        getLeftOff.mockResolvedValue({ canCheck: true, hours: 0, rows: [], notes: [] });
        expect(text(await mount())).toContain("Nothing was left off.");
    });

    it("shows nothing to someone the server refuses, or when it can't be checked", async () => {
        getLeftOff.mockRejectedValueOnce({ body: { message: "Only an admin" } });
        const el = await mount();
        expect(text(el)).toBe("");
        getLeftOff.mockResolvedValueOnce({ canCheck: false, hours: 0, rows: [], notes: [] });
        el.documentId = "d2";
        await flush();
        expect(text(el)).toBe("");
    });
});
