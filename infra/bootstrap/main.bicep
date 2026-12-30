// One-time setup, deployed by hand by the subscription owner. See docs/GO-LIVE.md.
targetScope = 'subscription'

param location string

@description('GitHub subject of the repo whose pull requests get previews.')
param previewSubject string = 'repo:denis0bej@188545922/az-preview-demo-app@1518448702:environment:preview'

@description('GitHub subject of the nightly cleanup in this repo.')
param janitorSubject string = 'repo:denis0bej@188545922/az-preview-env@1498125331:environment:janitor'

@description('Email address for cost alerts. Leave empty to skip the budget.')
param alertEmail string = ''

param budgetStart string = utcNow('yyyy-MM-01')

resource group 'Microsoft.Resources/resourceGroups@2024-03-01' = {
  name: 'rg-preview-platform'
  location: location
}

module identity 'identity.bicep' = {
  scope: group
  name: 'identity'
  params: {
    location: location
    previewSubject: previewSubject
    janitorSubject: janitorSubject
  }
}

var contributorRoleId = 'b24988ac-6180-42a0-ab88-20f7382dd24c'

// Subscription scope is needed because the identity creates resource groups.
resource contributor 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(subscription().id, 'preview-env', contributorRoleId)
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', contributorRoleId)
    principalId: identity.outputs.principalId
    principalType: 'ServicePrincipal'
  }
}

resource budget 'Microsoft.Consumption/budgets@2023-11-01' = if (!empty(alertEmail)) {
  name: 'preview-env'
  properties: {
    category: 'Cost'
    amount: 50
    timeGrain: 'Monthly'
    timePeriod: { startDate: budgetStart }
    notifications: {
      at20Dollars: {
        enabled: true
        operator: 'GreaterThan'
        threshold: 40
        contactEmails: [alertEmail]
      }
      at50Dollars: {
        enabled: true
        operator: 'GreaterThan'
        threshold: 100
        contactEmails: [alertEmail]
      }
    }
  }
}

output AZURE_CLIENT_ID string = identity.outputs.clientId
output AZURE_TENANT_ID string = subscription().tenantId
output AZURE_SUBSCRIPTION_ID string = subscription().subscriptionId
