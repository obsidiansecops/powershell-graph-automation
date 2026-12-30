#Requires -Version 7.0

Set-StrictMode -Version Latest

$script:GraphPortfolioLogPath = $null

function Write-GraphPortfolioLog {
    <#
    .SYNOPSIS
        Writes a timestamped log line to the verbose stream and, optionally, a log file.

    .PARAMETER Message
        The message to record.

    .PARAMETER Level
        Severity of the message. Valid values are Info, Warning, and Error.

    .PARAMETER LogPath
        Optional path to a log file. When omitted, the last path set by this function is reused.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Message,

        [ValidateSet('Info', 'Warning', 'Error')]
        [string]$Level = 'Info',

        [string]$LogPath
    )

    if ($PSBoundParameters.ContainsKey('LogPath') -and -not [string]::IsNullOrWhiteSpace($LogPath)) {
        $script:GraphPortfolioLogPath = $LogPath
    }

    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $line = '{0} [{1}] {2}' -f $timestamp, $Level.ToUpperInvariant(), $Message

    switch ($Level) {
        'Warning' { Write-Warning -Message $Message }
        'Error' { Write-Error -Message $Message -ErrorAction Continue }
        default { Write-Verbose -Message $line }
    }

    if (-not [string]::IsNullOrWhiteSpace($script:GraphPortfolioLogPath)) {
        $directory = Split-Path -Path $script:GraphPortfolioLogPath -Parent
        if ($directory -and -not (Test-Path -LiteralPath $directory)) {
            New-Item -Path $directory -ItemType Directory -Force | Out-Null
        }
        Add-Content -LiteralPath $script:GraphPortfolioLogPath -Value $line -Encoding utf8
    }
}

function Import-GraphPortfolioModule {
    <#
    .SYNOPSIS
        Imports one or more Microsoft Graph PowerShell modules after confirming they are installed.

    .PARAMETER Name
        Module names such as Microsoft.Graph.Authentication or Microsoft.Graph.DeviceManagement.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]]$Name
    )

    foreach ($moduleName in $Name) {
        $available = Get-Module -ListAvailable -Name $moduleName | Select-Object -First 1
        if (-not $available) {
            throw "Required module '$moduleName' is not installed. Install it with: Install-Module $moduleName -Scope CurrentUser"
        }

        Import-Module -Name $moduleName -ErrorAction Stop
        Write-GraphPortfolioLog -Message "Imported module $moduleName ($($available.Version))."
    }
}

function Connect-GraphPortfolio {
    <#
    .SYNOPSIS
        Connects to Microsoft Graph with least-privilege delegated scopes or certificate-based app-only authentication.

    .DESCRIPTION
        Reuses an existing Graph session when the required scopes are already present. Delegated interactive
        authentication is the default. Pass ClientId and CertificateThumbprint together for unattended app-only
        authentication. TenantId is optional and should be a tenant GUID or verified domain such as contoso.onmicrosoft.com.

    .PARAMETER Scopes
        Delegated permission scopes required by the calling script. Ignored for certificate authentication because
        application permissions are granted on the app registration.

    .PARAMETER TenantId
        Optional tenant ID or domain. Example: contoso.onmicrosoft.com

    .PARAMETER ClientId
        Application (client) ID of an app registration. Required with CertificateThumbprint.

    .PARAMETER CertificateThumbprint
        Thumbprint of a certificate installed in the current user or local machine store.

    .PARAMETER UseDeviceCode
        Use device code flow instead of an interactive browser prompt.

    .PARAMETER ForceReconnect
        Disconnect any existing session and authenticate again.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string[]]$Scopes,

        [string]$TenantId,

        [string]$ClientId,

        [string]$CertificateThumbprint,

        [switch]$UseDeviceCode,

        [switch]$ForceReconnect
    )

    Import-GraphPortfolioModule -Name 'Microsoft.Graph.Authentication'

    $useCertificate = -not [string]::IsNullOrWhiteSpace($ClientId) -and -not [string]::IsNullOrWhiteSpace($CertificateThumbprint)
    if ((-not [string]::IsNullOrWhiteSpace($ClientId) -xor -not [string]::IsNullOrWhiteSpace($CertificateThumbprint))) {
        throw 'ClientId and CertificateThumbprint must be supplied together for app-only authentication.'
    }

    $context = Get-MgContext
    if ($context -and -not $ForceReconnect) {
        if ($useCertificate -and $context.AuthType -eq 'AppOnly') {
            Write-GraphPortfolioLog -Message "Reusing existing app-only Graph session for tenant $($context.TenantId)."
            return $context
        }

        if (-not $useCertificate -and $context.AuthType -eq 'Delegated') {
            $missingScopes = @($Scopes | Where-Object { $_ -notin @($context.Scopes) })
            if ($missingScopes.Count -eq 0) {
                Write-GraphPortfolioLog -Message "Reusing existing delegated Graph session for $($context.Account)."
                return $context
            }

            Write-GraphPortfolioLog -Level Warning -Message "Existing session is missing scopes: $($missingScopes -join ', '). Reconnecting."
        }
    }

    if ($context) {
        Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null
    }

    $connectParams = @{
        NoWelcome    = $true
        ContextScope = 'Process'
        ErrorAction  = 'Stop'
    }

    if (-not [string]::IsNullOrWhiteSpace($TenantId)) {
        $connectParams['TenantId'] = $TenantId
    }

    if ($useCertificate) {
        $connectParams['ClientId'] = $ClientId
        $connectParams['CertificateThumbprint'] = $CertificateThumbprint
        Write-GraphPortfolioLog -Message "Connecting to Microsoft Graph with certificate authentication for client $ClientId."
    }
    else {
        $connectParams['Scopes'] = $Scopes
        if ($UseDeviceCode) {
            $connectParams['UseDeviceCode'] = $true
        }
        Write-GraphPortfolioLog -Message "Connecting to Microsoft Graph with delegated scopes: $($Scopes -join ', ')."
    }

    Connect-MgGraph @connectParams | Out-Null
    $context = Get-MgContext
    if (-not $context) {
        throw 'Microsoft Graph connection did not return a session context.'
    }

    Write-GraphPortfolioLog -Message "Connected. AuthType=$($context.AuthType); TenantId=$($context.TenantId); Account=$($context.Account)."
    return $context
}

function Disconnect-GraphPortfolio {
    <#
    .SYNOPSIS
        Disconnects the current Microsoft Graph session if one exists.
    #>
    [CmdletBinding()]
    param()

    Import-GraphPortfolioModule -Name 'Microsoft.Graph.Authentication'
    if (Get-MgContext) {
        Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null
        Write-GraphPortfolioLog -Message 'Disconnected from Microsoft Graph.'
    }
}

function Get-GraphPortfolioDefaultOutputPath {
    <#
    .SYNOPSIS
        Builds a timestamped CSV path in the current directory.

    .PARAMETER Prefix
        File name prefix, for example IntuneManagedDevices.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Prefix
    )

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    return (Join-Path -Path (Get-Location).Path -ChildPath ('{0}-{1}.csv' -f $Prefix, $stamp))
}

function Export-GraphPortfolioCsv {
    <#
    .SYNOPSIS
        Writes report objects to a UTF-8 CSV file and returns the same objects.

    .PARAMETER InputObject
        Objects to export.

    .PARAMETER Path
        Destination CSV path.

    .PARAMETER PassThru
        When set, writes the objects to the pipeline after export.
    #>
    [CmdletBinding()]
    [OutputType([object])]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [AllowEmptyCollection()]
        [object[]]$InputObject,

        [Parameter(Mandatory)]
        [string]$Path,

        [switch]$PassThru
    )

    begin {
        $rows = [System.Collections.Generic.List[object]]::new()
    }

    process {
        foreach ($item in $InputObject) {
            $rows.Add($item)
        }
    }

    end {
        $directory = Split-Path -Path $Path -Parent
        if ($directory -and -not (Test-Path -LiteralPath $directory)) {
            New-Item -Path $directory -ItemType Directory -Force | Out-Null
        }

        if ($rows.Count -eq 0) {
            Write-GraphPortfolioLog -Level Warning -Message "No rows to export. Creating an empty CSV at $Path."
            Set-Content -LiteralPath $Path -Value '' -Encoding utf8
        }
        else {
            $rows | Export-Csv -LiteralPath $Path -NoTypeInformation -Encoding utf8
        }

        Write-GraphPortfolioLog -Message "Exported $($rows.Count) row(s) to $Path."

        if ($PassThru) {
            foreach ($row in $rows) {
                $row
            }
        }
    }
}

function Get-GraphPortfolioPagedResult {
    <#
    .SYNOPSIS
        Retrieves every page of a Microsoft Graph collection using Invoke-MgGraphRequest.

    .PARAMETER Uri
        Absolute or relative Graph URI, for example https://graph.microsoft.com/v1.0/deviceManagement/configurationPolicies
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [Parameter(Mandatory)]
        [string]$Uri
    )

    Import-GraphPortfolioModule -Name 'Microsoft.Graph.Authentication'

    $items = [System.Collections.Generic.List[object]]::new()
    $nextLink = $Uri

    while (-not [string]::IsNullOrWhiteSpace($nextLink)) {
        $response = Invoke-MgGraphRequest -Method GET -Uri $nextLink -OutputType PSObject -ErrorAction Stop
        if ($null -ne $response.value) {
            foreach ($entry in @($response.value)) {
                $items.Add($entry)
            }
        }
        elseif ($null -ne $response.id) {
            $items.Add($response)
            break
        }

        $nextLink = $null
        if ($response.PSObject.Properties.Name -contains '@odata.nextLink') {
            $nextLink = $response.'@odata.nextLink'
        }
    }

    return $items.ToArray()
}

function Resolve-GraphPortfolioAssignmentTarget {
    <#
    .SYNOPSIS
        Converts an Intune assignment target object into readable report fields.

    .PARAMETER Target
        The assignment target returned by Microsoft Graph.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [object]$Target
    )

    $odataType = $null
    $groupId = $null
    $filterId = $null
    $filterType = $null

    if ($Target.PSObject.Properties.Name -contains '@odata.type') {
        $odataType = [string]$Target.'@odata.type'
    }
    elseif ($Target.PSObject.Properties.Name -contains 'AdditionalProperties' -and $Target.AdditionalProperties.'@odata.type') {
        $odataType = [string]$Target.AdditionalProperties.'@odata.type'
    }

    foreach ($propertyName in @('GroupId', 'groupId')) {
        if ($Target.PSObject.Properties.Name -contains $propertyName -and $Target.$propertyName) {
            $groupId = [string]$Target.$propertyName
            break
        }
    }

    foreach ($propertyName in @('DeviceAndAppManagementAssignmentFilterId', 'deviceAndAppManagementAssignmentFilterId')) {
        if ($Target.PSObject.Properties.Name -contains $propertyName -and $Target.$propertyName) {
            $filterId = [string]$Target.$propertyName
            break
        }
    }

    foreach ($propertyName in @('DeviceAndAppManagementAssignmentFilterType', 'deviceAndAppManagementAssignmentFilterType')) {
        if ($Target.PSObject.Properties.Name -contains $propertyName -and $Target.$propertyName) {
            $filterType = [string]$Target.$propertyName
            break
        }
    }

    $targetType = switch -Regex ($odataType) {
        'exclusionGroupAssignmentTarget' { 'ExclusionGroup' }
        'groupAssignmentTarget' { 'Group' }
        'allDevicesAssignmentTarget' { 'AllDevices' }
        'allLicensedUsersAssignmentTarget' { 'AllUsers' }
        'configurationManagerCollectionAssignmentTarget' { 'ConfigMgrCollection' }
        default { if ($odataType) { $odataType } else { 'Unknown' } }
    }

    [pscustomobject]@{
        TargetType   = $targetType
        GroupId      = $groupId
        FilterId     = $filterId
        FilterType   = $filterType
        ODataType    = $odataType
    }
}

Export-ModuleMember -Function @(
    'Connect-GraphPortfolio',
    'Disconnect-GraphPortfolio',
    'Write-GraphPortfolioLog',
    'Export-GraphPortfolioCsv',
    'Get-GraphPortfolioDefaultOutputPath',
    'Import-GraphPortfolioModule',
    'Get-GraphPortfolioPagedResult',
    'Resolve-GraphPortfolioAssignmentTarget'
)
