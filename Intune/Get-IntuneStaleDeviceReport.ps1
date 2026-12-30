#Requires -Version 7.0
<#
.SYNOPSIS
    Reports Intune devices that have not synced recently.

.DESCRIPTION
    Retrieves managed devices and returns those whose lastSyncDateTime is older than the specified
    number of days, or missing. Useful for identifying unused enrollments before cleanup. The script
    is read-only and does not retire or delete devices.

    Graph permissions:
      Delegated or application: DeviceManagementManagedDevices.Read.All

.PARAMETER DaysSinceLastSync
    Number of days without a successful Intune sync before a device is considered stale. Default is 30.

.PARAMETER OutputPath
    CSV destination. Defaults to a timestamped file in the current directory.

.PARAMETER OperatingSystem
    Optional operating system filter applied after retrieval.

.PARAMETER ExcludeNeverSynced
    Exclude devices that have never recorded a lastSyncDateTime value.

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
    .\Get-IntuneStaleDeviceReport.ps1 -DaysSinceLastSync 45

    Exports devices that have not synced in 45 days.

.EXAMPLE
    .\Get-IntuneStaleDeviceReport.ps1 -OperatingSystem Windows -OutputPath .\Reports\StaleWindows.csv

    Exports stale Windows devices using the default 30-day threshold.

.NOTES
    Test in a lab tenant before running against production. Review results before any cleanup action.
#>
[CmdletBinding()]
param(
    [ValidateRange(1, 3650)]
    [int]$DaysSinceLastSync = 30,

    [string]$OutputPath,

    [string]$OperatingSystem,

    [switch]$ExcludeNeverSynced,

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
    Write-GraphPortfolioLog -Message 'Starting Intune stale device report.' -LogPath $LogPath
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

    $cutoff = (Get-Date).ToUniversalTime().AddDays(-$DaysSinceLastSync)
    Write-GraphPortfolioLog -Message "Retrieving managed devices that last synced before $($cutoff.ToString('u'))."

    $devices = @(Get-MgDeviceManagementManagedDevice -All -Property @(
            'id', 'deviceName', 'operatingSystem', 'osVersion', 'userPrincipalName', 'serialNumber',
            'lastSyncDateTime', 'enrolledDateTime', 'complianceState', 'managedDeviceOwnerType',
            'managementState'
        ))

    $stale = foreach ($device in $devices) {
        if (-not [string]::IsNullOrWhiteSpace($OperatingSystem) -and $device.OperatingSystem -notlike $OperatingSystem) {
            continue
        }

        $lastSync = $device.LastSyncDateTime
        $neverSynced = $null -eq $lastSync -or [datetime]$lastSync -eq [datetime]::MinValue
        $isStale = $false
        $daysSinceSync = $null

        if ($neverSynced) {
            if (-not $ExcludeNeverSynced) {
                $isStale = $true
            }
        }
        else {
            $lastSyncUtc = ([datetime]$lastSync).ToUniversalTime()
            $daysSinceSync = [math]::Round(((Get-Date).ToUniversalTime() - $lastSyncUtc).TotalDays, 1)
            if ($lastSyncUtc -lt $cutoff) {
                $isStale = $true
            }
        }

        if ($isStale) {
            [pscustomobject]@{
                DeviceName        = $device.DeviceName
                OperatingSystem   = $device.OperatingSystem
                OsVersion         = $device.OsVersion
                UserPrincipalName = $device.UserPrincipalName
                SerialNumber      = $device.SerialNumber
                LastSyncDateTime  = $device.LastSyncDateTime
                DaysSinceLastSync = $daysSinceSync
                NeverSynced       = $neverSynced
                EnrolledDateTime  = $device.EnrolledDateTime
                ComplianceState   = $device.ComplianceState
                OwnerType         = $device.ManagedDeviceOwnerType
                ManagementState   = $device.ManagementState
                ManagedDeviceId   = $device.Id
            }
        }
    }

    $stale = @($stale)

    if ([string]::IsNullOrWhiteSpace($OutputPath)) {
        $OutputPath = Get-GraphPortfolioDefaultOutputPath -Prefix 'IntuneStaleDevices'
    }

    Write-GraphPortfolioLog -Message "Found $($stale.Count) stale device(s)."
    $stale | Export-GraphPortfolioCsv -Path $OutputPath -PassThru
}
catch {
    Write-GraphPortfolioLog -Level Error -Message "Stale device report failed: $($_.Exception.Message)"
    throw
}
