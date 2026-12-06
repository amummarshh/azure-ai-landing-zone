// Windows Server jumpbox in the spoke for testing private endpoints. No public IP: connect through Bastion. The VM
// shuts down every evening to save cost, and installs the Azure CLI, PowerShell 7 and Git on first boot.
targetScope = 'resourceGroup'

@description('VM name, max 15 characters.')
@maxLength(15)
param vmName string

@description('Region.')
param location string = resourceGroup().location

@description('Tags.')
param tags object = {}

@description('Resource ID of the jumpbox subnet.')
param subnetId string

@description('VM size.')
param vmSize string = 'Standard_D2as_v6'

@description('OS disk type. New VM: StandardSSD_LRS. Existing VM: the deploy script passes the current disk type, because Azure refuses to change it through the VM (an automation may have changed it, for example to Standard_LRS while the VM was stopped).')
param osDiskType string = 'StandardSSD_LRS'

@description('Local administrator name.')
param adminUsername string

@secure()
@description('Local administrator password. Pass it at deployment time; never commit it.')
param adminPassword string

@description('Daily auto-shutdown time, 24-hour HHmm, in the time zone below.')
param shutdownTime string = '1900'

@description('Windows time zone ID for auto-shutdown.')
param shutdownTimeZone string = 'Eastern Standard Time'

resource nic 'Microsoft.Network/networkInterfaces@2024-05-01' = {
  name: 'nic-${vmName}'
  location: location
  tags: tags
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig'
        properties: {
          privateIPAllocationMethod: 'Dynamic'
          subnet: {
            id: subnetId
          }
        }
      }
    ]
  }
}

resource vm 'Microsoft.Compute/virtualMachines@2024-07-01' = {
  name: vmName
  location: location
  tags: tags
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    hardwareProfile: {
      vmSize: vmSize
    }
    osProfile: {
      computerName: vmName
      adminUsername: adminUsername
      adminPassword: adminPassword
      windowsConfiguration: {
        enableAutomaticUpdates: true
        patchSettings: {
          patchMode: 'AutomaticByPlatform'
        }
      }
    }
    securityProfile: {
      securityType: 'TrustedLaunch'
      uefiSettings: {
        secureBootEnabled: true
        vTpmEnabled: true
      }
    }
    storageProfile: {
      imageReference: {
        publisher: 'MicrosoftWindowsServer'
        offer: 'WindowsServer'
        sku: '2022-datacenter-azure-edition'
        version: 'latest'
      }
      osDisk: {
        createOption: 'FromImage'
        managedDisk: {
          storageAccountType: osDiskType
        }
        deleteOption: 'Delete'
      }
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: nic.id
          properties: {
            deleteOption: 'Delete'
          }
        }
      ]
    }
    diagnosticsProfile: {
      bootDiagnostics: {
        enabled: true
      }
    }
  }
}

resource tools 'Microsoft.Compute/virtualMachines/extensions@2024-07-01' = {
  parent: vm
  name: 'install-tools'
  location: location
  properties: {
    publisher: 'Microsoft.Compute'
    type: 'CustomScriptExtension'
    typeHandlerVersion: '1.10'
    autoUpgradeMinorVersion: true
    protectedSettings: {
      // Runs under cmd.exe. Each download is a plain PowerShell call with no nested quotes; the trailing exit /b 0
      // keeps a blocked download (for example by the firewall) from failing the whole deployment.
      commandToExecute: 'cmd /c "powershell -NoProfile -ExecutionPolicy Bypass -Command Invoke-WebRequest -UseBasicParsing -Uri https://aka.ms/installazurecliwindowsx64 -OutFile C:\\azcli.msi && start /wait msiexec /i C:\\azcli.msi /quiet /norestart && powershell -NoProfile -ExecutionPolicy Bypass -Command Invoke-WebRequest -UseBasicParsing -Uri https://github.com/PowerShell/PowerShell/releases/download/v7.4.6/PowerShell-7.4.6-win-x64.msi -OutFile C:\\pwsh.msi && start /wait msiexec /i C:\\pwsh.msi /quiet /norestart && powershell -NoProfile -ExecutionPolicy Bypass -Command Invoke-WebRequest -UseBasicParsing -Uri https://github.com/git-for-windows/git/releases/download/v2.56.1.windows.2/Git-2.56.1.2-64-bit.exe -OutFile C:\\git.exe && start /wait C:\\git.exe /VERYSILENT /NORESTART /NOCANCEL /SP- & exit /b 0"'
    }
  }
}

resource shutdown 'Microsoft.DevTestLab/schedules@2018-09-15' = {
  name: 'shutdown-computevm-${vmName}'
  location: location
  tags: tags
  properties: {
    status: 'Enabled'
    taskType: 'ComputeVmShutdownTask'
    dailyRecurrence: {
      time: shutdownTime
    }
    timeZoneId: shutdownTimeZone
    targetResourceId: vm.id
  }
}

output vmId string = vm.id
output privateIp string = nic.properties.ipConfigurations[0].properties.privateIPAddress
