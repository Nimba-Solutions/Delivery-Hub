/**
 * Wire adapter mock for DeliveryOwedLaterController.getOwedLater.
 * Used by the Billing tab jest tests.
 */
const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');

const getOwedLater = createApexTestWireAdapter(jest.fn());
module.exports = { default: getOwedLater };
