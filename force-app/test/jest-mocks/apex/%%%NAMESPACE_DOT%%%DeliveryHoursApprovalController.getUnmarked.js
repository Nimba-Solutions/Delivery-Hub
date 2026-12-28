/**
 * Wire adapter mock for DeliveryHoursApprovalController.getUnmarked.
 * Used by the Billing tab jest tests.
 */
const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');

const getUnmarked = createApexTestWireAdapter(jest.fn());
module.exports = { default: getUnmarked };
