/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Jest coverage for the money on deliveryDocumentViewer: earlier
 *               balance and total due, paid and still owed, and who may record
 *               a payment.
 * @author       Cloud Nimbus LLC
 */
import { createElement } from "lwc";
import DeliveryDocumentViewer from "c/deliveryDocumentViewer";
import getDocumentNow from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryDocumentController.getDocumentNow";
import canSeeBilling from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryHoursDraftController.canSeeBilling";

const DOC = { id: "d1", name: "DOC-1", template: "Invoice", status: "Sent", totalCost: 500, totalHours: 5, totalPaid: 0, metadata: JSON.stringify({ priorBalance: 0 }) };
// eslint-disable-next-line @lwc/lwc/no-async-operation
const flush = () => new Promise((resolve) => setTimeout(resolve, 0));
async function mount(doc, mayBill = true) {
    getDocumentNow.mockResolvedValue({ ...DOC, ...doc });
    const el = createElement("c-delivery-document-viewer", { is: DeliveryDocumentViewer });
    el.documentId = "d1";
    document.body.appendChild(el);
    canSeeBilling.emit(mayBill);
    await flush();
    await flush();
    return el;
}
const text = (el) => el.shadowRoot.textContent;
const button = (el, label) => [...el.shadowRoot.querySelectorAll("lightning-button")].find((b) => b.label === label);

describe("c-delivery-document-viewer money", () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it("adds what is still owed from before to the total due", async () => {
        const el = await mount({ status: "Draft", metadata: JSON.stringify({ priorBalance: 600, balanceCorrectedOn: "2026-12-27" }) });
        expect(text(el)).toContain("This invoice: $500.00");
        expect(text(el)).toContain("Still owed from before: $600.00");
        expect(el.shadowRoot.querySelector(".invoice-footer-amount").textContent).toBe("$1,100.00");
        expect(text(el)).toContain("Corrected 27 Dec 2026");
    });

    it("shows the period on the days it was made for, wherever the reader is", async () => {
        const el = await mount({ periodStart: "2026-11-01", periodEnd: "2026-11-30" });
        expect(text(el)).toContain("Nov 1, 2026 - Nov 30, 2026");
    });

    it("shows only the total when nothing is owed from before", async () => {
        const el = await mount({});
        expect(text(el)).not.toContain("Still owed from before");
        expect(el.shadowRoot.querySelector(".invoice-footer-amount").textContent).toBe("$500.00");
    });

    it("shows paid and still owed, and reads the invoice again after a payment", async () => {
        const el = await mount({ totalPaid: 400 });
        expect(text(el)).toContain("$400.00");
        expect(text(el)).toContain("$100.00");
        button(el, "Record Payment").click();
        await flush();
        const form = el.shadowRoot.querySelector("c-delivery-record-payment");
        expect(form.owed).toBe(100);
        getDocumentNow.mockResolvedValue({ ...DOC, totalPaid: 500, status: "Paid" });
        form.dispatchEvent(new CustomEvent("recorded", { detail: { owed: 0 } }));
        await flush();
        expect(getDocumentNow).toHaveBeenCalledTimes(2);
        expect(el.shadowRoot.querySelector("c-delivery-record-payment")).toBeNull();
        expect(button(el, "Record Payment")).toBeUndefined();
    });

    it("offers no payment buttons to anyone else, or on something that isn't an invoice", async () => {
        const el = await mount({}, false);
        expect(button(el, "Record Payment")).toBeUndefined();
        expect(button(el, "Mark as Paid")).toBeUndefined();
        const other = await mount({ template: "Client_Agreement" });
        expect(button(other, "Record Payment")).toBeUndefined();
    });
});
