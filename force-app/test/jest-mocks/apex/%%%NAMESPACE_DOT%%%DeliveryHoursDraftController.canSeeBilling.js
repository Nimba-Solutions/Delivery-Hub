/**
 * Wire adapter mock for DeliveryHoursDraftController.canSeeBilling.
 * Used by the suggested hours jest tests.
 */
const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');

const canSeeBilling = createApexTestWireAdapter(jest.fn());
module.exports = { default: canSeeBilling };
