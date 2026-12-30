// Template 2: public web app plus PostgreSQL that is reachable only through
// a private endpoint in the preview's own VNet.
param location string = resourceGroup().location
param prNumber string

@secure()
@minLength(16)
@description('Letters and digits only, because it goes into a connection string.')
param databasePassword string

var tags = resourceGroup().tags
var adminLogin = 'previewadmin'
var databaseName = 'guestbook'

module network '../modules/network.bicep' = {
  name: 'network'
  params: { location: location, tags: tags, withDatabase: true }
}

module postgres '../modules/postgres.bicep' = {
  name: 'postgres'
  params: {
    location: location
    tags: tags
    adminLogin: adminLogin
    adminPassword: databasePassword
    databaseName: databaseName
  }
}

module privateEndpoint '../modules/private-endpoint.bicep' = {
  name: 'private-endpoint'
  params: {
    location: location
    tags: tags
    vnetId: network.outputs.vnetId
    dataSubnetId: network.outputs.dataSubnetId
    postgresServerId: postgres.outputs.serverId
  }
}

module web '../modules/appservice.bicep' = {
  name: 'web'
  params: {
    location: location
    tags: tags
    appSubnetId: network.outputs.appSubnetId
    prNumber: prNumber
    databaseUrl: 'postgres://${adminLogin}:${databasePassword}@${postgres.outputs.host}:5432/${databaseName}?sslmode=verify-full'
  }
  // The app looks up the database at startup, so private DNS must exist first.
  dependsOn: [privateEndpoint]
}

output appName string = web.outputs.appName
output url string = web.outputs.url
