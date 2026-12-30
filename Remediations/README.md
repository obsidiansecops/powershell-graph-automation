# Remediations

Intune Remediation (Proactive Remediation) packages run on managed Windows endpoints. They do **not** use Microsoft Graph.

| Script | Role | Exit codes |
|--------|------|------------|
| `Detect-WindowsTimeService.ps1` | Detection | `0` = compliant, `1` = needs remediation |
| `Remediate-WindowsTimeService.ps1` | Remediation | `0` = success, `1` = failure |

## What it checks

Ensures the **Windows Time (`W32Time`)** service is set to Automatic and is running. Healthy time sync matters for Kerberos, Entra join, and certificate validation.

## Deploy in Intune

1. Test both scripts locally (elevated PowerShell) on a lab device.
2. In Intune, create a **Remediation** package.
3. Upload `Detect-WindowsTimeService.ps1` as the detection script and `Remediate-WindowsTimeService.ps1` as the remediation script.
4. Run as **64-bit PowerShell**, in **system** context.
5. Assign to a pilot group first, then expand.

## Local test

```powershell
# Expect exit 0 when compliant, 1 when not
.\Detect-WindowsTimeService.ps1; Write-Host "Exit: $LASTEXITCODE"

# Preview changes
.\Remediate-WindowsTimeService.ps1 -WhatIf
```
