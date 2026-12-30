#Requires -Version 7.0
<#
.SYNOPSIS
    Reports Entra ID / Microsoft 365 license SKU usage.

.DESCRIPTION
    Retrieves subscribed SKUs from Microsoft Graph and exports prepaid units, consumed units,
    availability, and capability status. Optionally expands assigned licenses per user for a
    selected SKU. The script is read-only.

    Graph permissions:
      Delegated or application: Organization.Read.All
      When -IncludeUserAssignments is used: Organization.Read.All, User.Read.All, Directory.Read.All

.PARAMETER OutputPath
    CSV destination. Defaults to a timestamped file in the current directory.

.PARAMETER SkuPartNumber
    Optional SKU part number filter, for example ENTERPRISEPACK or SPE_E3. Supports wildcards.

.PARAMETER IncludeUserAssignments
    Also export users assigned the matching SKUs. Writes a second CSV beside OutputPath with a -UserAssignments suffix.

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
    .\Get-EntraLicenseUsageReport.ps1

    Exports prepaid versus consumed units for all subscribed SKUs.

.EXAMPLE
    .\Get-EntraLicenseUsageReport.ps1 -SkuPartNumber 'SPE_*' -IncludeUserAssignments -TenantId 'contoso.onmicrosoft.com'

    Reports Microsoft 365 / EMS SKUs matching SPE_* and lists assigned users.

.NOTES
    Test in a lab tenant before running against production.
#>
[CmdletBinding()]
param(
    [string]$OutputPath,

    [string]$SkuPartNumber,

    [switch]$IncludeUserAssignments,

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
    Write-GraphPortfolioLog -Message 'Starting Entra license usage report.' -LogPath $LogPath
}

try {
    $modules = @('Microsoft.Graph.Identity.DirectoryManagement')
    if ($IncludeUserAssignments) {
        $modules += 'Microsoft.Graph.Users'
    }
    Import-GraphPortfolioModule -Name $modules

    $scopes = @('Organization.Read.All')
    if ($IncludeUserAssignments) {
        $scopes = @('Organization.Read.All', 'User.Read.All', 'Directory.Read.All')
    }

    $connectParams = @{
        Scopes = $scopes
    }
    foreach ($name in @('TenantId', 'ClientId', 'CertificateThumbprint')) {
        if ($PSBoundParameters.ContainsKey($name) -and -not [string]::IsNullOrWhiteSpace($PSBoundParameters[$name])) {
            $connectParams[$name] = $PSBoundParameters[$name]
        }
    }
    if ($UseDeviceCode) { $connectParams['UseDeviceCode'] = $true }

    Connect-GraphPortfolio @connectParams | Out-Null

    Write-GraphPortfolioLog -Message 'Retrieving subscribed SKUs.'
    $skus = @(Get-MgSubscribedSku -All)

    if (-not [string]::IsNullOrWhiteSpace($SkuPartNumber)) {
        $skus = @($skus | Where-Object { $_.SkuPartNumber -like $SkuPartNumber })
    }

    $report = foreach ($sku in $skus) {
        $enabled = 0
        $suspended = 0
        $warning = 0
        if ($sku.PrepaidUnits) {
            $enabled = [int]$sku.PrepaidUnits.Enabled
            $suspended = [int]$sku.PrepaidUnits.Suspended
            $warning = [int]$sku.PrepaidUnits.Warning
        }

        $consumed = [int]$sku.ConsumedUnits
        $available = $enabled - $consumed

        [pscustomobject]@{
            SkuPartNumber     = $sku.SkuPartNumber
            SkuId             = $sku.SkuId
            CapabilityStatus  = $sku.CapabilityStatus
            AppliesTo         = $sku.AppliesTo
            PrepaidEnabled    = $enabled
            PrepaidSuspended  = $suspended
            PrepaidWarning    = $warning
            ConsumedUnits     = $consumed
            AvailableUnits    = $available
            ServicePlanCount  = @($sku.ServicePlans).Count
        }
    }

    if ([string]::IsNullOrWhiteSpace($OutputPath)) {
        $OutputPath = Get-GraphPortfolioDefaultOutputPath -Prefix 'EntraLicenseUsage'
    }

    Write-GraphPortfolioLog -Message "Found $(@($report).Count) subscribed SKU(s)."
    $report | Export-GraphPortfolioCsv -Path $OutputPath -PassThru

    if ($IncludeUserAssignments) {
        $skuIds = @($skus | ForEach-Object { [string]$_.SkuId })
        $skuLookup = @{}
        foreach ($sku in $skus) {
            $skuLookup[[string]$sku.SkuId] = $sku.SkuPartNumber
        }

        Write-GraphPortfolioLog -Message 'Retrieving users for license assignment expansion.'
        $users = @(Get-MgUser -All -Property @('id', 'displayName', 'userPrincipalName', 'accountEnabled', 'assignedLicenses'))

        $assignmentRows = foreach ($user in $users) {
            foreach ($license in @($user.AssignedLicenses)) {
                $licenseSkuId = [string]$license.SkuId
                if ($skuIds.Count -gt 0 -and $skuIds -notcontains $licenseSkuId) {
                    continue
                }

                [pscustomobject]@{
                    DisplayName            = $user.DisplayName
                    UserPrincipalName      = $user.UserPrincipalName
                    AccountEnabled         = $user.AccountEnabled
                    SkuPartNumber          = if ($skuLookup.ContainsKey($licenseSkuId)) { $skuLookup[$licenseSkuId] } else { $null }
                    SkuId                  = $licenseSkuId
                    DisabledPlansCount     = @($license.DisabledPlans).Count
                    UserId                 = $user.Id
                }
            }
        }

        $outputDirectory = Split-Path -Path $OutputPath -Parent
        if ([string]::IsNullOrWhiteSpace($outputDirectory)) {
            $outputDirectory = (Get-Location).Path
        }
        $outputBaseName = [System.IO.Path]::GetFileNameWithoutExtension($OutputPath)
        $assignmentPath = Join-Path -Path $outputDirectory -ChildPath ($outputBaseName + '-UserAssignments.csv')
        Write-GraphPortfolioLog -Message "Found $(@($assignmentRows).Count) user license assignment row(s)."
        $assignmentRows | Export-GraphPortfolioCsv -Path $assignmentPath
    }
}
catch {
    Write-GraphPortfolioLog -Level Error -Message "License usage report failed: $($_.Exception.Message)"
    throw
}
