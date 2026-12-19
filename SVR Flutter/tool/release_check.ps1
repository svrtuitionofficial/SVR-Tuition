# Run in a dedicated release checkout with the approved mobile-only defines.
param([Parameter(Mandatory)][string]$Defines, [Parameter(Mandatory)][string]$UploadSha256)
$ErrorActionPreference = 'Stop'
if (Test-Path build/app/outputs/bundle/prodRelease/app-prod-release.aab) { throw 'Preserve existing bundle and use a clean build directory.' }
flutter analyze --no-pub
if ($LASTEXITCODE) { throw 'Analysis failed' }
flutter test --no-pub
if ($LASTEXITCODE) { throw 'Tests failed' }
flutter build appbundle --release --flavor prod "--dart-define-from-file=$Defines"
if ($LASTEXITCODE) { throw 'Bundle failed' }
$aab = 'build/app/outputs/bundle/prodRelease/app-prod-release.aab'
$verification = jarsigner -J-Duser.language=en -verify $aab
if ($LASTEXITCODE -or -not ($verification -match 'jar verified\.') -or ($verification -match 'unsigned entries')) { throw 'Signature verification failed' }
$cert = keytool -J-Duser.language=en -printcert -jarfile $aab
$expected = $UploadSha256 -replace '[: ]',''
if ($LASTEXITCODE -or $expected -notmatch '^[0-9a-f]{64}$' -or -not (($cert -replace '[: ]','') -match "^SHA256$expected$")) { throw 'Check Play upload certificate' }
Get-FileHash $aab
bundletool dump manifest "--bundle=$aab" --module=base
if ($LASTEXITCODE) { throw 'Manifest unavailable' }
