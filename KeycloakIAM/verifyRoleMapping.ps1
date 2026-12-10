param(
  [string]$BaseUrl  = "",
  [string]$Realm    = "master",
  [string]$Username = "admin",
  [string]$RoleName = "admin",
  [string]$AdminUser = "admin",
  [switch]$TestDescription,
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
# Use the role's own description; fall back to the console's i18n placeholder when the role has none
$description = if ($role.description) { $role.description } else { '${role_' + $role.name + '}' }
$uri = "$BaseUrl/admin/realms/$Realm/users/$($user.id)/role-mappings/realm"

function New-RoleBody([string]$DescriptionField = "description") {
  $payload = [ordered]@{ id = $role.id; name = $role.name }
  $payload[$DescriptionField] = $description
  $payload["composite"]   = [bool]$role.composite
  $payload["clientRole"]  = [bool]$role.clientRole
  $payload["containerId"] = $role.containerId
  ConvertTo-Json -InputObject @($payload) -Depth 5
}

# Works on Windows PowerShell 5.1 and PowerShell 7+ (no -SkipHttpErrorCheck)
function Send-RoleMapping([string]$Body) {
  $status = $null; $headers = @{}; $content = ""
  try {
    $r = Invoke-WebRequest -UseBasicParsing -Method POST -Uri $uri -Headers $h -ContentType "application/json" -Body $Body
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
  [pscustomobject]@{ Status = $status; AzureRef = $headers["x-azure-ref"]; Content = $content }
}

# Posts the same payload once per field name and compares the responses
function Test-DescriptionField([string[]]$Fields = @("description", "description1")) {
  $results = foreach ($f in $Fields) {
    $body = New-RoleBody -DescriptionField $f
    Write-Host "--- Testing field '$f' ---`n$body"
    $res = Send-RoleMapping -Body $body
    [pscustomobject]@{ Field = $f; Status = $res.Status; Passed = ($res.Status -eq 204); AzureRef = $res.AzureRef; Response = $res.Content }
  }
  $results | Format-Table Field, Status, Passed, AzureRef -AutoSize | Out-Host
  $results
}

if ($TestDescription) {
  [void](Test-DescriptionField)
  return
}

$body = New-RoleBody
Write-Host "POST $uri"
Write-Host "Body:`n$body"
$res = Send-RoleMapping -Body $body

Write-Host "HTTP $($res.Status)"
if ($res.Status -eq 204) { Write-Host "Role '$RoleName' assigned to '$Username'." }
elseif ($res.AzureRef) { Write-Host "Blocked at the edge. x-azure-ref: $($res.AzureRef)`n$($res.Content)" }
else { Write-Host $res.Content }