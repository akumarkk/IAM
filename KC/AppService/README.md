# Keycloak – Local Validation against Azure PostgreSQL

Build the Keycloak image and run it on your machine against the Azure Database for PostgreSQL server, before deploying it to App Service.

Image definition: [keycloak.Dockerfile](./keycloak.Dockerfile)

## Prerequisites

- Docker Desktop running
- Access to the Azure PostgreSQL server `<pg-server-name>.postgres.database.azure.com`
- Your public IP allowed through the server's firewall: in the Azure portal, open the PostgreSQL server, then **Networking**, then **Add current client IP address**, then **Save**
- Optional: `psql`, to test the database connection directly

## 1. Set environment variables

Run in PowerShell. Don't commit real values.

```powershell
$env:pg_host     = "<pg-server-name>.postgres.database.azure.com"
$env:passwd      = "<pgadmin password>"
$env:kc_admin_pw = "<Keycloak admin password>"
```

## 2. (Optional) Check database connectivity

```powershell
psql "host=$env:pg_host port=5432 dbname=postgres user=pgadmin sslmode=require password=$env:passwd" -c "select version();"
```

Recommended: give Keycloak its own database instead of `postgres`:

```powershell
psql "host=$env:pg_host port=5432 dbname=postgres user=pgadmin sslmode=require password=$env:passwd" -c "CREATE DATABASE keycloak;"
```

If you create it, replace `/postgres?` with `/keycloak?` in `KC_DB_URL` in step 4.

## 3. Build the image

From the repository root:

```powershell
docker build -f Deployment/Container/keycloak.Dockerfile -t keycloak-custom:test Deployment/Container
```

To pin a different Keycloak version, add `--build-arg KEYCLOAK_VERSION=<x.y>`.

## 4. Run the container

```powershell
docker rm -f keycloak-local 2>$null   # remove any previous container with this name

docker run -d --name keycloak-local -p 8080:8080 -p 9000:9000 `
  -e KC_DB_URL="jdbc:postgresql://$($env:pg_host):5432/postgres?sslmode=require" `
  -e KC_DB_USERNAME=pgadmin `
  -e KC_DB_PASSWORD=$env:passwd `
  -e KC_HOSTNAME=http://localhost:8080 `
  -e KC_BOOTSTRAP_ADMIN_USERNAME=admin `
  -e KC_BOOTSTRAP_ADMIN_PASSWORD=$env:kc_admin_pw `
  keycloak-custom:test

docker logs -f keycloak-local
```

Wait for a log line like `Keycloak <version> on JVM ... started in <n>s`. The first start takes longer because Keycloak creates its tables in the database.

## 5. Validate

| Check | URL / Command | Expected |
|---|---|---|
| Container health | `docker ps --filter name=keycloak-local` | `STATUS` shows `(healthy)` after about 90s |
| Readiness | http://localhost:9000/health/ready | `{"status":"UP", ...}` with the database check `UP` |
| Liveness | http://localhost:9000/health/live | `{"status":"UP"}` |
| Metrics | http://localhost:9000/metrics | Prometheus metrics output |
| Welcome page | http://localhost:8080 | Keycloak landing page |
| Admin console | http://localhost:8080/admin | Log in as `admin` / `$env:kc_admin_pw` |
| DB tables created | `psql ... -c "\dt"` | Keycloak tables such as `realm` and `user_entity` |

PowerShell check:

```powershell
Invoke-RestMethod http://localhost:9000/health/ready
```

## 6. (Optional) Load demo realm

The existing setup script provisions `demo-realm`, its clients, and the user `alice`:

```powershell
cd KeyCloak
.\setup-keycloak.ps1 -AdminPass $env:kc_admin_pw
```

For the SSO test apps, see [KeyCloak/README.md](../../KeyCloak/README.md).

## 7. Clean up

```powershell
docker rm -f keycloak-local
```

The realm data stays in the Azure database.

## Troubleshooting

| Symptom | Likely cause / Fix |
|---|---|
| `Conflict. The container name "/keycloak-local" is already in use` | A stopped container already has that name. Run `docker ps -a`, then `docker rm keycloak-local`. |
| `Connection attempt timed out` / `UnknownHostException` | Your IP isn't allowed through the Azure firewall, or `$env:pg_host` is wrong. |
| `password authentication failed for user "pgadmin"` | `$env:passwd` is wrong. On Single Server (legacy), the username format is `pgadmin@<pg-server-name>`. |
| `no pg_hba.conf entry ... no encryption` | The connection is missing `sslmode=require` in `KC_DB_URL`. |
| Admin password not accepted | The bootstrap admin is created only on the first start against an empty database. Later starts keep the original password. |
| Redirects to wrong host / `Invalid parameter: redirect_uri` | Check `KC_HOSTNAME`. Locally it must be `http://localhost:8080`. |
| Container exits immediately | Run `docker logs keycloak-local` and check the first `ERROR` line. |
