param(
    [string]$Subject = "CN=PsychEngineUWP",
    [string]$Password = "psychengine",
    [string]$OutDir = $PSScriptRoot
)

$ErrorActionPreference = "Stop"

$pfxPath = Join-Path $OutDir "PsychEngineUWP_Key.pfx"
$cerPath = Join-Path $OutDir "PsychEngineUWP_Key.cer"

Write-Host "Generating UWP Code Signing Certificate ($Subject)..."

$cert = New-SelfSignedCertificate `
    -Type Custom `
    -Subject $Subject `
    -KeyAlgorithm RSA `
    -KeyLength 2048 `
    -HashAlgorithm SHA256 `
    -KeyUsage DigitalSignature `
    -TextExtension @("2.5.29.37={text}1.3.6.1.5.5.7.3.3", "2.5.29.19={text}") `
    -FriendlyName "Psych Engine UWP Signing Certificate" `
    -CertStoreLocation "Cert:\CurrentUser\My" `
    -NotAfter (Get-Date).AddYears(10)

$securePwd = ConvertTo-SecureString -String $Password -Force -AsPlainText

Export-PfxCertificate -Cert $cert -FilePath $pfxPath -Password $securePwd | Out-Null
Export-Certificate -Cert $cert -FilePath $cerPath -Type CERT | Out-Null

# Clean up temporary CurrentUser\My entry so user cert store stays tidy
Remove-Item -Path "Cert:\CurrentUser\My\$($cert.Thumbprint)" -Force -ErrorAction SilentlyContinue

Write-Host "Created PFX: $pfxPath"
Write-Host "Created CER: $cerPath"
Write-Host "Thumbprint : $($cert.Thumbprint)"
