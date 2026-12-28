/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Jest coverage for deliveryWorkItemWaits: waiting, holding up,
 *               ready to start, finished blockers left out, long lists, and
 *               nothing at all.
 * @author       Cloud Nimbus LLC
 */
import { createElement } from "lwc";
import { refreshApex } from "@salesforce/apex";
import { CurrentPageReference } from "lightning/navigation";
import { getRecord } from "lightning/uiRecordApi";
import DeliveryWorkItemWaits from "c/deliveryWorkItemWaits";
import getDependencies from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryWorkItemDependenciesController.getDependencies";

const dep = (n, finished = false) => ({ id: `a0${n}`, name: `T-${n}`, title: `Item ${n}`, stage: finished ? "Done" : "In Development", finished });

async function lines(data) {
    const el = createElement("c-delivery-work-item-waits", { is: DeliveryWorkItemWaits });
    el.recordId = "a00";
    document.body.appendChild(el);
    if (data) {
        getDependencies.emit(data);
    } else {
        getDependencies.error();
    }
    await Promise.resolve();
    return [...el.shadowRoot.querySelectorAll("p")].map((p) => p.textContent.replace(/\s+/g, " ").trim());
}

jest.mock("@salesforce/apex", () => ({ refreshApex: jest.fn(() => Promise.resolve()) }), { virtual: true });

describe("c-delivery-work-item-waits", () => {
    afterEach(() => {
        jest.clearAllMocks();
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
    });

    it("names what it waits on and what it holds up", async () => {
        const out = await lines({ blockedBy: [dep(1), dep(2, true)], blocking: [dep(3)], notStarted: true });
        expect(out).toEqual(["Waiting on 1 item:Item 1 (In Development)", "Holding up 1 item:Item 3"]);
    });

    it("says ready once every blocker is finished", async () => {
        const out = await lines({ blockedBy: [dep(1, true)], blocking: [], notStarted: true });
        expect(out[0]).toContain("Ready to start");
    });

    it("does not say ready when the item has already begun", async () => {
        expect(await lines({ blockedBy: [dep(1, true)], blocking: [], notStarted: false })).toEqual([]);
    });

    it("ignores links that are only for information", async () => {
        const related = { ...dep(1), type: "Relates To" };
        expect(await lines({ blockedBy: [related], blocking: [related], notStarted: true })).toEqual([]);
    });

    it("says nothing on a finished item", async () => {
        expect(await lines({ blockedBy: [dep(1)], blocking: [dep(2)], notStarted: false, isFinished: true })).toEqual([]);
    });

    it("shortens long lists", async () => {
        const out = await lines({ blockedBy: [1, 2, 3, 4, 5].map((n) => dep(n)), blocking: [], notStarted: true });
        expect(out[0]).toContain("Waiting on 5 items:");
        expect(out[0]).toContain("and 2 more");
        expect(out[0]).not.toContain("Item 4");
    });

    it("looks again when you come back to the page or the stage changes", async () => {
        await lines({ blockedBy: [dep(1)], blocking: [], notStarted: true });
        const at = (value) => ({ fields: { StageNamePk__c: { value } } });
        getRecord.emit(at("Ready for Development"));
        refreshApex.mockClear();
        getRecord.emit(at("Ready for Development"));
        expect(refreshApex).not.toHaveBeenCalled();
        getRecord.emit(at("Done"));
        expect(refreshApex).toHaveBeenCalledTimes(1);
        CurrentPageReference.emit({ type: "standard__recordPage" });
        expect(refreshApex).toHaveBeenCalledTimes(2);
    });

    it("says when the client isn't known, until an offer goes out", async () => {
        const show = async (client, stage, { approved = null, notStarted = true } = {}) => {
            const el = createElement("c-delivery-work-item-waits", { is: DeliveryWorkItemWaits });
            el.recordId = "a00";
            document.body.appendChild(el);
            const v = (value) => ({ value });
            getRecord.emit({ fields: { StageNamePk__c: v(stage), ClientNetworkEntityLookup__c: v(client), ClientPreApprovedHoursNumber__c: v(approved), SentBackReasonTxt__c: v(null) } });
            getDependencies.emit({ blockedBy: [], blocking: [], notStarted });
            await Promise.resolve();
            return el.shadowRoot.textContent;
        };
        expect(await show(null, "Backlog")).toContain("Client not known.");
        expect(await show(null, "Ready for Sizing")).toContain("Client not known.");
        expect(await show("a11", "Backlog")).toBe("");
        expect(await show(null, "Ready for Final Approval")).toBe("");
        expect(await show(null, "Ready for Development", { approved: 6 })).toBe("");
        expect(await show(null, "In Development", { notStarted: false })).toBe("");
    });

    it("puts the reason on top when the item was sent back", async () => {
        const el = createElement("c-delivery-work-item-waits", { is: DeliveryWorkItemWaits });
        el.recordId = "a00";
        document.body.appendChild(el);
        const v = (value) => ({ value });
        getRecord.emit({ fields: { StageNamePk__c: v("In Development"), SentBackReasonTxt__c: v("The date can be in the past"), SentBackByTxt__c: v("Client Approver"), SentBackDateTime__c: v("2026-12-27T12:00:00Z") } });
        getDependencies.emit({ blockedBy: [dep(1)], blocking: [], notStarted: false });
        await Promise.resolve();
        const out = [...el.shadowRoot.querySelectorAll("p")].map((p) => p.textContent.replace(/\s+/g, " ").trim());
        expect(out[0]).toMatch(/^Sent back .+ by Client Approver: ?The date can be in the past$/);
        expect(out[1]).toContain("Waiting on 1 item");
    });

    it("shows nothing without dependencies", async () => {
        expect(await lines({ blockedBy: [], blocking: [], notStarted: true })).toEqual([]);
    });

    it("says when it cannot load", async () => {
        expect((await lines(null))[0]).toContain("could not be loaded");
    });
});
