/**
 * Wire adapter mock for DeliveryDraftItemController.getOpenDrafts.
 * Used by the triage queue jest tests.
 */
const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');

const getOpenDrafts = createApexTestWireAdapter(jest.fn());
module.exports = { default: getOpenDrafts };
