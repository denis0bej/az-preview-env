// Template 1: public web app with VNet integration, no database.
param location string = resourceGroup().location
param prNumber string

var tags = resourceGroup().tags

module network '../modules/network.bicep' = {
  name: 'network'
  params: { location: location, tags: tags, withDatabase: false }
}

module web '../modules/appservice.bicep' = {
  name: 'web'
  params: {
    location: location
    tags: tags
    appSubnetId: network.outputs.appSubnetId
    prNumber: prNumber
    databaseUrl: ''
  }
}

output appName string = web.outputs.appName
output url string = web.outputs.url
