param(
  [string]$BaseUrl  = "",
  [string]$Realm    = "master",
  [string]$Username = "admin",
  [string]$RoleName = "admin",
  [string]$AdminUser = "admin",
  [securestring]$AdminPassword = (Read-Host "Admin password" -AsSecureString)
)

$plain = [Net.NetworkCredential]::new("", $AdminPassword).Password

# 1. Token
$token = (Invoke-RestMethod -Method POST -Uri "$BaseUrl/realms/master/protocol/openid-connect/token" `
  -ContentType "application/x-www-form-urlencoded" `
  -Body @{ grant_type = "password"; client_id = "admin-cli"; username = $AdminUser; password = $plain }).access_token
$h = @{ Authorization = "Bearer $token" }

# 2. User id and role representation
$user = (Invoke-RestMethod -Headers $h -Uri "$BaseUrl/admin/realms/$Realm/users?username=$Username&exact=true")[0]
$role = Invoke-RestMethod -Headers $h -Uri "$BaseUrl/admin/realms/$Realm/roles/$RoleName"

# 3. POST role mapping (same body the console sends)
$body = ConvertTo-Json -InputObject @($role) -Depth 5
$uri  = "$BaseUrl/admin/realms/$Realm/users/$($user.id)/role-mappings/realm"

# Works on Windows PowerShell 5.1 and PowerShell 7+ (no -SkipHttpErrorCheck)
$status = $null; $headers = @{}; $content = ""
try {
  $r = Invoke-WebRequest -UseBasicParsing -Method POST -Uri $uri -Headers $h -ContentType "application/json" -Body $body
  $status = [int]$r.StatusCode; $headers = $r.Headers; $content = $r.Content
}
catch {
  $resp = $_.Exception.Response
  if (-not $resp) { throw }
  $status = [int]$resp.StatusCode
  foreach ($k in $resp.Headers.AllKeys) { $headers[$k] = $resp.Headers[$k] }
  $stream = $resp.GetResponseStream()
  if ($stream) { $content = (New-Object IO.StreamReader($stream)).ReadToEnd() }
  elseif ($_.ErrorDetails) { $content = $_.ErrorDetails.Message }
}

Write-Host "HTTP $status"
if ($status -eq 204) { Write-Host "Role '$RoleName' assigned to '$Username'." }
elseif ($headers["x-azure-ref"]) { Write-Host "Blocked at the edge. x-azure-ref: $($headers['x-azure-ref'])`n$content" }
else { Write-Host $content }