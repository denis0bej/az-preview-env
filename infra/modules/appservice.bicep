param location string
param tags object
param appSubnetId string
param prNumber string

@secure()
@description('PostgreSQL connection string. Empty runs the app in stateless mode.')
param databaseUrl string

var suffix = uniqueString(resourceGroup().id)

resource plan 'Microsoft.Web/serverfarms@2024-04-01' = {
  name: 'plan-${suffix}'
  location: location
  tags: tags
  kind: 'linux'
  // B1 is the cheapest tier that supports VNet integration.
  sku: { name: 'B1', tier: 'Basic' }
  properties: { reserved: true }
}

resource app 'Microsoft.Web/sites@2024-04-01' = {
  name: 'app-${suffix}'
  location: location
  tags: tags
  kind: 'app,linux'
  properties: {
    serverFarmId: plan.id
    httpsOnly: true
    virtualNetworkSubnetId: appSubnetId
    siteConfig: {
      linuxFxVersion: 'NODE|24-lts'
      appCommandLine: 'node src/server.js'
      alwaysOn: true
      http20Enabled: true
      ftpsState: 'Disabled'
      minTlsVersion: '1.2'
      healthCheckPath: '/healthz'
      appSettings: concat(
        [
          { name: 'PR_NUMBER', value: prNumber }
          // The workflow uploads a finished package, so Azure must not build it again.
          { name: 'SCM_DO_BUILD_DURING_DEPLOYMENT', value: 'false' }
        ],
        empty(databaseUrl) ? [] : [{ name: 'DATABASE_URL', value: databaseUrl }]
      )
    }
  }
}

// Turn off password-based publishing. The workflow deploys with its Azure sign-in.
resource noFtpPasswords 'Microsoft.Web/sites/basicPublishingCredentialsPolicies@2024-04-01' = {
  parent: app
  name: 'ftp'
  properties: { allow: false }
}

resource noScmPasswords 'Microsoft.Web/sites/basicPublishingCredentialsPolicies@2024-04-01' = {
  parent: app
  name: 'scm'
  properties: { allow: false }
}

output appName string = app.name
output url string = 'https://${app.properties.defaultHostName}'
