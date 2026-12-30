# powershell-graph-automation

Portfolio of **Microsoft Graph PowerShell** scripts for common **Microsoft Intune** and **Entra ID** administration tasks. Built by **Adam Ramsey**, an MECM / endpoint systems administrator moving into remote Intune and Entra ID roles (studying for MD-102, then AZ-104 and SC-300).

The goal is practical, employer-readable automation: comment-based help, least-privilege Graph scopes, parameters instead of hard-coded tenant values, read-only reporting by default, and `-WhatIf` for changes.

> **Safety:** Test every script in a **lab tenant** before production. Examples use the fictional `contoso.onmicrosoft.com` tenant. This repository contains no real tenant IDs, domains, or customer data.

## Repository layout

```text
Modules/          Shared Graph connect, logging, paging, and CSV helpers
Intune/           Device, Autopilot, app, and policy reporting / import
Entra/            User, group, MFA, and license reporting
Remediations/     Intune proactive remediation detection + remediation pair
Samples/          Example input CSV (placeholders only)
docs/             Authentication notes
```

## Prerequisites

| Requirement | Notes |
|-------------|--------|
| **PowerShell 7+** | Graph scripts use `#Requires -Version 7.0`. Remediation scripts also run on Windows PowerShell 5.1 for Intune. |
| **Microsoft.Graph modules** | Install only what you need, or install the umbrella module. |
| **Entra permissions** | Delegated interactive auth (default) or app-only certificate auth. Matching Intune / Entra RBAC still applies. |
| **Lab tenant** | Strongly recommended for first runs. |

```powershell
# PowerShell 7
winget install Microsoft.PowerShell

# Graph SDK (CurrentUser scope)
Install-Module Microsoft.Graph.Authentication -Scope CurrentUser
Install-Module Microsoft.Graph.DeviceManagement -Scope CurrentUser
Install-Module Microsoft.Graph.DeviceManagement.Enrollment -Scope CurrentUser
Install-Module Microsoft.Graph.Devices.CorporateManagement -Scope CurrentUser
Install-Module Microsoft.Graph.Users -Scope CurrentUser
Install-Module Microsoft.Graph.Groups -Scope CurrentUser
Install-Module Microsoft.Graph.Identity.SignIns -Scope CurrentUser
Install-Module Microsoft.Graph.Identity.DirectoryManagement -Scope CurrentUser
```

See [docs/Authentication.md](docs/Authentication.md) for delegated vs certificate authentication.

## Shared module

`Modules/GraphPortfolio.psd1` provides:

- `Connect-GraphPortfolio` — least-privilege scopes, session reuse, device code, certificate app-only
- `Write-GraphPortfolioLog` / `Export-GraphPortfolioCsv` — consistent logging and UTF-8 CSV output
- `Get-GraphPortfolioPagedResult` — Graph collection paging via `Invoke-MgGraphRequest`
- `Resolve-GraphPortfolioAssignmentTarget` — readable Intune assignment target fields

Scripts import the module from `..\Modules\GraphPortfolio.psd1` relative to their folder.

## Script index

| Script | Description | Graph scopes | Changes state? |
|--------|-------------|--------------|----------------|
| `Intune/Get-IntuneManagedDeviceInventory.ps1` | Export Intune managed device inventory to CSV | `DeviceManagementManagedDevices.Read.All` | No |
| `Intune/Get-IntuneNoncompliantDeviceReport.ps1` | Report devices that are not compliant | `DeviceManagementManagedDevices.Read.All` | No |
| `Intune/Get-IntuneStaleDeviceReport.ps1` | Report devices that have not synced recently | `DeviceManagementManagedDevices.Read.All` | No |
| `Intune/Get-IntuneAutopilotDevice.ps1` | List Windows Autopilot device identities | `DeviceManagementServiceConfig.Read.All` | No |
| `Intune/Import-IntuneAutopilotDevice.ps1` | Import Autopilot identities from CSV (`-WhatIf` supported) | `DeviceManagementServiceConfig.ReadWrite.All` | **Yes** |
| `Intune/Get-IntuneAppAssignmentReport.ps1` | Report mobile app assignments | `DeviceManagementApps.Read.All` | No |
| `Intune/Get-IntuneCompliancePolicyReport.ps1` | Report compliance policies and assignments | `DeviceManagementConfiguration.Read.All` | No |
| `Intune/Get-IntuneConfigurationPolicyReport.ps1` | Report device configuration + Settings Catalog assignments | `DeviceManagementConfiguration.Read.All` | No |
| `Entra/Get-EntraInactiveUserReport.ps1` | Report users with stale or missing sign-in activity | `User.Read.All`, `AuditLog.Read.All` | No |
| `Entra/Get-EntraUserWithoutMfaReport.ps1` | Report users with no registered MFA methods | `User.Read.All`, `UserAuthenticationMethod.Read.All` | No |
| `Entra/Export-EntraGroupMembership.ps1` | Export direct or transitive group members | `GroupMember.Read.All`, `Group.Read.All`, `User.Read.All` | No |
| `Entra/Get-EntraLicenseUsageReport.ps1` | Report subscribed SKU usage (optional per-user expansion) | `Organization.Read.All` (+ `User.Read.All`, `Directory.Read.All` when expanding users) | No |
| `Remediations/Detect-WindowsTimeService.ps1` | Proactive remediation detection for W32Time | _(endpoint local; no Graph)_ | No |
| `Remediations/Remediate-WindowsTimeService.ps1` | Proactive remediation for W32Time (`-WhatIf` supported) | _(endpoint local; no Graph)_ | **Yes** (local service) |

## Usage examples

```powershell
# Import the helper module once in a session (optional; scripts import it themselves)
Import-Module .\Modules\GraphPortfolio.psd1 -Force

# Intune device inventory (interactive sign-in)
.\Intune\Get-IntuneManagedDeviceInventory.ps1 `
  -TenantId 'contoso.onmicrosoft.com' `
  -OperatingSystem Windows `
  -OutputPath .\Reports\IntuneDevices.csv

# Noncompliant + stale device reports
.\Intune\Get-IntuneNoncompliantDeviceReport.ps1 -ComplianceState noncompliant
.\Intune\Get-IntuneStaleDeviceReport.ps1 -DaysSinceLastSync 45

# Autopilot list, then preview an import
.\Intune\Get-IntuneAutopilotDevice.ps1 -GroupTag 'Kiosk'
.\Intune\Import-IntuneAutopilotDevice.ps1 -Path .\Samples\AutopilotImport.sample.csv -WhatIf

# App and policy assignment audits
.\Intune\Get-IntuneAppAssignmentReport.ps1 -IncludeUnassigned
.\Intune\Get-IntuneCompliancePolicyReport.ps1
.\Intune\Get-IntuneConfigurationPolicyReport.ps1 -PolicySource Both

# Entra ID hygiene reports
.\Entra\Get-EntraInactiveUserReport.ps1 -DaysInactive 90
.\Entra\Get-EntraUserWithoutMfaReport.ps1 -OutputPath .\Reports\UsersWithoutMfa.csv
.\Entra\Export-EntraGroupMembership.ps1 -DisplayName 'Intune-Windows-Users'
.\Entra\Get-EntraLicenseUsageReport.ps1 -SkuPartNumber 'SPE_*' -IncludeUserAssignments
```

### Certificate (app-only) pattern

```powershell
.\Entra\Get-EntraLicenseUsageReport.ps1 `
  -TenantId 'contoso.onmicrosoft.com' `
  -ClientId '00000000-0000-0000-0000-000000000000' `
  -CertificateThumbprint '0123456789ABCDEF0123456789ABCDEF01234567'
```

## Design conventions

- Comment-based help (`.SYNOPSIS`, `.DESCRIPTION`, `.PARAMETER`, `.EXAMPLE`) on every script
- Graph permission scopes documented in `.DESCRIPTION`
- Parameters for tenant, auth, filters, and output paths — no hard-coded Contoso-vs-production values beyond examples
- `$ErrorActionPreference = 'Stop'` with try/catch and shared logging
- Reporting scripts are **read-only**; mutating scripts use `SupportsShouldProcess` (`-WhatIf` / `-Confirm`)
- Placeholder tenant: `contoso.onmicrosoft.com`

## License

MIT — see [LICENSE](LICENSE).
