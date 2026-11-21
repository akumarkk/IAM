# Keycloak SSO & Single Logout Demo Setup

This guide provisions the `demo-realm` realm, realm roles, realm groups, OIDC clients (`demo-app` and `demo-app-2`), and a test user using Keycloak's built-in `kcadm.sh` CLI inside the `keycloak-local` container.

## 1. Start Keycloak

From `KeyCloak\`:

```powershell
docker compose -f docker-compose-keycloak.yaml up -d
```

Wait until Keycloak is ready at `http://localhost:8080` (Admin Console: `http://localhost:8080/admin`, credentials `admin` / `admin`).

## 2. Automated Setup (Recommended)

Run [setup-keycloak.ps1](./setup-keycloak.ps1) from `KeyCloak\`:

```powershell
.\setup-keycloak.ps1
```

This idempotently creates:
- **Realm:** `demo-realm`
- **Realm Roles:** `app-user`, `app-admin`
- **Realm Groups:**
  - `developers` (mapped to `app-user`)
  - `admins` (mapped to `app-user`, `app-admin`)
- **Public OIDC Clients (PKCE `S256`, Standard Flow):**
  - `demo-app` → `http://localhost:3001/*` (client roles: `viewer`, `editor`)
  - `demo-app-2` → `http://localhost:3002/*` (client roles: `viewer`, `auditor`)
- **Test User:** `alice` / `alice123` (member of `developers`, with `viewer` client role on both clients)

## 3. Manual CLI Reference (`kcadm.sh`)

If you prefer running commands one by one inside the container:

```powershell
# Authenticate kcadm
docker exec keycloak-local /opt/keycloak/bin/kcadm.sh config credentials `
  --server http://localhost:8080 --realm master --user admin --password admin

# Create realm
docker exec keycloak-local /opt/keycloak/bin/kcadm.sh create realms `
  -s realm=demo-realm -s enabled=true

# Create realm roles
docker exec keycloak-local /opt/keycloak/bin/kcadm.sh create roles -r demo-realm -s name=app-user
docker exec keycloak-local /opt/keycloak/bin/kcadm.sh create roles -r demo-realm -s name=app-admin

# Create groups and map roles
docker exec keycloak-local /opt/keycloak/bin/kcadm.sh create groups -r demo-realm -s name=developers
docker exec keycloak-local /opt/keycloak/bin/kcadm.sh add-roles -r demo-realm --gname developers --rolename app-user

# Create a public OIDC client (demo-app on port 3001)
@'
{
  "clientId": "demo-app",
  "enabled": true,
  "publicClient": true,
  "standardFlowEnabled": true,
  "directAccessGrantsEnabled": false,
  "redirectUris": ["http://localhost:3001/*"],
  "webOrigins": ["http://localhost:3001"],
  "attributes": {
    "pkce.code.challenge.method": "S256",
    "post.logout.redirect.uris": "http://localhost:3001/*"
  }
}
'@ | docker exec -i keycloak-local /opt/keycloak/bin/kcadm.sh create clients -r demo-realm -f -

# Create user and set password
docker exec keycloak-local /opt/keycloak/bin/kcadm.sh create users -r demo-realm `
  -s username=alice -s enabled=true -s email=alice@example.com -s emailVerified=true
docker exec keycloak-local /opt/keycloak/bin/kcadm.sh set-password -r demo-realm `
  --username alice --new-password alice123

# Assign realm role & client role to user
docker exec keycloak-local /opt/keycloak/bin/kcadm.sh add-roles -r demo-realm `
  --uusername alice --rolename app-user
docker exec keycloak-local /opt/keycloak/bin/kcadm.sh add-roles -r demo-realm `
  --uusername alice --cclientid demo-app --rolename viewer
```

## 4. Run the SSO Demo Apps

Serve [Appls/sso-test/index.html](./Appls/sso-test/index.html) over HTTP (do **not** open as `file://`) in two terminals to test SSO and Single Logout across clients:

```powershell
# Terminal 1 (serves demo-app)
cd Appls\sso-test
python -m http.server 3001
```

```powershell
# Terminal 2 (serves demo-app-2)
cd Appls\sso-test
python -m http.server 3002
```

Open `http://localhost:3001` and `http://localhost:3002`, log in as `alice` / `alice123` on one tab, and refresh or click **Single Logout** on the other.
