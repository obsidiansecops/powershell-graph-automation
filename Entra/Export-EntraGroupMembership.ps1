#Requires -Version 7.0
<#
.SYNOPSIS
    Exports Entra ID group membership to CSV.

.DESCRIPTION
    Resolves one or more groups by display name or object ID and exports transitive or direct
    members. Results include member type, UPN/mail when available, and the source group. The
    script is read-only.

    Graph permissions:
      Delegated or application: GroupMember.Read.All, Group.Read.All, User.Read.All

.PARAMETER GroupId
    One or more group object IDs.

.PARAMETER DisplayName
    One or more group display names. Exact match by default; wildcards are supported when a single pattern is supplied.

.PARAMETER OutputPath
    CSV destination. Defaults to a timestamped file in the current directory.

.PARAMETER DirectOnly
    Export only direct members. By default, transitive (nested) members are included.

.PARAMETER MemberType
    Optional member type filter: User, Group, Device, or ServicePrincipal.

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
    .\Export-EntraGroupMembership.ps1 -DisplayName 'Intune-Windows-Users' -OutputPath .\Reports\GroupMembers.csv

    Exports transitive members of the Intune-Windows-Users group.

.EXAMPLE
    .\Export-EntraGroupMembership.ps1 -GroupId '00000000-0000-0000-0000-000000000001' -DirectOnly -MemberType User

    Exports only direct user members of the specified group.

.NOTES
    Test in a lab tenant before running against production.
#>
[CmdletBinding(DefaultParameterSetName = 'ByName')]
param(
    [Parameter(ParameterSetName = 'ById', Mandatory)]
    [string[]]$GroupId,

    [Parameter(ParameterSetName = 'ByName', Mandatory)]
    [string[]]$DisplayName,

    [string]$OutputPath,

    [switch]$DirectOnly,

    [ValidateSet('User', 'Group', 'Device', 'ServicePrincipal')]
    [string]$MemberType,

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
    Write-GraphPortfolioLog -Message 'Starting Entra group membership export.' -LogPath $LogPath
}

function Get-MemberTypeName {
    param([object]$Member)

    $odataType = $null
    if ($Member.PSObject.Properties.Name -contains 'AdditionalProperties' -and $Member.AdditionalProperties.'@odata.type') {
        $odataType = [string]$Member.AdditionalProperties.'@odata.type'
    }
    elseif ($Member.PSObject.Properties.Name -contains '@odata.type') {
        $odataType = [string]$Member.'@odata.type'
    }

    switch -Regex ($odataType) {
        'user' { return 'User' }
        'group' { return 'Group' }
        'device' { return 'Device' }
        'servicePrincipal' { return 'ServicePrincipal' }
        default { return if ($odataType) { $odataType } else { 'Unknown' } }
    }
}

try {
    Import-GraphPortfolioModule -Name @(
        'Microsoft.Graph.Groups',
        'Microsoft.Graph.Users'
    )

    $connectParams = @{
        Scopes = @('GroupMember.Read.All', 'Group.Read.All', 'User.Read.All')
    }
    foreach ($name in @('TenantId', 'ClientId', 'CertificateThumbprint')) {
        if ($PSBoundParameters.ContainsKey($name) -and -not [string]::IsNullOrWhiteSpace($PSBoundParameters[$name])) {
            $connectParams[$name] = $PSBoundParameters[$name]
        }
    }
    if ($UseDeviceCode) { $connectParams['UseDeviceCode'] = $true }

    Connect-GraphPortfolio @connectParams | Out-Null

    $groups = [System.Collections.Generic.List[object]]::new()

    if ($PSCmdlet.ParameterSetName -eq 'ById') {
        foreach ($id in $GroupId) {
            $group = Get-MgGroup -GroupId $id -Property @('id', 'displayName', 'mail', 'groupTypes', 'securityEnabled', 'mailEnabled') -ErrorAction Stop
            $groups.Add($group)
        }
    }
    else {
        foreach ($name in $DisplayName) {
            if ($name -match '[\*\?]') {
                Write-GraphPortfolioLog -Message "Resolving groups with wildcard pattern '$name' (client-side filter)."
                $matched = @(Get-MgGroup -All -Property @('id', 'displayName', 'mail', 'groupTypes', 'securityEnabled', 'mailEnabled') |
                        Where-Object { $_.DisplayName -like $name })
            }
            else {
                $escaped = $name.Replace("'", "''")
                $matched = @(Get-MgGroup -Filter "displayName eq '$escaped'" -Property @('id', 'displayName', 'mail', 'groupTypes', 'securityEnabled', 'mailEnabled'))
            }

            if ($matched.Count -eq 0) {
                throw "No group found matching display name '$name'."
            }
            foreach ($group in $matched) {
                $groups.Add($group)
            }
        }
    }

    $report = [System.Collections.Generic.List[object]]::new()

    foreach ($group in $groups) {
        Write-GraphPortfolioLog -Message "Retrieving members for group '$($group.DisplayName)' ($($group.Id))."

        if ($DirectOnly) {
            $members = @(Get-MgGroupMember -GroupId $group.Id -All)
            $membershipScope = 'Direct'
        }
        else {
            $members = @(Get-MgGroupTransitiveMember -GroupId $group.Id -All)
            $membershipScope = 'Transitive'
        }

        foreach ($member in $members) {
            $typeName = Get-MemberTypeName -Member $member
            if (-not [string]::IsNullOrWhiteSpace($MemberType) -and $typeName -ne $MemberType) {
                continue
            }

            $upn = $null
            $mail = $null
            if ($member.PSObject.Properties.Name -contains 'AdditionalProperties') {
                if ($member.AdditionalProperties.userPrincipalName) { $upn = [string]$member.AdditionalProperties.userPrincipalName }
                if ($member.AdditionalProperties.mail) { $mail = [string]$member.AdditionalProperties.mail }
            }
            if ($member.PSObject.Properties.Name -contains 'UserPrincipalName' -and $member.UserPrincipalName) {
                $upn = [string]$member.UserPrincipalName
            }
            if ($member.PSObject.Properties.Name -contains 'Mail' -and $member.Mail) {
                $mail = [string]$member.Mail
            }

            $report.Add([pscustomobject]@{
                    GroupDisplayName  = $group.DisplayName
                    GroupId           = $group.Id
                    GroupMail         = $group.Mail
                    SecurityEnabled   = $group.SecurityEnabled
                    MailEnabled       = $group.MailEnabled
                    MembershipScope   = $membershipScope
                    MemberDisplayName = $member.DisplayName
                    MemberType        = $typeName
                    MemberUpn         = $upn
                    MemberMail        = $mail
                    MemberId          = $member.Id
                })
        }
    }

    if ([string]::IsNullOrWhiteSpace($OutputPath)) {
        $OutputPath = Get-GraphPortfolioDefaultOutputPath -Prefix 'EntraGroupMembership'
    }

    Write-GraphPortfolioLog -Message "Exported $($report.Count) membership row(s) across $($groups.Count) group(s)."
    $report | Export-GraphPortfolioCsv -Path $OutputPath -PassThru
}
catch {
    Write-GraphPortfolioLog -Level Error -Message "Group membership export failed: $($_.Exception.Message)"
    throw
}
