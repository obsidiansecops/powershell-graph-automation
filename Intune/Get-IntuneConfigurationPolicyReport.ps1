#Requires -Version 7.0
<#
.SYNOPSIS
    Reports Intune configuration profiles and Settings Catalog policies with assignments.

.DESCRIPTION
    Collects classic device configuration profiles and Settings Catalog (configurationPolicies)
    records, then expands assignments into a flat CSV suitable for assignment audits. The script
    is read-only.

    Graph permissions:
      Delegated or application: DeviceManagementConfiguration.Read.All

.PARAMETER OutputPath
    CSV destination. Defaults to a timestamped file in the current directory.

.PARAMETER DisplayName
    Optional policy display name filter. Supports wildcards.

.PARAMETER PolicySource
    Limit results to DeviceConfiguration, ConfigurationPolicy (Settings Catalog), or Both. Default Both.

.PARAMETER IncludeUnassigned
    Include policies that currently have no assignments.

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
    .\Get-IntuneConfigurationPolicyReport.ps1 -PolicySource ConfigurationPolicy

    Exports Settings Catalog policies and assignments only.

.EXAMPLE
    .\Get-IntuneConfigurationPolicyReport.ps1 -DisplayName '*BitLocker*' -IncludeUnassigned

    Exports BitLocker-related configuration policies, including unassigned ones.

.NOTES
    Test in a lab tenant before running against production.
#>
[CmdletBinding()]
param(
    [string]$OutputPath,

    [string]$DisplayName,

    [ValidateSet('DeviceConfiguration', 'ConfigurationPolicy', 'Both')]
    [string]$PolicySource = 'Both',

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
    Write-GraphPortfolioLog -Message 'Starting Intune configuration policy report.' -LogPath $LogPath
}

function Add-PolicyAssignmentResult {
    param(
        [Parameter(Mandatory)]
        [object]$Policy,

        [Parameter(Mandatory)]
        [string]$Source,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Assignments,

        [Parameter(Mandatory)]
        [System.Collections.Generic.List[object]]$Report,

        [switch]$IncludeUnassignedRows
    )

    $odataType = $null
    if ($Policy.PSObject.Properties.Name -contains 'AdditionalProperties' -and $Policy.AdditionalProperties.'@odata.type') {
        $odataType = [string]$Policy.AdditionalProperties.'@odata.type'
    }
    elseif ($Policy.PSObject.Properties.Name -contains '@odata.type') {
        $odataType = [string]$Policy.'@odata.type'
    }

    $platforms = $null
    if ($Policy.PSObject.Properties.Name -contains 'Platforms') {
        $platforms = ($Policy.Platforms -join ';')
    }
    elseif ($Policy.PSObject.Properties.Name -contains 'platforms') {
        $platforms = ($Policy.platforms -join ';')
    }

    $technologies = $null
    if ($Policy.PSObject.Properties.Name -contains 'Technologies') {
        $technologies = [string]$Policy.Technologies
    }
    elseif ($Policy.PSObject.Properties.Name -contains 'technologies') {
        $technologies = [string]$Policy.technologies
    }

    if ($Assignments.Count -eq 0) {
        if ($IncludeUnassignedRows) {
            $Report.Add([pscustomobject]@{
                    PolicyDisplayName    = $Policy.DisplayName
                    PolicyId             = $Policy.Id
                    PolicySource         = $Source
                    PolicyODataType      = $odataType
                    Platforms            = $platforms
                    Technologies         = $technologies
                    CreatedDateTime      = $Policy.CreatedDateTime
                    LastModifiedDateTime = $Policy.LastModifiedDateTime
                    TargetType           = 'Unassigned'
                    GroupId              = $null
                    FilterId             = $null
                    FilterType           = $null
                    AssignmentId         = $null
                })
        }
        return
    }

    foreach ($assignment in $Assignments) {
        $target = $assignment.Target
        if (-not $target -and $assignment.PSObject.Properties.Name -contains 'target') {
            $target = $assignment.target
        }
        $resolved = Resolve-GraphPortfolioAssignmentTarget -Target $target
        $Report.Add([pscustomobject]@{
                PolicyDisplayName    = $Policy.DisplayName
                PolicyId             = $Policy.Id
                PolicySource         = $Source
                PolicyODataType      = $odataType
                Platforms            = $platforms
                Technologies         = $technologies
                CreatedDateTime      = $Policy.CreatedDateTime
                LastModifiedDateTime = $Policy.LastModifiedDateTime
                TargetType           = $resolved.TargetType
                GroupId              = $resolved.GroupId
                FilterId             = $resolved.FilterId
                FilterType           = $resolved.FilterType
                AssignmentId         = $assignment.Id
            })
    }
}

try {
    Import-GraphPortfolioModule -Name @(
        'Microsoft.Graph.Authentication',
        'Microsoft.Graph.DeviceManagement'
    )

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

    $report = [System.Collections.Generic.List[object]]::new()

    if ($PolicySource -in @('DeviceConfiguration', 'Both')) {
        Write-GraphPortfolioLog -Message 'Retrieving classic device configuration profiles.'
        $deviceConfigs = @(Get-MgDeviceManagementDeviceConfiguration -All)
        if (-not [string]::IsNullOrWhiteSpace($DisplayName)) {
            $deviceConfigs = @($deviceConfigs | Where-Object { $_.DisplayName -like $DisplayName })
        }

        foreach ($policy in $deviceConfigs) {
            $assignments = @()
            try {
                $assignments = @(Get-MgDeviceManagementDeviceConfigurationAssignment -DeviceConfigurationId $policy.Id -All -ErrorAction Stop)
            }
            catch {
                Write-GraphPortfolioLog -Level Warning -Message "Unable to read assignments for $($policy.DisplayName): $($_.Exception.Message)"
                continue
            }

            Add-PolicyAssignmentResult -Policy $policy -Source 'DeviceConfiguration' -Assignments $assignments -Report $report -IncludeUnassignedRows:$IncludeUnassigned
        }
    }

    if ($PolicySource -in @('ConfigurationPolicy', 'Both')) {
        Write-GraphPortfolioLog -Message 'Retrieving Settings Catalog configuration policies.'
        $settingsCatalog = @(Get-GraphPortfolioPagedResult -Uri 'https://graph.microsoft.com/beta/deviceManagement/configurationPolicies')
        if (-not [string]::IsNullOrWhiteSpace($DisplayName)) {
            $settingsCatalog = @($settingsCatalog | Where-Object { $_.displayName -like $DisplayName -or $_.DisplayName -like $DisplayName })
        }

        foreach ($policy in $settingsCatalog) {
            $policyId = if ($policy.id) { $policy.id } else { $policy.Id }
            $display = if ($policy.displayName) { $policy.displayName } else { $policy.DisplayName }

            # Normalize property names for the shared row builder.
            $normalized = [pscustomobject]@{
                Id                   = $policyId
                DisplayName          = $display
                CreatedDateTime      = if ($policy.createdDateTime) { $policy.createdDateTime } else { $policy.CreatedDateTime }
                LastModifiedDateTime = if ($policy.lastModifiedDateTime) { $policy.lastModifiedDateTime } else { $policy.LastModifiedDateTime }
                Platforms            = if ($policy.platforms) { $policy.platforms } else { $policy.Platforms }
                Technologies         = if ($policy.technologies) { $policy.technologies } else { $policy.Technologies }
                AdditionalProperties = @{ '@odata.type' = '#microsoft.graph.deviceManagementConfigurationPolicy' }
            }

            $assignments = @()
            try {
                $assignments = @(Get-GraphPortfolioPagedResult -Uri "https://graph.microsoft.com/beta/deviceManagement/configurationPolicies/$policyId/assignments")
            }
            catch {
                Write-GraphPortfolioLog -Level Warning -Message "Unable to read Settings Catalog assignments for ${display}: $($_.Exception.Message)"
                continue
            }

            Add-PolicyAssignmentResult -Policy $normalized -Source 'ConfigurationPolicy' -Assignments $assignments -Report $report -IncludeUnassignedRows:$IncludeUnassigned
        }
    }

    if ([string]::IsNullOrWhiteSpace($OutputPath)) {
        $OutputPath = Get-GraphPortfolioDefaultOutputPath -Prefix 'IntuneConfigurationPolicies'
    }

    Write-GraphPortfolioLog -Message "Built $($report.Count) configuration policy assignment row(s)."
    $report | Export-GraphPortfolioCsv -Path $OutputPath -PassThru
}
catch {
    Write-GraphPortfolioLog -Level Error -Message "Configuration policy report failed: $($_.Exception.Message)"
    throw
}
