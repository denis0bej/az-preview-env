param location string
param previewSubject string
param janitorSubject string

var issuer = 'https://token.actions.githubusercontent.com'
var audiences = ['api://AzureADTokenExchange']

resource identity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: 'id-preview-env'
  location: location
}

resource preview 'Microsoft.ManagedIdentity/userAssignedIdentities/federatedIdentityCredentials@2023-01-31' = {
  parent: identity
  name: 'github-preview'
  properties: { issuer: issuer, subject: previewSubject, audiences: audiences }
}

resource janitor 'Microsoft.ManagedIdentity/userAssignedIdentities/federatedIdentityCredentials@2023-01-31' = {
  parent: identity
  name: 'github-janitor'
  properties: { issuer: issuer, subject: janitorSubject, audiences: audiences }
  // Azure rejects two credentials created at the same time on one identity.
  dependsOn: [preview]
}

output clientId string = identity.properties.clientId
output principalId string = identity.properties.principalId
