##############################################################
# Version: ALF Lab Builder 2.2.06   (should match VERSION.txt - if this file was replaced on its own, check it is from the same release)
# 08adm.Admin-InstallAzureCli.ps1
# Optional: installs the Azure CLI on the admin station with winget (ALF Admin Console step 5)
#
# RUN ON: INSIDE the admin station VM, elevated PowerShell, after its networking is set (step 2) -
#         winget downloads the installer from the internet
# COPY IT IN: on the host, run 05.Host-CopyScriptsToVM.ps1 (Host Console step 8)
# SAFE TO RE-RUN: if the Azure CLI is already installed it shows the version and stops
#
# LEARN: The Azure CLI (az) manages Azure resources from the command line. winget installs the
#        64-bit Microsoft installer (MSI). A PowerShell window that was already open does not see
#        the new az command - open a NEW window, then run: az login
##############################################################

$WingetArgs  = @('install', '--exact', '--id', 'Microsoft.AzureCLI', '--source', 'winget', '--accept-source-agreements', '--accept-package-agreements')
$AzureCliMsi = 'https://aka.ms/installazurecliwindowsx64'   #the installer to download by hand if winget can't be used

####### End of variables ######################


#The same check the ALF Admin Console uses for the step 5 status
. (Join-Path $PSScriptRoot 'ALFGuestStatus.ps1')

$cli = Get-ALFAzureCliInstall
if ($cli.Path) {
    $version = if ($cli.Version) { $cli.Version } else { '(version not listed)' }
    Write-Host "Azure CLI $version is already installed: $($cli.Path)" -ForegroundColor Yellow
    Write-Host "To update it, open a new PowerShell window and run: az upgrade" -ForegroundColor Green
    return
}

$winget = Get-Command winget.exe -ErrorAction SilentlyContinue
if (-not $winget) {
    throw "winget was not found for this user. Sign out and back in so App Installer finishes registering, then run this step again - or download and run the Azure CLI installer: $AzureCliMsi"
}

Write-Host "Installing the Azure CLI with winget (needs internet access)" -ForegroundColor Cyan
Write-Host "  winget $($WingetArgs -join ' ')" -ForegroundColor Gray
& $winget.Source @WingetArgs
if ($LASTEXITCODE -ne 0) { throw "winget ended with exit code $LASTEXITCODE - see the messages above. You can also download the installer: $AzureCliMsi" }

$cli = Get-ALFAzureCliInstall
if (-not $cli.Path) { throw "winget finished, but az.cmd was not found. Open a new PowerShell window and run: az version" }
Write-Host ""
Write-Host "Azure CLI $($cli.Version) installed: $($cli.Path)" -ForegroundColor Green
Write-Host "Open a NEW PowerShell window (so az is on the PATH), then run: az login" -ForegroundColor Green
################
