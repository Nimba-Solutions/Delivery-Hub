/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  Proof panel on the work item page: before and after pictures
 *               side by side and how the work was checked. Says "No proof yet"
 *               when there is none, so nobody assumes.
 * @author       Cloud Nimbus LLC
 */
import { LightningElement, api, wire } from "lwc";
import { NavigationMixin } from "lightning/navigation";
import getProof from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliveryWorkItemProofController.getProof";

const FILE_URL = "/sfc/servlet.shepherd/version/download/";

export default class DeliveryWorkItemProof extends NavigationMixin(LightningElement) {
    @api recordId;
    proof;
    loadFailed = false;

    @wire(getProof, { workItemId: "$recordId" })
    wiredProof({ data, error }) {
        if (data) {
            this.proof = data;
            this.loadFailed = false;
        } else if (error) {
            this.proof = undefined;
            this.loadFailed = true;
        }
    }

    get summary() {
        return this.proof ? this.proof.summary : null;
    }

    get hasAnything() {
        return Boolean(this.proof && (this.proof.before || this.proof.after || this.proof.summary));
    }

    get isEmpty() {
        return Boolean(this.proof) && !this.hasAnything;
    }

    get statusText() {
        if (this.loadFailed) {
            return "Proof could not be loaded. Refresh the page to try again.";
        }
        if (!this.proof) {
            return "Loading...";
        }
        if (!this.hasAnything) {
            return "No proof yet";
        }
        if (!this.proof.checkedAt) {
            return "Not checked by anyone else yet";
        }
        const day = new Date(this.proof.checkedAt).toLocaleDateString(undefined, { day: "numeric", month: "short", year: "numeric" });
        return `Checked ${day} by someone who did not build it`;
    }

    get pictures() {
        return [this._picture("Before", this.proof.before), this._picture("After", this.proof.after)];
    }

    _picture(label, pic) {
        return pic
            ? { label, documentId: pic.documentId, url: FILE_URL + pic.versionId, alt: `${label}: ${pic.title}. Select to enlarge.` }
            : { label };
    }

    handleOpen(event) {
        this[NavigationMixin.Navigate]({
            type: "standard__namedPage",
            attributes: { pageName: "filePreview" },
            state: { selectedRecordId: event.currentTarget.dataset.id }
        });
    }
}
