#Requires -Version 7.0
<#
.SYNOPSIS
    Reports Entra ID users who have no registered MFA authentication methods.

.DESCRIPTION
    Enumerates users and checks authentication methods via Microsoft Graph. Users with no
    strong methods (Microsoft Authenticator, software/hardware OATH, phone, FIDO2, Windows Hello
    for Business, or email OTP when included) are exported. Guests and disabled accounts can be
    excluded. The script is read-only.

    Graph permissions:
      Delegated or application: User.Read.All, UserAuthenticationMethod.Read.All

.PARAMETER OutputPath
    CSV destination. Defaults to a timestamped file in the current directory.

.PARAMETER IncludeGuests
    Include guest users. Guests are excluded by default.

.PARAMETER IncludeDisabled
    Include disabled accounts. Disabled accounts are excluded by default.

.PARAMETER IncludeEmailAsStrong
    Treat email OTP as an acceptable registered method. Disabled by default.

.PARAMETER Department
    Optional department filter. Supports wildcards.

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
    .\Get-EntraUserWithoutMfaReport.ps1 -OutputPath .\Reports\UsersWithoutMfa.csv

    Exports enabled member users with no registered MFA methods.

.EXAMPLE
    .\Get-EntraUserWithoutMfaReport.ps1 -Department 'Sales*' -TenantId 'contoso.onmicrosoft.com'

    Limits the MFA gap report to the Sales department in Contoso.

.NOTES
    Test in a lab tenant before running against production. Large tenants may take several minutes
    because authentication methods are queried per user.
#>
[CmdletBinding()]
param(
    [string]$OutputPath,

    [switch]$IncludeGuests,

    [switch]$IncludeDisabled,

    [switch]$IncludeEmailAsStrong,

    [string]$Department,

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
    Write-GraphPortfolioLog -Message 'Starting Entra users-without-MFA report.' -LogPath $LogPath
}

function Test-IsStrongAuthenticationMethod {
    param(
        [Parameter(Mandatory)]
        [object]$Method,

        [switch]$CountEmail
    )

    $odataType = $null
    if ($Method.PSObject.Properties.Name -contains 'AdditionalProperties' -and $Method.AdditionalProperties.'@odata.type') {
        $odataType = [string]$Method.AdditionalProperties.'@odata.type'
    }
    elseif ($Method.PSObject.Properties.Name -contains '@odata.type') {
        $odataType = [string]$Method.'@odata.type'
    }

    if ([string]::IsNullOrWhiteSpace($odataType)) {
        return $false
    }

    $strongPatterns = @(
        'microsoftAuthenticatorAuthenticationMethod',
        'softwareOathAuthenticationMethod',
        'hardwareOathAuthenticationMethod',
        'phoneAuthenticationMethod',
        'fido2AuthenticationMethod',
        'windowsHelloForBusinessAuthenticationMethod',
        'temporaryAccessPassAuthenticationMethod'
    )

    if ($CountEmail) {
        $strongPatterns += 'emailAuthenticationMethod'
    }

    foreach ($pattern in $strongPatterns) {
        if ($odataType -like "*$pattern") {
            return $true
        }
    }

    return $false
}

try {
    Import-GraphPortfolioModule -Name @(
        'Microsoft.Graph.Users',
        'Microsoft.Graph.Identity.SignIns'
    )

    $connectParams = @{
        Scopes = @('User.Read.All', 'UserAuthenticationMethod.Read.All')
    }
    foreach ($name in @('TenantId', 'ClientId', 'CertificateThumbprint')) {
        if ($PSBoundParameters.ContainsKey($name) -and -not [string]::IsNullOrWhiteSpace($PSBoundParameters[$name])) {
            $connectParams[$name] = $PSBoundParameters[$name]
        }
    }
    if ($UseDeviceCode) { $connectParams['UseDeviceCode'] = $true }

    Connect-GraphPortfolio @connectParams | Out-Null

    Write-GraphPortfolioLog -Message 'Retrieving users for MFA method review.'
    $users = @(Get-MgUser -All -Property @(
            'id', 'displayName', 'userPrincipalName', 'mail', 'accountEnabled', 'userType',
            'department', 'jobTitle', 'createdDateTime'
        ))

    $report = [System.Collections.Generic.List[object]]::new()
    $processed = 0

    foreach ($user in $users) {
        $processed++
        if (-not $IncludeGuests -and [string]$user.UserType -eq 'Guest') {
            continue
        }
        if (-not $IncludeDisabled -and -not $user.AccountEnabled) {
            continue
        }
        if (-not [string]::IsNullOrWhiteSpace($Department) -and $user.Department -notlike $Department) {
            continue
        }

        if ($processed % 100 -eq 0) {
            Write-GraphPortfolioLog -Message "Reviewed $processed user(s)..."
        }

        $methods = @()
        try {
            $methods = @(Get-MgUserAuthenticationMethod -UserId $user.Id -ErrorAction Stop)
        }
        catch {
            Write-GraphPortfolioLog -Level Warning -Message "Unable to read authentication methods for $($user.UserPrincipalName): $($_.Exception.Message)"
            continue
        }

        $strongMethods = @(
            $methods | Where-Object {
                Test-IsStrongAuthenticationMethod -Method $_ -CountEmail:$IncludeEmailAsStrong
            }
        )

        if ($strongMethods.Count -eq 0) {
            $methodTypes = foreach ($method in $methods) {
                if ($method.AdditionalProperties.'@odata.type') {
                    [string]$method.AdditionalProperties.'@odata.type'
                }
                elseif ($method.PSObject.Properties.Name -contains '@odata.type') {
                    [string]$method.'@odata.type'
                }
            }

            $report.Add([pscustomobject]@{
                    DisplayName       = $user.DisplayName
                    UserPrincipalName = $user.UserPrincipalName
                    Mail              = $user.Mail
                    AccountEnabled    = $user.AccountEnabled
                    UserType          = $user.UserType
                    Department        = $user.Department
                    JobTitle          = $user.JobTitle
                    CreatedDateTime   = $user.CreatedDateTime
                    RegisteredMethodCount = $methods.Count
                    RegisteredMethodTypes = ($methodTypes -join '; ')
                    UserId            = $user.Id
                })
        }
    }

    if ([string]::IsNullOrWhiteSpace($OutputPath)) {
        $OutputPath = Get-GraphPortfolioDefaultOutputPath -Prefix 'EntraUsersWithoutMfa'
    }

    Write-GraphPortfolioLog -Message "Found $($report.Count) user(s) without registered MFA methods."
    $report | Export-GraphPortfolioCsv -Path $OutputPath -PassThru
}
catch {
    Write-GraphPortfolioLog -Level Error -Message "Users-without-MFA report failed: $($_.Exception.Message)"
    throw
}
