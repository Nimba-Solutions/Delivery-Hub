/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Jest coverage for deliveryWorkItemProof: both pictures, one
 *               missing, no proof, not checked, and a failed load.
 * @author       Cloud Nimbus LLC
 */
import { createElement } from "lwc";
import DeliveryWorkItemProof from "c/deliveryWorkItemProof";
import getProof from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryWorkItemProofController.getProof";

const PIC = (n) => ({ documentId: `069${n}`, versionId: `068${n}`, title: `Pic ${n}` });

async function mount(data) {
    const el = createElement("c-delivery-work-item-proof", { is: DeliveryWorkItemProof });
    el.recordId = "a01";
    document.body.appendChild(el);
    if (data) {
        getProof.emit(data);
    } else {
        getProof.error();
    }
    await Promise.resolve();
    return el.shadowRoot;
}
const status = (root) => root.querySelector(".proof-status").textContent;

describe("c-delivery-work-item-proof", () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
    });

    it("shows both pictures, the summary and the check date", async () => {
        const root = await mount({ before: PIC(1), after: PIC(2), summary: "Tests passed", checkedAt: "2026-12-27T17:00:00.000Z" });
        const srcs = [...root.querySelectorAll("img")].map((i) => i.getAttribute("src"));
        expect(srcs).toEqual(["/sfc/servlet.shepherd/version/download/0681", "/sfc/servlet.shepherd/version/download/0682"]);
        expect(root.querySelector(".proof-summary").textContent).toBe("Tests passed");
        expect(status(root)).toContain("by someone who did not build it");
    });

    it("names the missing picture and says it was not checked", async () => {
        const root = await mount({ after: PIC(2) });
        expect(root.querySelectorAll("img")).toHaveLength(1);
        expect(root.querySelector(".proof-missing").textContent).toBe("No picture yet");
        expect(status(root)).toBe("Not checked by anyone else yet");
    });

    it("says no proof yet", async () => {
        const root = await mount({});
        expect(status(root)).toBe("No proof yet");
        expect(root.querySelector(".proof-empty")).not.toBeNull();
    });

    it("says when proof cannot load", async () => {
        const root = await mount(null);
        expect(status(root)).toContain("could not be loaded");
        expect(root.querySelector(".proof-empty")).toBeNull();
    });
});
