#Requires -Version 7.0
<#
.SYNOPSIS
    Reports Intune device compliance policies and their assignments.

.DESCRIPTION
    Retrieves device compliance policies and expands each assignment into a flat report row.
    Useful for auditing which groups receive which compliance baselines. The script is read-only.

    Graph permissions:
      Delegated or application: DeviceManagementConfiguration.Read.All

.PARAMETER OutputPath
    CSV destination. Defaults to a timestamped file in the current directory.

.PARAMETER DisplayName
    Optional policy display name filter. Supports wildcards.

.PARAMETER IncludeUnassigned
    Include compliance policies that currently have no assignments.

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
    .\Get-IntuneCompliancePolicyReport.ps1

    Exports compliance policies and assignments.

.EXAMPLE
    .\Get-IntuneCompliancePolicyReport.ps1 -DisplayName '*Windows*' -OutputPath .\Reports\Compliance.csv

    Exports Windows-related compliance policies.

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
    Write-GraphPortfolioLog -Message 'Starting Intune compliance policy report.' -LogPath $LogPath
}

try {
    Import-GraphPortfolioModule -Name 'Microsoft.Graph.DeviceManagement'

    $connectParams = @{
        Scopes = @('DeviceManagementConfiguration.Read.All')
    }
    foreach ($name in @('TenantId', 'ClientId', 'CertificateThumbprint')) {
        if ($PSBoundParameters.ContainsKey($name) -and -not [string]::IsNullOrWhiteSpace($PSBoundParameters[$name])) {
            $connectParams[$name] = $PSBoundParameters[$name]
        }
    }
    if ($UseDeviceCode) { $connectParams['UseDeviceCode'] = $true }

    Connect-GraphPortfolio @connectParams | Out-Null

    Write-GraphPortfolioLog -Message 'Retrieving device compliance policies.'
    $policies = @(Get-MgDeviceManagementDeviceCompliancePolicy -All)

    if (-not [string]::IsNullOrWhiteSpace($DisplayName)) {
        $policies = @($policies | Where-Object { $_.DisplayName -like $DisplayName })
    }

    $report = [System.Collections.Generic.List[object]]::new()

    foreach ($policy in $policies) {
        $odataType = $null
        if ($policy.PSObject.Properties.Name -contains 'AdditionalProperties' -and $policy.AdditionalProperties.'@odata.type') {
            $odataType = [string]$policy.AdditionalProperties.'@odata.type'
        }

        $assignments = @()
        try {
            $assignments = @(Get-MgDeviceManagementDeviceCompliancePolicyAssignment -DeviceCompliancePolicyId $policy.Id -All -ErrorAction Stop)
        }
        catch {
            Write-GraphPortfolioLog -Level Warning -Message "Unable to read assignments for $($policy.DisplayName): $($_.Exception.Message)"
            continue
        }

        if ($assignments.Count -eq 0) {
            if ($IncludeUnassigned) {
                $report.Add([pscustomobject]@{
                        PolicyDisplayName    = $policy.DisplayName
                        PolicyId             = $policy.Id
                        PolicyODataType      = $odataType
                        CreatedDateTime      = $policy.CreatedDateTime
                        LastModifiedDateTime = $policy.LastModifiedDateTime
                        TargetType           = 'Unassigned'
                        GroupId              = $null
                        FilterId             = $null
                        FilterType           = $null
                        AssignmentId         = $null
                    })
            }
            continue
        }

        foreach ($assignment in $assignments) {
            $resolved = Resolve-GraphPortfolioAssignmentTarget -Target $assignment.Target
            $report.Add([pscustomobject]@{
                    PolicyDisplayName    = $policy.DisplayName
                    PolicyId             = $policy.Id
                    PolicyODataType      = $odataType
                    CreatedDateTime      = $policy.CreatedDateTime
                    LastModifiedDateTime = $policy.LastModifiedDateTime
                    TargetType           = $resolved.TargetType
                    GroupId              = $resolved.GroupId
                    FilterId             = $resolved.FilterId
                    FilterType           = $resolved.FilterType
                    AssignmentId         = $assignment.Id
                })
        }
    }

    if ([string]::IsNullOrWhiteSpace($OutputPath)) {
        $OutputPath = Get-GraphPortfolioDefaultOutputPath -Prefix 'IntuneCompliancePolicies'
    }

    Write-GraphPortfolioLog -Message "Built $($report.Count) compliance policy assignment row(s)."
    $report | Export-GraphPortfolioCsv -Path $OutputPath -PassThru
}
catch {
    Write-GraphPortfolioLog -Level Error -Message "Compliance policy report failed: $($_.Exception.Message)"
    throw
}
