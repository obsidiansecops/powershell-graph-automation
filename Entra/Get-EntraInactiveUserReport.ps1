#Requires -Version 7.0
<#
.SYNOPSIS
    Reports Entra ID users who have not signed in recently.

.DESCRIPTION
    Retrieves users and evaluates signInActivity.lastSignInDateTime (requires the AuditLog
    permission). Users with no recorded sign-in, or a last sign-in older than the threshold,
    are exported. Guest accounts can optionally be excluded. The script is read-only.

    Graph permissions:
      Delegated or application: User.Read.All, AuditLog.Read.All

.PARAMETER DaysInactive
    Number of days without a successful interactive sign-in before a user is considered inactive. Default is 90.

.PARAMETER OutputPath
    CSV destination. Defaults to a timestamped file in the current directory.

.PARAMETER IncludeGuests
    Include guest (B2B) users in the report. Guests are excluded by default.

.PARAMETER ExcludeNeverSignedIn
    Exclude users with no recorded sign-in activity.

.PARAMETER Department
    Optional department filter. Matching is case-insensitive and supports wildcards.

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
    .\Get-EntraInactiveUserReport.ps1 -DaysInactive 60

    Exports users who have not signed in for 60 days.

.EXAMPLE
    .\Get-EntraInactiveUserReport.ps1 -IncludeGuests -Department 'Finance*' -TenantId 'contoso.onmicrosoft.com'

    Includes guests and limits results to Finance department users in Contoso.

.NOTES
    Test in a lab tenant before running against production. signInActivity requires an appropriate Entra ID license.
#>
[CmdletBinding()]
param(
    [ValidateRange(1, 3650)]
    [int]$DaysInactive = 90,

    [string]$OutputPath,

    [switch]$IncludeGuests,

    [switch]$ExcludeNeverSignedIn,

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
    Write-GraphPortfolioLog -Message 'Starting Entra inactive user report.' -LogPath $LogPath
}

try {
    Import-GraphPortfolioModule -Name 'Microsoft.Graph.Users'

    $connectParams = @{
        Scopes = @('User.Read.All', 'AuditLog.Read.All')
    }
    foreach ($name in @('TenantId', 'ClientId', 'CertificateThumbprint')) {
        if ($PSBoundParameters.ContainsKey($name) -and -not [string]::IsNullOrWhiteSpace($PSBoundParameters[$name])) {
            $connectParams[$name] = $PSBoundParameters[$name]
        }
    }
    if ($UseDeviceCode) { $connectParams['UseDeviceCode'] = $true }

    Connect-GraphPortfolio @connectParams | Out-Null

    $cutoff = (Get-Date).ToUniversalTime().AddDays(-$DaysInactive)
    Write-GraphPortfolioLog -Message "Retrieving users inactive since $($cutoff.ToString('u'))."

    $users = @(Get-MgUser -All -Property @(
            'id', 'displayName', 'userPrincipalName', 'mail', 'accountEnabled', 'userType',
            'department', 'jobTitle', 'createdDateTime', 'signInActivity'
        ))

    $inactive = foreach ($user in $users) {
        if (-not $IncludeGuests -and [string]$user.UserType -eq 'Guest') {
            continue
        }
        if (-not [string]::IsNullOrWhiteSpace($Department) -and $user.Department -notlike $Department) {
            continue
        }

        $lastSignIn = $null
        if ($user.SignInActivity -and $user.SignInActivity.LastSignInDateTime) {
            $lastSignIn = [datetime]$user.SignInActivity.LastSignInDateTime
        }

        $neverSignedIn = $null -eq $lastSignIn
        $isInactive = $false
        $daysSinceSignIn = $null

        if ($neverSignedIn) {
            if (-not $ExcludeNeverSignedIn) {
                $isInactive = $true
            }
        }
        else {
            $lastSignInUtc = $lastSignIn.ToUniversalTime()
            $daysSinceSignIn = [math]::Round(((Get-Date).ToUniversalTime() - $lastSignInUtc).TotalDays, 1)
            if ($lastSignInUtc -lt $cutoff) {
                $isInactive = $true
            }
        }

        if ($isInactive) {
            [pscustomobject]@{
                DisplayName         = $user.DisplayName
                UserPrincipalName   = $user.UserPrincipalName
                Mail                = $user.Mail
                AccountEnabled      = $user.AccountEnabled
                UserType            = $user.UserType
                Department          = $user.Department
                JobTitle            = $user.JobTitle
                CreatedDateTime     = $user.CreatedDateTime
                LastSignInDateTime  = $lastSignIn
                DaysSinceLastSignIn = $daysSinceSignIn
                NeverSignedIn       = $neverSignedIn
                UserId              = $user.Id
            }
        }
    }

    $inactive = @($inactive)

    if ([string]::IsNullOrWhiteSpace($OutputPath)) {
        $OutputPath = Get-GraphPortfolioDefaultOutputPath -Prefix 'EntraInactiveUsers'
    }

    Write-GraphPortfolioLog -Message "Found $($inactive.Count) inactive user(s)."
    $inactive | Export-GraphPortfolioCsv -Path $OutputPath -PassThru
}
catch {
    Write-GraphPortfolioLog -Level Error -Message "Inactive user report failed: $($_.Exception.Message)"
    throw
}
