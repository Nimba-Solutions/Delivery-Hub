/**
 * Wire adapter mock for DeliveryPlanController.getClients.
 * Used by the plan builder jest tests.
 */
const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');

const getClients = createApexTestWireAdapter(jest.fn());
module.exports = { default: getClients };
