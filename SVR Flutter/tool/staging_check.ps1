# Validates Flutter staging defines (fail-closed against missing, placeholder, or production values),
# runs static analysis + unit tests (unless -ValidateOnly), and optionally builds a staging APK.
param(
  [string]$Defines = 'env.staging.json',
  [switch]$ValidateOnly,
  [switch]$AllowRealSideEffects,
  [switch]$BuildApk
)

$ErrorActionPreference = 'Stop'

function Get-JwtRef([string]$Token) {
  $parts = $Token.Trim().Split('.')
  if ($parts.Count -ne 3) { return $null }
  try {
    $payload = $parts[1].Replace('-', '+').Replace('_', '/')
    switch ($payload.Length % 4) {
      2 { $payload += '==' }
      3 { $payload += '=' }
    }
    $bytes = [System.Convert]::FromBase64String($payload)
    $json = [System.Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json
    if ($json.ref) { return ([string]$json.ref).Trim().ToLowerInvariant() }
    return $null
  } catch {
    return $null
  }
}

if (-not (Test-Path $Defines)) {
  throw "Missing staging defines file '$Defines'. Copy env.staging.example.json to env.staging.json with staging-only values."
}

$cfg = Get-Content $Defines -Raw | ConvertFrom-Json

$errors = @()
if ($cfg.APP_ENV -ne 'staging') {
  $errors += "APP_ENV must be `"staging`" (got `"$($cfg.APP_ENV)`")"
}

$sbUrl = ([string]$cfg.SUPABASE_URL).Trim()
$expectedRef = $null
if ([string]::IsNullOrWhiteSpace($sbUrl) -or $sbUrl -match 'YOUR-STAGING-PROJECT-REF|REPLACE_WITH_|vgdlqzytxbgphqfkqfyl') {
  $errors += 'SUPABASE_URL must be a valid non-production staging URL'
} else {
  try {
    $sbUri = [System.Uri]$sbUrl
    $isLoopback = @('localhost', '127.0.0.1', '[::1]', '::1') -contains $sbUri.Host.ToLowerInvariant()
    if ($sbUri.Scheme -ne 'https' -and -not $isLoopback) {
      $errors += "SUPABASE_URL must use https:// for non-loopback hosts (got $($sbUri.Scheme))"
    }
    if ($sbUri.Host.ToLowerInvariant() -match '^([a-z0-9-]+)\.supabase\.(co|in)$') {
      $expectedRef = $Matches[1]
    }
  } catch {
    $errors += 'SUPABASE_URL is not a valid URI'
  }
}

$anonKey = ([string]$cfg.SUPABASE_ANON_KEY).Trim()
if ([string]::IsNullOrWhiteSpace($anonKey) -or $anonKey.Length -le 20 -or $anonKey -match '^(your_|replace_|placeholder)') {
  $errors += 'SUPABASE_ANON_KEY must be set to a valid staging anon key'
} else {
  $jwtRef = Get-JwtRef $anonKey
  if ($jwtRef -eq 'vgdlqzytxbgphqfkqfyl') {
    $errors += 'SUPABASE_ANON_KEY JWT ref belongs to the production Supabase project'
  } elseif ($jwtRef -and $expectedRef -and $jwtRef -ne $expectedRef) {
    $errors += "SUPABASE_ANON_KEY JWT ref ($jwtRef) does not match SUPABASE_URL host ref ($expectedRef)"
  }
}

$apiUrl = ([string]$cfg.API_URL).Trim()
$allowLocal = ([string]$cfg.STAGING_ALLOW_LOCAL_ORIGIN).Trim().ToLowerInvariant() -eq 'true'
if ([string]::IsNullOrWhiteSpace($apiUrl) -or $apiUrl -match '(^|//)(www\.)?svr-tuition\.vercel\.app' -or $apiUrl -match 'YOUR-STAGING|REPLACE_WITH_') {
  $errors += 'API_URL must be a valid non-production staging backend URL'
} else {
  try {
    $apiUri = [System.Uri]$apiUrl
    $apiLoopback = @('localhost', '127.0.0.1', '[::1]', '::1') -contains $apiUri.Host.ToLowerInvariant()
    if ($apiLoopback -and -not $allowLocal) {
      $errors += 'API_URL is loopback without STAGING_ALLOW_LOCAL_ORIGIN=true'
    }
  } catch {
    $errors += 'API_URL is not a valid URI'
  }
}

if ($cfg.PSObject.Properties.Name -contains 'DEEP_LINK_SCHEME' -and $cfg.DEEP_LINK_SCHEME -ne 'svrtuition-staging') {
  $errors += "DEEP_LINK_SCHEME must be `"svrtuition-staging`" (got `"$($cfg.DEEP_LINK_SCHEME)`")"
}

if ($cfg.PSObject.Properties.Name -contains 'ANDROID_APPLICATION_ID' -and $cfg.ANDROID_APPLICATION_ID -ne 'com.svrtuition.app.staging') {
  $errors += "ANDROID_APPLICATION_ID must be `"com.svrtuition.app.staging`" (got `"$($cfg.ANDROID_APPLICATION_ID)`")"
}

if ($cfg.GOOGLE_DRIVE_DOUBTS_FOLDER_ID -eq '1kfOgEapbsY_c3jg8tViyGOrnkUL0rKgO') {
  $errors += 'GOOGLE_DRIVE_DOUBTS_FOLDER_ID must not point to the production Drive folder'
}

if (-not $AllowRealSideEffects) {
  foreach ($flag in @('STAGING_ALLOW_REAL_WHATSAPP', 'STAGING_ALLOW_REAL_UPI', 'STAGING_ALLOW_REAL_PUSH')) {
    if (([string]$cfg.$flag).Trim().ToLowerInvariant() -eq 'true') {
      $errors += "$flag must be false in staging unless -AllowRealSideEffects is explicitly passed"
    }
  }
}

if ($errors.Count -gt 0) {
  throw "Staging configuration failed closed:`n - $($errors -join "`n - ")"
}

if ($ValidateOnly) {
  Write-Output 'Staging defines validation PASSED.'
  return
}

flutter analyze --no-pub
if ($LASTEXITCODE) { throw 'Analysis failed' }

flutter test --no-pub
if ($LASTEXITCODE) { throw 'Tests failed' }

if ($BuildApk) {
  if (-not (Test-Path 'android/app/src/staging/google-services.json')) {
    throw 'Missing android/app/src/staging/google-services.json for com.svrtuition.app.staging'
  }
  flutter build apk --debug --flavor staging "--dart-define-from-file=$Defines"
  if ($LASTEXITCODE) { throw 'Staging APK build failed' }
}
