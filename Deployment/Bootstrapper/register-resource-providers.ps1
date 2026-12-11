<#
.SYNOPSIS
  Registers the Azure resource providers the Keycloak deployment needs in a subscription.

.DESCRIPTION
  One-time bootstrap step. Registration is a subscription-level action, so the
  pipeline identity (scoped to resource groups) cannot do it itself; run this as
  someone with Contributor or Owner on the subscription.

  Safe to re-run: providers that are already registered are skipped.

.EXAMPLE
  ./register-resource-providers.ps1 -SubscriptionId <>

.EXAMPLE
  ./register-resource-providers.ps1 -SubscriptionId <sub-id> -NoWait
#>
param(
    [Parameter(Mandatory)]
    [string] $SubscriptionId,

    [string[]] $Namespaces = @(
        'Microsoft.ContainerRegistry',   # shared registry
        'Microsoft.Web',                 # App Service plan + app
        'Microsoft.ManagedIdentity',     # app's user-assigned identity
        'Microsoft.OperationalInsights', # Log Analytics workspace
        'Microsoft.Insights',            # diagnostic settings
        'Microsoft.KeyVault'             # Key Vault
    ),

    # Return right after requesting registration instead of waiting for it to finish.
    [switch] $NoWait,

    [int] $TimeoutMinutes = 15
)

$ErrorActionPreference = 'Stop'

function Get-ProviderState([string] $Namespace) {
    az provider show --namespace $Namespace --subscription $SubscriptionId --query registrationState --output tsv
    if ($LASTEXITCODE -ne 0) { throw "Could not read provider '$Namespace'. Are you logged in (az login) with access to $SubscriptionId?" }
}

Write-Host "Subscription: $SubscriptionId" -ForegroundColor Cyan

$pending = @()
foreach ($ns in $Namespaces) {
    $state = Get-ProviderState $ns
    if ($state -eq 'Registered') {
        Write-Host "  $ns already registered"
        continue
    }
    Write-Host "  $ns is '$state', registering..." -ForegroundColor Yellow
    az provider register --namespace $ns --subscription $SubscriptionId --output none
    if ($LASTEXITCODE -ne 0) { throw "Failed to register '$ns'. Registering needs Contributor or Owner on the subscription." }
    $pending += $ns
}

if (-not $pending) {
    Write-Host "All providers registered." -ForegroundColor Green
    return
}

if ($NoWait) {
    Write-Host "Registration requested for: $($pending -join ', '). It finishes in a few minutes." -ForegroundColor Green
    return
}

$deadline = (Get-Date).AddMinutes($TimeoutMinutes)
while ($pending -and (Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 15
    $pending = @($pending | Where-Object { (Get-ProviderState $_) -ne 'Registered' })
    if ($pending) { Write-Host "  waiting on: $($pending -join ', ')" }
}

if ($pending) {
    throw "Still not registered after $TimeoutMinutes minutes: $($pending -join ', '). Re-run later to check."
}

Write-Host "All providers registered." -ForegroundColor Green
