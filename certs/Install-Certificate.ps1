#Requires -RunAsAdministrator
$ErrorActionPreference = "Stop"
$cerPath = Join-Path $PSScriptRoot "PsychEngineUWP_Key.cer"

if (-not (Test-Path $cerPath)) {
    throw "Certificate file not found: $cerPath"
}

Write-Host "Installing $cerPath into LocalMachine\TrustedPeople..."
Import-Certificate -FilePath $cerPath -CertStoreLocation "Cert:\LocalMachine\TrustedPeople" | Out-Null
Write-Host "Certificate installed successfully! You can now sideload PsychEngineUWP on Windows 10/11."
