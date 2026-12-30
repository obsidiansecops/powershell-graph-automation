#Requires -Version 7.0
<#
.SYNOPSIS
    Imports Windows Autopilot device identities from a CSV file.

.DESCRIPTION
    Reads a CSV of Autopilot hardware identities and creates importedWindowsAutopilotDeviceIdentity
    records in Microsoft Intune. SupportsShouldProcess is enabled so -WhatIf previews the import
    without writing. The script is write-capable and should be tested in a lab tenant first.

    Expected CSV columns (case-insensitive):
      SerialNumber (required)
      HardwareHash (required; Windows Autopilot hardware hash / 4K hash)
      WindowsProductId (optional)
      GroupTag (optional)
      AssignedUser (optional UPN, for example j.smith@contoso.com)

    Graph permissions:
      Delegated or application: DeviceManagementServiceConfig.ReadWrite.All

.PARAMETER Path
    Path to the Autopilot import CSV.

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
    .\Import-IntuneAutopilotDevice.ps1 -Path .\Samples\AutopilotImport.sample.csv -WhatIf

    Shows which devices would be imported without making changes.

.EXAMPLE
    .\Import-IntuneAutopilotDevice.ps1 -Path .\Samples\AutopilotImport.sample.csv -TenantId 'contoso.onmicrosoft.com'

    Imports Autopilot identities into the Contoso tenant.

.NOTES
    Test in a lab tenant before running against production. Confirm serial numbers and hashes carefully.
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$Path,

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
    Write-GraphPortfolioLog -Message 'Starting Autopilot device import.' -LogPath $LogPath
}

try {
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Import CSV not found: $Path"
    }

    Import-GraphPortfolioModule -Name 'Microsoft.Graph.DeviceManagement.Enrollment'

    $connectParams = @{
        Scopes = @('DeviceManagementServiceConfig.ReadWrite.All')
    }
    foreach ($name in @('TenantId', 'ClientId', 'CertificateThumbprint')) {
        if ($PSBoundParameters.ContainsKey($name) -and -not [string]::IsNullOrWhiteSpace($PSBoundParameters[$name])) {
            $connectParams[$name] = $PSBoundParameters[$name]
        }
    }
    if ($UseDeviceCode) { $connectParams['UseDeviceCode'] = $true }

    Connect-GraphPortfolio @connectParams | Out-Null

    $rows = @(Import-Csv -LiteralPath $Path)
    if ($rows.Count -eq 0) {
        throw "Import CSV contains no rows: $Path"
    }

    $results = [System.Collections.Generic.List[object]]::new()
    $index = 0

    foreach ($row in $rows) {
        $index++
        $serial = $null
        $hash = $null
        $productId = $null
        $groupTag = $null
        $assignedUser = $null

        foreach ($property in $row.PSObject.Properties) {
            switch -Regex ($property.Name) {
                '^(SerialNumber|Device Serial Number)$' { $serial = [string]$property.Value }
                '^(HardwareHash|Hardware Hash)$' { $hash = [string]$property.Value }
                '^(WindowsProductId|Windows Product ID|ProductId)$' { $productId = [string]$property.Value }
                '^(GroupTag|Group Tag)$' { $groupTag = [string]$property.Value }
                '^(AssignedUser|Assigned User|User Principal Name)$' { $assignedUser = [string]$property.Value }
            }
        }

        if ([string]::IsNullOrWhiteSpace($serial) -or [string]::IsNullOrWhiteSpace($hash)) {
            $results.Add([pscustomobject]@{
                    RowNumber     = $index
                    SerialNumber  = $serial
                    Status        = 'Skipped'
                    Detail        = 'SerialNumber and HardwareHash are required.'
                })
            Write-GraphPortfolioLog -Level Warning -Message "Row $index skipped: SerialNumber and HardwareHash are required."
            continue
        }

        $target = "Autopilot device $serial"
        if (-not $PSCmdlet.ShouldProcess($target, 'Import Windows Autopilot device identity')) {
            $results.Add([pscustomobject]@{
                    RowNumber     = $index
                    SerialNumber  = $serial
                    Status        = 'WhatIf'
                    Detail        = 'No changes made because -WhatIf or confirmation declined.'
                })
            continue
        }

        $body = @{
            '@odata.type'                                      = '#microsoft.graph.importedWindowsAutopilotDeviceIdentity'
            serialNumber                                       = $serial
            hardwareIdentifier                                 = $hash
            productKey                                         = if ([string]::IsNullOrWhiteSpace($productId)) { $null } else { $productId }
            groupTag                                           = if ([string]::IsNullOrWhiteSpace($groupTag)) { $null } else { $groupTag }
            assignedUserPrincipalName                          = if ([string]::IsNullOrWhiteSpace($assignedUser)) { $null } else { $assignedUser }
        }

        try {
            $created = New-MgDeviceManagementImportedWindowsAutopilotDeviceIdentity -BodyParameter $body -ErrorAction Stop
            $results.Add([pscustomobject]@{
                    RowNumber     = $index
                    SerialNumber  = $serial
                    Status        = 'Imported'
                    Detail        = "ImportedWindowsAutopilotDeviceIdentityId=$($created.Id)"
                })
            Write-GraphPortfolioLog -Message "Imported Autopilot device $serial."
        }
        catch {
            $results.Add([pscustomobject]@{
                    RowNumber     = $index
                    SerialNumber  = $serial
                    Status        = 'Failed'
                    Detail        = $_.Exception.Message
                })
            Write-GraphPortfolioLog -Level Warning -Message "Failed to import $serial : $($_.Exception.Message)"
        }
    }

    $results
}
catch {
    Write-GraphPortfolioLog -Level Error -Message "Autopilot device import failed: $($_.Exception.Message)"
    throw
}
