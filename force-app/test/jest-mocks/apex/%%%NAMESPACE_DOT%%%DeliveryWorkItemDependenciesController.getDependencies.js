/**
 * Wire adapter mock for DeliveryWorkItemDependenciesController.getDependencies.
 */
const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');

const getDependencies = createApexTestWireAdapter(jest.fn());
module.exports = { default: getDependencies };
