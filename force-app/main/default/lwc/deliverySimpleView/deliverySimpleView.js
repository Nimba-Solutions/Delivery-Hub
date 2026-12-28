/**
 * @name         Delivery Hub
 * @license      BSL 1.1 — See LICENSE.md
 * @description  One switch in Settings: only the screens the main loop needs, or
 *               everything. Hidden screens are not deleted.
 * @author       Cloud Nimbus LLC
 */
import { LightningElement, wire } from "lwc";
import { refreshApex } from "@salesforce/apex";
import isOn from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliverySimpleViewController.isOn";
import setOn from "@salesforce/apex/%%%NAMESPACE_DOT%%%DeliverySimpleViewController.setOn";

export default class DeliverySimpleView extends LightningElement {
    on = null;
    isSaving = false;
    error = "";
    wiredResult;

    @wire(isOn)
    wiredOn(result) {
        this.wiredResult = result;
        if (result.data === true || result.data === false) {
            this.on = result.data;
        } else if (result.error) {
            this.error = "This could not be loaded. Refresh the page to try again.";
        }
    }

    get isLoaded() {
        return this.on !== null;
    }

    get waiting() {
        return this.error || "Loading...";
    }

    get word() {
        return this.on ? "on" : "off";
    }

    get explain() {
        return this.on
            ? "Everyone sees only what it takes to ask for work, approve it, do it, log hours, invoice and get paid. Nothing is deleted."
            : "Everything shows, except what you hid one by one.";
    }

    get button() {
        return this.on ? "Show everything" : "Show only what the loop needs";
    }

    handlePress() {
        this.isSaving = true;
        this.error = "";
        setOn({ turnOn: !this.on })
            .then((now) => {
                this.on = now;
                return refreshApex(this.wiredResult);
            })
            .catch((err) => {
                this.error = (err && err.body && err.body.message) || "Nothing was changed. Refresh the page and try again.";
            })
            .finally(() => {
                this.isSaving = false;
            });
    }
}
