#Requires -Version 5.1
<#
.SYNOPSIS
    Remediation script for Intune proactive remediations: Windows Time service health.

.DESCRIPTION
    Sets the Windows Time (W32Time) service startup type to Automatic and starts the service
    when it is not running. Exit code 0 indicates success. Designed for Intune Remediation
    packages; it does not call Microsoft Graph. Prefer -WhatIf when testing interactively.

.EXAMPLE
    .\Remediate-WindowsTimeService.ps1 -WhatIf

    Shows the service changes that would be applied without modifying the device.

.EXAMPLE
    .\Remediate-WindowsTimeService.ps1

    Sets W32Time to Automatic and starts it.

.NOTES
    Pair with Detect-WindowsTimeService.ps1 in an Intune Remediation package.
    Test on a pilot device collection before broad assignment. Requires local administrator rights.
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$serviceName = 'W32Time'

try {
    $null = Get-Service -Name $serviceName -ErrorAction Stop

    if ($PSCmdlet.ShouldProcess($serviceName, 'Set startup type to Automatic')) {
        Set-Service -Name $serviceName -StartupType Automatic -ErrorAction Stop
    }

    $service = Get-Service -Name $serviceName -ErrorAction Stop
    if ($service.Status -ne [System.ServiceProcess.ServiceControllerStatus]::Running) {
        if ($PSCmdlet.ShouldProcess($serviceName, 'Start service')) {
            Start-Service -Name $serviceName -ErrorAction Stop
        }
    }

    $service = Get-Service -Name $serviceName -ErrorAction Stop
    $cim = Get-CimInstance -ClassName Win32_Service -Filter "Name='$serviceName'" -ErrorAction Stop
    Write-Output "Remediated: $serviceName StartMode=$($cim.StartMode) Status=$($service.Status)."
    exit 0
}
catch {
    Write-Output "Remediation failed for $serviceName. $($_.Exception.Message)"
    exit 1
}
