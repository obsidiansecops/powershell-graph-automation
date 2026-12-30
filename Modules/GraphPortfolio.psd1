@{
    RootModule           = 'GraphPortfolio.psm1'
    ModuleVersion        = '1.0.0'
    GUID                 = '7c4e2a91-6b18-4f0d-9c3a-2e8f1d5b7a40'
    Author               = 'Adam Ramsey'
    CompanyName          = 'Adam Ramsey'
    Copyright            = '(c) 2026 Adam Ramsey. MIT License.'
    Description          = 'Shared Microsoft Graph connection, logging, and CSV export helpers for Intune and Entra ID automation scripts.'
    PowerShellVersion    = '7.0'
    FunctionsToExport    = @(
        'Connect-GraphPortfolio',
        'Disconnect-GraphPortfolio',
        'Write-GraphPortfolioLog',
        'Export-GraphPortfolioCsv',
        'Get-GraphPortfolioDefaultOutputPath',
        'Import-GraphPortfolioModule',
        'Get-GraphPortfolioPagedResult',
        'Resolve-GraphPortfolioAssignmentTarget'
    )
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
    PrivateData          = @{
        PSData = @{
            Tags       = @('MicrosoftGraph', 'Intune', 'EntraID', 'Automation')
            ProjectUri = ''
        }
    }
}
