/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Jest coverage for deliveryInvoiceProblems: reasons, trying
 *               again with each outcome, and no card when all is well.
 * @author       Cloud Nimbus LLC
 */
import { createElement } from "lwc";
import DeliveryInvoiceProblems from "c/deliveryInvoiceProblems";
import getProblems from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryInvoiceAttemptController.getProblems";
import tryAgain from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryInvoiceAttemptController.tryAgain";

const ROWS = [{ attemptId: "a1", clientName: "Acme Bakery", periodStart: "2026-11-01", periodEnd: "2026-11-30", reason: "8 hours are waiting for approval.", lastTried: "2026-12-01T06:00:00Z" }];
// eslint-disable-next-line @lwc/lwc/no-async-operation
const flush = () => new Promise((resolve) => setTimeout(resolve, 0));
async function mount(rows = ROWS) {
    const el = createElement("c-delivery-invoice-problems", { is: DeliveryInvoiceProblems });
    document.body.appendChild(el);
    getProblems.emit(rows);
    await flush();
    return el;
}
const text = (el) => el.shadowRoot.textContent;
const press = async (el) => { el.shadowRoot.querySelector("lightning-button").click(); await flush(); };

describe("c-delivery-invoice-problems", () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.resetAllMocks();
    });

    it("names the client, the period and why", async () => {
        const el = await mount();
        expect(text(el)).toContain("1 needs a look.");
        expect(text(el)).toContain("Acme Bakery, 1 Nov 2026 to 30 Nov 2026");
        expect(text(el)).toContain("8 hours are waiting for approval.");
    });

    it("says when it worked and when it did not", async () => {
        const el = await mount();
        const made = jest.fn();
        el.addEventListener("made", made);
        tryAgain.mockResolvedValueOnce("Still waiting.");
        await press(el);
        expect(tryAgain).toHaveBeenCalledWith({ attemptId: "a1" });
        expect(text(el)).toContain("still no invoice. Still waiting.");
        tryAgain.mockRejectedValueOnce({ body: { message: "Too big." } });
        await press(el);
        expect(text(el)).toContain("still no invoice. Too big.");
        expect(made).not.toHaveBeenCalled();
        tryAgain.mockResolvedValueOnce(null);
        await press(el);
        expect(text(el)).toContain("Acme Bakery: solved.");
        expect(made).toHaveBeenCalledTimes(1);
    });

    it("takes no room when all is well or the server refuses", async () => {
        const el = await mount([]);
        expect(text(el)).toBe("");
        getProblems.error();
        await flush();
        expect(text(el)).toBe("");
    });
});
