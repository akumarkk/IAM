# Keycloak on App Service cannot reach PostgreSQL

## Symptom

The App Service app never starts. In the portal (**Diagnose and solve problems**, or the app's status), or in the platform log:

```
State: Blocked
LastError: ContainerStartupFailure
Container exited with exit code 1 during startup after 107.9s.
```

The pattern repeats on every restart:

- The image pulls successfully (`Image ... is pulled from registry`).
- The container starts (`Container is running`).
- About **90–130 seconds** later it exits with **code 1**.
- After several attempts App Service blocks the site for a minute (`Site is blocked due to multiple, consecutive cold start failures`).

Meanwhile, connecting to the database **from your own machine works**:

```powershell
psql "host=<pg-server>.postgres.database.azure.com port=5432 dbname=keycloak user=pgadmin sslmode=require" -c "select 1;"
```

## Cause

The PostgreSQL Flexible Server's firewall only allows specific client IPs, typically the IP of whoever created the server from the portal. App Service connects from Azure's own outbound IPs, which aren't on the list.

Blocked connections hang rather than being refused. Keycloak keeps retrying until its database connection times out, then exits with code 1. That's why the container runs for about 100 seconds before failing, not a few seconds.

## How to tell this apart from other startup failures

| Exit code | Time to failure | Likely cause |
|---|---|---|
| 1 | ~90–130 s | **Database unreachable (this page)** |
| 1 | a few seconds | Database `keycloak` does not exist, or wrong password |
| 2 | ~10 s | Keycloak rejected its configuration (an unknown or invalid `KC_*` setting) |
| — | image pull fails | Registry access (AcrPull) |

## Diagnose

### 1. Find the server

The server may be in a different subscription from the app. Search all subscriptions you have access to:

```powershell
foreach ($sub in (az account list --query "[].id" -o tsv)) {
  az postgres flexible-server list --subscription $sub --query "[?name=='<pg-server>'].id" -o tsv
}
```

The output contains the subscription ID and resource group:
`/subscriptions/<pg-subscription-id>/resourceGroups/<pg-rg>/providers/Microsoft.DBforPostgreSQL/flexibleServers/<pg-server>`

```powershell
$pgSub = "<pg-subscription-id>"
$pgRg  = "<pg-rg>"
```

### 2. List the firewall rules

```powershell
az postgres flexible-server firewall-rule list `
  --subscription $pgSub `
  --resource-group $pgRg `
  --server-name "<pg-server>" `
  -o table
```

If the only rules are single client IPs (for example `ClientIPAddress_...`) and there's no rule with start and end both `0.0.0.0`, App Service is blocked.

Newer `az` versions use `--server-name` for the server. With older versions, use `--name` instead.

## Fix

Allow connections from Azure services:

```powershell
az postgres flexible-server firewall-rule create `
  --subscription $pgSub `
  --resource-group $pgRg `
  --server-name "<pg-server>" `
  --name "AllowAllAzureServices" `
  --start-ip-address "0.0.0.0" `
  --end-ip-address "0.0.0.0"
```

The same setting in the portal: the server's **Networking** page, then **Allow public access from any Azure service within Azure to this server**.

Restart the app:

```powershell
az webapp restart --name "<app-name>" --resource-group "<app-rg>"
```

## Verify

The first start after the fix takes several minutes, because Keycloak creates its schema (Liquibase migrations starting from `jpa-changelog-1.0.0`). Seeing those lines in the container log confirms the database is reachable.

Once it's up:

```powershell
curl.exe -s -o NUL -w "%{http_code}`n" https://<app-name>.azurewebsites.net/realms/master
```

`200` means Keycloak is running.

## Hardening (optional)

`0.0.0.0` lets any Azure-hosted service attempt a connection; only the password keeps others out. To restrict access to this app only, replace it with one rule per App Service outbound IP:

```powershell
$i = 0
foreach ($ip in (az webapp show --name "<app-name>" --resource-group "<app-rg>" --query outboundIpAddresses -o tsv).Split(',')) {
  $i++
  az postgres flexible-server firewall-rule create --subscription $pgSub --resource-group $pgRg --server-name "<pg-server>" `
    --name "<app-name>-$i" --start-ip-address $ip --end-ip-address $ip --output none
}

az postgres flexible-server firewall-rule delete --subscription $pgSub --resource-group $pgRg --server-name "<pg-server>" `
  --name "AllowAllAzureServices" --yes
```

Outbound IPs can change if the App Service plan's pricing tier changes. Re-run this after scaling between tiers.

## Related settings that affect the first start

- **Startup time limit:** a fresh schema takes several minutes to create, longer than App Service's default 230-second limit. The ARM template sets `WEBSITES_CONTAINER_START_TIME_LIMIT=600`. Check the live value:
  ```powershell
  az webapp config appsettings list --name "<app-name>" --resource-group "<app-rg>" --query "[?name=='WEBSITES_CONTAINER_START_TIME_LIMIT'].value" -o tsv
  ```
- **Log level:** `KC_LOG_LEVEL=debug` produces thousands of lines (Hibernate, Infinispan, PostgreSQL driver), slows startup and buries the useful lines. Use `info` unless you're debugging Keycloak itself (`kcLogLevel` in `Deployment/ARM/<env>/appservice.parameters.json`).

## Reading Keycloak's own log

The platform log (`*_docker.log`) only shows App Service's view: pull, start, exit. Keycloak's output is in the container log (`*_default_docker.log`) or in Log Analytics:

```powershell
$ws = az monitor log-analytics workspace show --resource-group "<app-rg>" --workspace-name "<log-analytics-workspace>" --query customerId -o tsv
az monitor log-analytics query --workspace $ws `
  --analytics-query "AppServiceConsoleLogs | where TimeGenerated > ago(1h) | where ResultDescription has_any ('ERROR','Caused by') | project TimeGenerated, ResultDescription | order by TimeGenerated desc | take 30" `
  -o table
```
