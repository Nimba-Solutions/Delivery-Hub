/**
 * Wire adapter mock for DeliveryHoursDraftController.getOpenDrafts.
 * Used by the suggested hours jest tests.
 */
const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');

const getOpenDrafts = createApexTestWireAdapter(jest.fn());
module.exports = { default: getOpenDrafts };
