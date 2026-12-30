#Requires -Version 5.1
<#
.SYNOPSIS
    Detection script for Intune proactive remediations: Windows Time service health.

.DESCRIPTION
    Checks that the Windows Time (W32Time) service exists, is set to Automatic (or Automatic
    Delayed Start), and is currently running. Exit code 0 means compliant. Exit code 1 means
    remediation is required. Designed for Intune Remediation packages; it does not call Microsoft Graph.

.EXAMPLE
    .\Detect-WindowsTimeService.ps1

    Run locally to verify detection exit codes before uploading to Intune.

.NOTES
    Deploy with Remediate-WindowsTimeService.ps1 as an Intune Remediation (Proactive Remediation).
    Test on a pilot device collection before broad assignment.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$serviceName = 'W32Time'

try {
    $service = Get-Service -Name $serviceName -ErrorAction Stop
    $cim = Get-CimInstance -ClassName Win32_Service -Filter "Name='$serviceName'" -ErrorAction Stop
    $startMode = [string]$cim.StartMode

    $startModeOk = $startMode -in @('Auto', 'Automatic')
    $statusOk = $service.Status -eq [System.ServiceProcess.ServiceControllerStatus]::Running

    if ($startModeOk -and $statusOk) {
        Write-Output "Compliant: $serviceName is $startMode and Running."
        exit 0
    }

    Write-Output "Noncompliant: $serviceName StartMode=$startMode Status=$($service.Status)."
    exit 1
}
catch {
    Write-Output "Noncompliant: unable to evaluate $serviceName. $($_.Exception.Message)"
    exit 1
}
