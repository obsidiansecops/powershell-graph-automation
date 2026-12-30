#Requires -Version 7.0
<#
.SYNOPSIS
    Reports Intune devices that are not compliant.

.DESCRIPTION
    Retrieves managed devices from Microsoft Graph and returns those whose compliance state is not
    compliant. By default the report includes noncompliant, inGracePeriod, conflict, error, and unknown
    states. The script is read-only.

    Graph permissions:
      Delegated or application: DeviceManagementManagedDevices.Read.All

.PARAMETER OutputPath
    CSV destination. Defaults to a timestamped file in the current directory.

.PARAMETER ExcludeInGracePeriod
    Exclude devices that are currently in the compliance grace period.

.PARAMETER ComplianceState
    Optional list of compliance states to include. Defaults to noncompliant, inGracePeriod, conflict, error, unknown.

.PARAMETER OperatingSystem
    Optional operating system filter applied after retrieval.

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
    .\Get-IntuneNoncompliantDeviceReport.ps1

    Exports devices that are not fully compliant.

.EXAMPLE
    .\Get-IntuneNoncompliantDeviceReport.ps1 -ComplianceState noncompliant -OperatingSystem Windows -OutputPath .\Reports\NoncompliantWindows.csv

    Exports only Windows devices marked noncompliant.

.NOTES
    Test in a lab tenant before running against production.
#>
[CmdletBinding()]
param(
    [string]$OutputPath,

    [switch]$ExcludeInGracePeriod,

    [ValidateSet('noncompliant', 'inGracePeriod', 'conflict', 'error', 'unknown', 'configManager')]
    [string[]]$ComplianceState,

    [string]$OperatingSystem,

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
    Write-GraphPortfolioLog -Message 'Starting Intune noncompliant device report.' -LogPath $LogPath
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

    if (-not $ComplianceState -or $ComplianceState.Count -eq 0) {
        $ComplianceState = @('noncompliant', 'conflict', 'error', 'unknown')
        if (-not $ExcludeInGracePeriod) {
            $ComplianceState += 'inGracePeriod'
        }
    }

    Write-GraphPortfolioLog -Message 'Retrieving managed devices for compliance review.'
    $devices = @(Get-MgDeviceManagementManagedDevice -All -Property @(
            'id', 'deviceName', 'operatingSystem', 'osVersion', 'userPrincipalName', 'userDisplayName',
            'complianceState', 'complianceGracePeriodExpirationDateTime', 'lastSyncDateTime',
            'managedDeviceOwnerType', 'serialNumber', 'isEncrypted', 'jailBroken'
        ))

    $filtered = @(
        $devices | Where-Object {
            $state = [string]$_.ComplianceState
            $ComplianceState -contains $state
        }
    )

    if (-not [string]::IsNullOrWhiteSpace($OperatingSystem)) {
        $filtered = @($filtered | Where-Object { $_.OperatingSystem -like $OperatingSystem })
    }

    $report = foreach ($device in $filtered) {
        [pscustomobject]@{
            DeviceName                              = $device.DeviceName
            OperatingSystem                         = $device.OperatingSystem
            OsVersion                               = $device.OsVersion
            UserPrincipalName                       = $device.UserPrincipalName
            UserDisplayName                         = $device.UserDisplayName
            ComplianceState                         = $device.ComplianceState
            ComplianceGracePeriodExpirationDateTime = $device.ComplianceGracePeriodExpirationDateTime
            LastSyncDateTime                        = $device.LastSyncDateTime
            OwnerType                               = $device.ManagedDeviceOwnerType
            SerialNumber                            = $device.SerialNumber
            IsEncrypted                             = $device.IsEncrypted
            JailBroken                              = $device.JailBroken
            ManagedDeviceId                         = $device.Id
        }
    }

    if ([string]::IsNullOrWhiteSpace($OutputPath)) {
        $OutputPath = Get-GraphPortfolioDefaultOutputPath -Prefix 'IntuneNoncompliantDevices'
    }

    Write-GraphPortfolioLog -Message "Found $($filtered.Count) device(s) matching the selected compliance states."
    $report | Export-GraphPortfolioCsv -Path $OutputPath -PassThru
}
catch {
    Write-GraphPortfolioLog -Level Error -Message "Noncompliant device report failed: $($_.Exception.Message)"
    throw
}
