# Authentication

Scripts in this repository authenticate through `Connect-GraphPortfolio` in `Modules/GraphPortfolio.psm1`.

## Delegated (interactive) — default

Best for interactive admin work and portfolio demos.

1. Install the Microsoft Graph PowerShell SDK modules required by the script you plan to run.
2. Run the script. A browser (or device code) prompt requests least-privilege delegated scopes.
3. Sign in with an account that has matching Entra ID / Intune RBAC permissions.

```powershell
.\Intune\Get-IntuneManagedDeviceInventory.ps1 -TenantId 'contoso.onmicrosoft.com'
.\Intune\Get-IntuneManagedDeviceInventory.ps1 -UseDeviceCode
```

## App-only (certificate)

Best for scheduled automation in a lab or production pipeline.

1. Register an application in Entra ID (example display name: `Contoso Graph Automation`).
2. Upload a certificate and note the application (client) ID and certificate thumbprint.
3. Grant **application** permissions that match the script (admin consent required).
4. Run with both `-ClientId` and `-CertificateThumbprint`.

```powershell
.\Entra\Get-EntraLicenseUsageReport.ps1 `
  -TenantId 'contoso.onmicrosoft.com' `
  -ClientId '00000000-0000-0000-0000-000000000000' `
  -CertificateThumbprint '0123456789ABCDEF0123456789ABCDEF01234567'
```

## Least privilege

Each script documents the Graph scopes it requests. Prefer **`.Read.All`** application or delegated permissions for reporting scripts. Only `Import-IntuneAutopilotDevice.ps1` requests a `.ReadWrite.All` scope, and it supports `-WhatIf`.

## Safety

- Use a **lab tenant** first (for example a Microsoft 365 Developer or Contoso demo tenant).
- Review CSV output before any cleanup or import into production.
- Never commit tenant IDs, client secrets, certificates, or real user data to this repository.
