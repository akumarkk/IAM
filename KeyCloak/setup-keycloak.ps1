param(
    [string]$Container = "keycloak-local",
    [string]$ServerUrl = "http://localhost:8080",
    [string]$AdminUser = "admin",
    [string]$AdminPass = "admin",
    [string]$Realm = "demo-realm"
)

$ErrorActionPreference = "Stop"
$kcadm = "/opt/keycloak/bin/kcadm.sh"

function Invoke-KcAdm {
    param([string[]]$KcArgs)
    & docker exec $Container $kcadm @KcArgs
    if ($LASTEXITCODE -ne 0) {
        throw "kcadm.sh failed: $($KcArgs -join ' ')"
    }
}

function Invoke-KcAdmJson {
    param([string[]]$KcArgs, [string]$Json)
    $Json | & docker exec -i $Container $kcadm @KcArgs
    if ($LASTEXITCODE -ne 0) {
        throw "kcadm.sh (stdin) failed: $($KcArgs -join ' ')"
    }
}

Write-Host "1. Authenticating kcadm against $ServerUrl..."
Invoke-KcAdm @("config", "credentials", "--server", $ServerUrl, "--realm", "master", "--user", $AdminUser, "--password", $AdminPass)

Write-Host "2. Creating realm '$Realm' (if missing)..."
$existingRealm = & docker exec $Container $kcadm get "realms/$Realm" 2>$null
if ($LASTEXITCODE -ne 0) {
    Invoke-KcAdm @("create", "realms", "-s", "realm=$Realm", "-s", "enabled=true")
} else {
    Write-Host "   Realm '$Realm' already exists."
}

Write-Host "3. Creating realm roles..."
foreach ($role in @("app-user", "app-admin")) {
    & docker exec $Container $kcadm get "roles/$role" -r $Realm 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Invoke-KcAdm @("create", "roles", "-r", $Realm, "-s", "name=$role")
    }
}

Write-Host "4. Creating realm groups and mapping roles..."
foreach ($group in @("developers", "admins")) {
    $existingGroup = & docker exec $Container $kcadm get groups -r $Realm -q "search=$group" --fields id,name --format csv --noquotes
    if (-not ($existingGroup | Where-Object { $_ -match ",$group$" })) {
        Invoke-KcAdm @("create", "groups", "-r", $Realm, "-s", "name=$group")
    }
}
Invoke-KcAdm @("add-roles", "-r", $Realm, "--gname", "developers", "--rolename", "app-user")
Invoke-KcAdm @("add-roles", "-r", $Realm, "--gname", "admins", "--rolename", "app-user", "--rolename", "app-admin")

Write-Host "5. Creating public OIDC clients (demo-app on :3001, demo-app-2 on :3002)..."
$clients = @(
    @{ Id = "demo-app";   Port = "3001"; Roles = @("viewer", "editor") },
    @{ Id = "demo-app-2"; Port = "3002"; Roles = @("viewer", "auditor") }
)

foreach ($c in $clients) {
    $clientId = $c.Id
    $port = $c.Port
    $uuid = (& docker exec $Container $kcadm get clients -r $Realm -q "clientId=$clientId" --fields id --format csv --noquotes | Select-Object -First 1)

    $clientJson = @{
        clientId = $clientId
        enabled = $true
        publicClient = $true
        standardFlowEnabled = $true
        directAccessGrantsEnabled = $false
        redirectUris = @("http://localhost:${port}/*")
        webOrigins = @("http://localhost:${port}")
        attributes = @{
            "pkce.code.challenge.method" = "S256"
            "post.logout.redirect.uris" = "http://localhost:${port}/*"
        }
    } | ConvertTo-Json -Depth 4 -Compress

    if ([string]::IsNullOrWhiteSpace($uuid)) {
        Invoke-KcAdmJson -KcArgs @("create", "clients", "-r", $Realm, "-f", "-") -Json $clientJson
        $uuid = (& docker exec $Container $kcadm get clients -r $Realm -q "clientId=$clientId" --fields id --format csv --noquotes | Select-Object -First 1)
    } else {
        Write-Host "   Client '$clientId' already exists; updating settings..."
        Invoke-KcAdmJson -KcArgs @("update", "clients/$uuid", "-r", $Realm, "-f", "-") -Json $clientJson
    }

    foreach ($cRole in $c.Roles) {
        & docker exec $Container $kcadm get "clients/$uuid/roles/$cRole" -r $Realm 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) {
            Invoke-KcAdm @("create", "clients/$uuid/roles", "-r", $Realm, "-s", "name=$cRole")
        }
    }
}

Write-Host "6. Creating demo user 'alice' (password: alice123)..."
$userId = (& docker exec $Container $kcadm get users -r $Realm -q "username=alice" --fields id --format csv --noquotes | Select-Object -First 1)
if ([string]::IsNullOrWhiteSpace($userId)) {
    Invoke-KcAdm @("create", "users", "-r", $Realm, "-s", "username=alice", "-s", "enabled=true", "-s", "email=alice@example.com", "-s", "emailVerified=true", "-s", "firstName=Alice", "-s", "lastName=Demo")
    $userId = (& docker exec $Container $kcadm get users -r $Realm -q "username=alice" --fields id --format csv --noquotes | Select-Object -First 1)
}
Invoke-KcAdm @("set-password", "-r", $Realm, "--username", "alice", "--new-password", "alice123")

Write-Host "7. Assigning 'alice' to group 'developers' and client roles..."
$devGroupId = (& docker exec $Container $kcadm get groups -r $Realm -q "search=developers" --fields id --format csv --noquotes | Select-Object -First 1)
if (-not [string]::IsNullOrWhiteSpace($devGroupId)) {
    Invoke-KcAdm @("update", "users/$userId/groups/$devGroupId", "-r", $Realm, "-s", "realm=$Realm", "-s", "userId=$userId", "-s", "groupId=$devGroupId", "-n")
}
Invoke-KcAdm @("add-roles", "-r", $Realm, "--uusername", "alice", "--cclientid", "demo-app", "--rolename", "viewer")
Invoke-KcAdm @("add-roles", "-r", $Realm, "--uusername", "alice", "--cclientid", "demo-app-2", "--rolename", "viewer")

Write-Host "Done! Realm '$Realm' is ready."
