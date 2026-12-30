#Requires -Version 7.0
<#
.SYNOPSIS
    Lists Windows Autopilot device identities from Microsoft Intune.

.DESCRIPTION
    Retrieves Autopilot device records, including serial number, group tag, enrollment state, and
    assigned user. Optional filters limit the export by group tag or enrollment state. The script is
    read-only.

    Graph permissions:
      Delegated or application: DeviceManagementServiceConfig.Read.All

.PARAMETER OutputPath
    CSV destination. Defaults to a timestamped file in the current directory.

.PARAMETER GroupTag
    Optional group tag filter. Matching is case-insensitive.

.PARAMETER EnrollmentState
    Optional enrollment state filter. Valid values are unknown, enrolled, pendingReset, failed, notContacted.

.PARAMETER SerialNumber
    Optional serial number filter. Matching is case-insensitive and supports wildcards.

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
    .\Get-IntuneAutopilotDevice.ps1 -OutputPath .\Reports\AutopilotDevices.csv

    Exports all Autopilot device identities.

.EXAMPLE
    .\Get-IntuneAutopilotDevice.ps1 -GroupTag 'Kiosk' -EnrollmentState notContacted

    Exports Autopilot devices tagged Kiosk that have not contacted Intune.

.NOTES
    Test in a lab tenant before running against production.
#>
[CmdletBinding()]
param(
    [string]$OutputPath,

    [string]$GroupTag,

    [ValidateSet('unknown', 'enrolled', 'pendingReset', 'failed', 'notContacted')]
    [string]$EnrollmentState,

    [string]$SerialNumber,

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
    Write-GraphPortfolioLog -Message 'Starting Autopilot device listing.' -LogPath $LogPath
}

try {
    Import-GraphPortfolioModule -Name 'Microsoft.Graph.DeviceManagement.Enrollment'

    $connectParams = @{
        Scopes = @('DeviceManagementServiceConfig.Read.All')
    }
    foreach ($name in @('TenantId', 'ClientId', 'CertificateThumbprint')) {
        if ($PSBoundParameters.ContainsKey($name) -and -not [string]::IsNullOrWhiteSpace($PSBoundParameters[$name])) {
            $connectParams[$name] = $PSBoundParameters[$name]
        }
    }
    if ($UseDeviceCode) { $connectParams['UseDeviceCode'] = $true }

    Connect-GraphPortfolio @connectParams | Out-Null

    Write-GraphPortfolioLog -Message 'Retrieving Windows Autopilot device identities.'
    $devices = @(Get-MgDeviceManagementWindowsAutopilotDeviceIdentity -All)

    if (-not [string]::IsNullOrWhiteSpace($GroupTag)) {
        $devices = @($devices | Where-Object { $_.GroupTag -eq $GroupTag })
    }
    if (-not [string]::IsNullOrWhiteSpace($EnrollmentState)) {
        $devices = @($devices | Where-Object { [string]$_.EnrollmentState -eq $EnrollmentState })
    }
    if (-not [string]::IsNullOrWhiteSpace($SerialNumber)) {
        $devices = @($devices | Where-Object { $_.SerialNumber -like $SerialNumber })
    }

    $report = foreach ($device in $devices) {
        [pscustomobject]@{
            SerialNumber           = $device.SerialNumber
            Manufacturer           = $device.Manufacturer
            Model                  = $device.Model
            GroupTag               = $device.GroupTag
            DisplayName            = $device.DisplayName
            EnrollmentState        = $device.EnrollmentState
            LastContactedDateTime  = $device.LastContactedDateTime
            UserPrincipalName      = $device.UserPrincipalName
            AddressableUserName    = $device.AddressableUserName
            PurchaseOrderIdentifier = $device.PurchaseOrderIdentifier
            AzureAdDeviceId        = $device.AzureActiveDirectoryDeviceId
            ManagedDeviceId        = $device.ManagedDeviceId
            AutopilotDeviceId      = $device.Id
        }
    }

    if ([string]::IsNullOrWhiteSpace($OutputPath)) {
        $OutputPath = Get-GraphPortfolioDefaultOutputPath -Prefix 'IntuneAutopilotDevices'
    }

    Write-GraphPortfolioLog -Message "Found $(@($report).Count) Autopilot device(s)."
    $report | Export-GraphPortfolioCsv -Path $OutputPath -PassThru
}
catch {
    Write-GraphPortfolioLog -Level Error -Message "Autopilot device listing failed: $($_.Exception.Message)"
    throw
}
