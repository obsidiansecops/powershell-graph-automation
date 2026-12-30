#Requires -Version 7.0
<#
.SYNOPSIS
    Exports Microsoft Intune managed device inventory to CSV.

.DESCRIPTION
    Connects to Microsoft Graph with the least-privilege DeviceManagementManagedDevices.Read.All scope
    and retrieves Intune managed devices. Results can be filtered by operating system, ownership, and
    a Graph OData filter. The script is read-only.

    Graph permissions:
      Delegated or application: DeviceManagementManagedDevices.Read.All

.PARAMETER OutputPath
    CSV destination. Defaults to a timestamped file in the current directory.

.PARAMETER OperatingSystem
    Optional operating system filter applied after retrieval, for example Windows, iOS, or Android.

.PARAMETER OwnerType
    Optional ownership filter. Valid values are company, personal, or unknown.

.PARAMETER Filter
    Optional Graph OData filter passed to Get-MgDeviceManagementManagedDevice.

.PARAMETER TenantId
    Optional tenant ID or domain, for example contoso.onmicrosoft.com.

.PARAMETER ClientId
    Application (client) ID for certificate-based app-only authentication.

.PARAMETER CertificateThumbprint
    Certificate thumbprint used with ClientId.

.PARAMETER UseDeviceCode
    Use device code authentication instead of an interactive browser prompt.

.PARAMETER LogPath
    Optional log file path.

.EXAMPLE
    .\Get-IntuneManagedDeviceInventory.ps1 -OutputPath .\Reports\IntuneDevices.csv

    Exports all managed devices after an interactive Graph sign-in.

.EXAMPLE
    .\Get-IntuneManagedDeviceInventory.ps1 -OperatingSystem Windows -OwnerType company -TenantId 'contoso.onmicrosoft.com'

    Exports corporate Windows devices from the Contoso tenant.

.NOTES
    Test in a lab tenant before running against production. Intune RBAC still applies to the signed-in account.
#>
[CmdletBinding()]
param(
    [string]$OutputPath,

    [string]$OperatingSystem,

    [ValidateSet('company', 'personal', 'unknown')]
    [string]$OwnerType,

    [string]$Filter,

    [string]$TenantId,

    [string]$ClientId,

    [string]$CertificateThumbprint,

    [switch]$UseDeviceCode,

    [string]$LogPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$moduleManifest = Join-Path -Path $PSScriptRoot -ChildPath '..\Modules\GraphPortfolio.psd1'
Import-Module -Name $moduleManifest -Force -ErrorAction Stop

if ($LogPath) {
    Write-GraphPortfolioLog -Message 'Starting Intune managed device inventory export.' -LogPath $LogPath
}

try {
    Import-GraphPortfolioModule -Name 'Microsoft.Graph.DeviceManagement'

    $connectParams = @{
        Scopes = @('DeviceManagementManagedDevices.Read.All')
    }
    foreach ($name in @('TenantId', 'ClientId', 'CertificateThumbprint')) {
        if ($PSBoundParameters.ContainsKey($name) -and -not [string]::IsNullOrWhiteSpace($PSBoundParameters[$name])) {
            $connectParams[$name] = $PSBoundParameters[$name]
        }
    }
    if ($UseDeviceCode) { $connectParams['UseDeviceCode'] = $true }

    Connect-GraphPortfolio @connectParams | Out-Null

    $graphParams = @{
        All      = $true
        Property = @(
            'id', 'deviceName', 'managedDeviceName', 'operatingSystem', 'osVersion', 'serialNumber',
            'manufacturer', 'model', 'userPrincipalName', 'userDisplayName', 'emailAddress',
            'complianceState', 'managementState', 'managedDeviceOwnerType', 'deviceEnrollmentType',
            'enrolledDateTime', 'lastSyncDateTime', 'isEncrypted', 'azureADDeviceId', 'azureADRegistered',
            'jailBroken', 'deviceRegistrationState', 'totalStorageSpaceInBytes', 'freeStorageSpaceInBytes'
        )
    }
    if (-not [string]::IsNullOrWhiteSpace($Filter)) {
        $graphParams['Filter'] = $Filter
    }

    Write-GraphPortfolioLog -Message 'Retrieving managed devices from Microsoft Graph.'
    $devices = @(Get-MgDeviceManagementManagedDevice @graphParams)

    if (-not [string]::IsNullOrWhiteSpace($OperatingSystem)) {
        $devices = @($devices | Where-Object { $_.OperatingSystem -like $OperatingSystem })
    }
    if (-not [string]::IsNullOrWhiteSpace($OwnerType)) {
        $devices = @($devices | Where-Object { [string]$_.ManagedDeviceOwnerType -eq $OwnerType })
    }

    $report = foreach ($device in $devices) {
        [pscustomobject]@{
            DeviceName            = $device.DeviceName
            ManagedDeviceName     = $device.ManagedDeviceName
            OperatingSystem       = $device.OperatingSystem
            OsVersion             = $device.OsVersion
            SerialNumber          = $device.SerialNumber
            Manufacturer          = $device.Manufacturer
            Model                 = $device.Model
            UserPrincipalName     = $device.UserPrincipalName
            UserDisplayName       = $device.UserDisplayName
            EmailAddress          = $device.EmailAddress
            ComplianceState       = $device.ComplianceState
            ManagementState       = $device.ManagementState
            OwnerType             = $device.ManagedDeviceOwnerType
            EnrollmentType        = $device.DeviceEnrollmentType
            EnrolledDateTime      = $device.EnrolledDateTime
            LastSyncDateTime      = $device.LastSyncDateTime
            IsEncrypted           = $device.IsEncrypted
            AzureAdDeviceId       = $device.AzureAdDeviceId
            AzureAdRegistered     = $device.AzureAdRegistered
            JailBroken            = $device.JailBroken
            DeviceRegistrationState = $device.DeviceRegistrationState
            TotalStorageGb        = if ($device.TotalStorageSpaceInBytes) { [math]::Round($device.TotalStorageSpaceInBytes / 1GB, 2) } else { $null }
            FreeStorageGb         = if ($device.FreeStorageSpaceInBytes) { [math]::Round($device.FreeStorageSpaceInBytes / 1GB, 2) } else { $null }
            ManagedDeviceId       = $device.Id
        }
    }

    if ([string]::IsNullOrWhiteSpace($OutputPath)) {
        $OutputPath = Get-GraphPortfolioDefaultOutputPath -Prefix 'IntuneManagedDevices'
    }

    $report | Export-GraphPortfolioCsv -Path $OutputPath -PassThru
}
catch {
    Write-GraphPortfolioLog -Level Error -Message "Managed device inventory failed: $($_.Exception.Message)"
    throw
}
