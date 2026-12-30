param location string
param tags object

@description('Adds the subnet that holds the database private endpoint.')
param withDatabase bool

// Every PR reuses these ranges. That is safe because the VNets are never connected.
var vnetPrefix = '10.20.0.0/24'
var appPrefix = '10.20.0.0/27'
var dataPrefix = '10.20.0.32/27'

// This NSG filters only the app's outbound traffic. Visitors reach the web app
// through its public endpoint, which never passes through this subnet.
resource appNsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: 'nsg-app'
  location: location
  tags: tags
  properties: {
    securityRules: withDatabase
      ? [
          {
            name: 'AllowPostgresToData'
            properties: {
              priority: 100
              direction: 'Outbound'
              access: 'Allow'
              protocol: 'Tcp'
              sourceAddressPrefix: appPrefix
              sourcePortRange: '*'
              destinationAddressPrefix: dataPrefix
              destinationPortRange: '5432'
            }
          }
          {
            name: 'DenyOtherToData'
            properties: {
              priority: 200
              direction: 'Outbound'
              access: 'Deny'
              protocol: '*'
              sourceAddressPrefix: '*'
              sourcePortRange: '*'
              destinationAddressPrefix: dataPrefix
              destinationPortRange: '*'
            }
          }
        ]
      : []
  }
}

resource dataNsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = if (withDatabase) {
  name: 'nsg-data'
  location: location
  tags: tags
  properties: {
    securityRules: [
      {
        name: 'AllowPostgresFromApp'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: appPrefix
          sourcePortRange: '*'
          destinationAddressPrefix: dataPrefix
          destinationPortRange: '5432'
        }
      }
      {
        name: 'DenyOtherVnetInbound'
        properties: {
          priority: 4000
          direction: 'Inbound'
          access: 'Deny'
          protocol: '*'
          sourceAddressPrefix: 'VirtualNetwork'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '*'
        }
      }
    ]
  }
}

var appSubnet = {
  name: 'snet-app'
  properties: {
    addressPrefix: appPrefix
    networkSecurityGroup: { id: appNsg.id }
    delegations: [
      {
        name: 'app-service'
        properties: { serviceName: 'Microsoft.Web/serverFarms' }
      }
    ]
  }
}

var dataSubnet = {
  name: 'snet-data'
  properties: {
    addressPrefix: dataPrefix
    networkSecurityGroup: { id: dataNsg.id }
    // Without this, the NSG is ignored for private endpoints.
    privateEndpointNetworkPolicies: 'Enabled'
  }
}

resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: 'vnet-preview'
  location: location
  tags: tags
  properties: {
    addressSpace: { addressPrefixes: [vnetPrefix] }
    subnets: withDatabase ? [appSubnet, dataSubnet] : [appSubnet]
  }
}

output vnetId string = vnet.id
output appSubnetId string = '${vnet.id}/subnets/snet-app'
output dataSubnetId string = withDatabase ? '${vnet.id}/subnets/snet-data' : ''
