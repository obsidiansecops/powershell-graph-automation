#Requires -Version 7.0
<#
.SYNOPSIS
    Reports Microsoft Intune mobile app assignments.

.DESCRIPTION
    Retrieves mobile apps and their assignments from Microsoft Graph, then expands each assignment
    into a flat CSV row with target type, group ID, intent, and filter details. The script is read-only.

    Graph permissions:
      Delegated or application: DeviceManagementApps.Read.All

.PARAMETER OutputPath
    CSV destination. Defaults to a timestamped file in the current directory.

.PARAMETER DisplayName
    Optional app display name filter. Supports wildcards.

.PARAMETER IncludeUnassigned
    Include apps that currently have no assignments.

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
    .\Get-IntuneAppAssignmentReport.ps1 -OutputPath .\Reports\AppAssignments.csv

    Exports all Intune app assignments.

.EXAMPLE
    .\Get-IntuneAppAssignmentReport.ps1 -DisplayName '*Company Portal*' -IncludeUnassigned

    Exports assignment rows for apps whose display name matches Company Portal.

.NOTES
    Test in a lab tenant before running against production.
#>
[CmdletBinding()]
param(
    [string]$OutputPath,

    [string]$DisplayName,

    [switch]$IncludeUnassigned,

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
    Write-GraphPortfolioLog -Message 'Starting Intune app assignment report.' -LogPath $LogPath
}

try {
    Import-GraphPortfolioModule -Name @(
        'Microsoft.Graph.Authentication',
        'Microsoft.Graph.Devices.CorporateManagement'
    )

    $connectParams = @{
        Scopes = @('DeviceManagementApps.Read.All')
    }
    foreach ($name in @('TenantId', 'ClientId', 'CertificateThumbprint')) {
        if ($PSBoundParameters.ContainsKey($name) -and -not [string]::IsNullOrWhiteSpace($PSBoundParameters[$name])) {
            $connectParams[$name] = $PSBoundParameters[$name]
        }
    }
    if ($UseDeviceCode) { $connectParams['UseDeviceCode'] = $true }

    Connect-GraphPortfolio @connectParams | Out-Null

    Write-GraphPortfolioLog -Message 'Retrieving mobile apps from Microsoft Graph.'
    $apps = @(Get-MgDeviceAppManagementMobileApp -All -Property @('id', 'displayName', 'publisher', 'description', 'isFeatured', 'createdDateTime', 'lastModifiedDateTime'))

    if (-not [string]::IsNullOrWhiteSpace($DisplayName)) {
        $apps = @($apps | Where-Object { $_.DisplayName -like $DisplayName })
    }

    $report = [System.Collections.Generic.List[object]]::new()

    foreach ($app in $apps) {
        $odataType = $null
        if ($app.PSObject.Properties.Name -contains 'AdditionalProperties' -and $app.AdditionalProperties.'@odata.type') {
            $odataType = [string]$app.AdditionalProperties.'@odata.type'
        }

        Write-GraphPortfolioLog -Message "Retrieving assignments for app '$($app.DisplayName)' ($($app.Id))."
        $assignments = @()
        try {
            $assignments = @(Get-MgDeviceAppManagementMobileAppAssignment -MobileAppId $app.Id -All -ErrorAction Stop)
        }
        catch {
            Write-GraphPortfolioLog -Level Warning -Message "Unable to read assignments for $($app.DisplayName): $($_.Exception.Message)"
            continue
        }

        if ($assignments.Count -eq 0) {
            if ($IncludeUnassigned) {
                $report.Add([pscustomobject]@{
                        AppDisplayName   = $app.DisplayName
                        AppId            = $app.Id
                        AppPublisher     = $app.Publisher
                        AppODataType     = $odataType
                        Intent           = $null
                        TargetType       = 'Unassigned'
                        GroupId          = $null
                        FilterId         = $null
                        FilterType       = $null
                        AssignmentId     = $null
                        LastModifiedDateTime = $app.LastModifiedDateTime
                    })
            }
            continue
        }

        foreach ($assignment in $assignments) {
            $resolved = Resolve-GraphPortfolioAssignmentTarget -Target $assignment.Target
            $report.Add([pscustomobject]@{
                    AppDisplayName       = $app.DisplayName
                    AppId                = $app.Id
                    AppPublisher         = $app.Publisher
                    AppODataType         = $odataType
                    Intent               = $assignment.Intent
                    TargetType           = $resolved.TargetType
                    GroupId              = $resolved.GroupId
                    FilterId             = $resolved.FilterId
                    FilterType           = $resolved.FilterType
                    AssignmentId         = $assignment.Id
                    LastModifiedDateTime = $app.LastModifiedDateTime
                })
        }
    }

    if ([string]::IsNullOrWhiteSpace($OutputPath)) {
        $OutputPath = Get-GraphPortfolioDefaultOutputPath -Prefix 'IntuneAppAssignments'
    }

    Write-GraphPortfolioLog -Message "Built $($report.Count) app assignment row(s)."
    $report | Export-GraphPortfolioCsv -Path $OutputPath -PassThru
}
catch {
    Write-GraphPortfolioLog -Level Error -Message "App assignment report failed: $($_.Exception.Message)"
    throw
}
