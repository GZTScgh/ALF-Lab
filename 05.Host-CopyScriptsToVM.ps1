##############################################################
# Version: ALF Lab Builder 2.2.16   (should match VERSION.txt - if this file was replaced on its own, check it is from the same release)
# 05.Host-CopyScriptsToVM.ps1
# Copies files from the host into the DC and admin station VMs (no clipboard or network needed):
#   - Makes sure Hyper-V Time Synchronization is disabled in each VM
#   - Copies the scripts and guided guest consoles into C:\ISO
#   - Adds the ALF DC Console / ALF Admin Console shortcut to the Public Desktop (every user's desktop)
#   - Copies the Windows Server 2025 evaluation VHDX into the admin station's C:\VHDimages, only with -CopyServerVhd
#     (the checkbox on Host Console step 8; skipped if it's already there)
#
# RUN ON: the Hyper-V host, elevated PowerShell
# USE:    after the VM's OS is installed and you have signed in once
#         .\05.Host-CopyScriptsToVM.ps1                  scripts, consoles and shortcuts
#         .\05.Host-CopyScriptsToVM.ps1 -CopyServerVhd   ...and the evaluation VHDX for the admin station
#
# LEARN: Copy-VMFile uses the Hyper-V "Guest Service Interface" (VMBus), not the network.
#        It works even before the VM has an IP address.
##############################################################

param([switch]$CopyServerVhd)

#Which VMs get which scripts (a VM that doesn't exist or isn't running is skipped)
#   The NODES get their files from 11.Host-PrepareNodes.ps1 instead,
#   because each node needs its own filled-in copy of 12.Node-Configure.ps1.
$CopyPlan = [ordered]@{
    "ContosoDC1"           = "*.DC-*.ps1"       #domain controller scripts (06dc, 07dc, 08dc, 09dc)
    "{{AdminStationName}}" = "*.Admin-*.ps1"    #admin station scripts (08adm configure, optional Azure CLI install) - name set in the Lab Builder
}

$GuestLaunchers = @{
    "ContosoDC1" = "Launch-ALFDCConsole.cmd"
    "{{AdminStationName}}" = "Launch-ALFAdminConsole.cmd"
}
$ConsoleFiles = @("ALFGuestConsole.ps1", "ALFGuestStepRunner.ps1", "ALFGuestStatus.ps1", "ALFGuestDisplay.ps1")
#Extra tools for one VM only: the admin station watches the Azure Local deployment from here
$GuestExtraFiles = @{
    "{{AdminStationName}}" = @("ALFDeploymentTroubleshooter.ps1", "AzureLocal-DeploymentTroubleshooter.ps1")
}
#Large images for one VM only, copied once and only with -CopyServerVhd: the admin station can get the
#Windows Server 2025 evaluation VHDX (Host Console step 2 downloads it; same path as $ServerVhd in 01 and $SourceVhd in 04dc/04adm)
$ServerVhd = "C:\ISO\26100.1742.amd64fre.ge_release_svc_refresh.240906-0331_server_serverdatacentereval_en-us.vhdx"
$GuestImageFiles = @{
    "{{AdminStationName}}" = @($ServerVhd)
}

$SourceFolder = "C:\ISO"     #where the scripts are on the host
$GuestFolder  = "C:\ISO"     #where they go inside the VM
$GuestImageFolder = "C:\VHDimages"   #where the evaluation VHDX goes inside the VM (kept apart from the scripts)

####### End of variables ######################


#Stop if this is the template (values not filled in by the Lab Builder yet)
if ("$($CopyPlan.Keys)" -match '\{\{') {
    throw "This script still has placeholders ({{...}}). Open the Planning Console (Launch-ALFLabBuilder.cmd), fill in the values, and use 'Roll out scripts'."
}

function Copy-ALFGuestConsoleShortcut {
    param(
        [string]$VMName,
        [string]$GuestFolder,
        [ValidateSet('Launch-ALFDCConsole.cmd', 'Launch-ALFAdminConsole.cmd')][string]$Launcher
    )
    $consoleName = if ($Launcher -eq 'Launch-ALFDCConsole.cmd') { 'DC' } else { 'Admin' }
    $description = if ($consoleName -eq 'DC') { 'Open the ALF Lab Builder Domain Controller Console' } else { 'Open the ALF Lab Builder Admin Station Console' }
    $temp = Join-Path ([IO.Path]::GetTempPath()) ('ALF-' + $consoleName + '-Console-' + [guid]::NewGuid().ToString('N') + '.lnk')
    $shell = $null
    $shortcut = $null
    try {
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($temp)
        $shortcut.TargetPath = Join-Path $GuestFolder $Launcher
        $shortcut.WorkingDirectory = $GuestFolder
        $shortcut.Description = $description
        $shortcut.IconLocation = 'C:\Windows\System32\shell32.dll,18'
        $shortcut.Save()
        $destination = "C:\Users\Public\Desktop\ALF $consoleName Console.lnk"
        Copy-VMFile -Name $VMName -SourcePath $temp -DestinationPath $destination -CreateFullPath -FileSource Host -Force -ErrorAction Stop
        Write-Host "  $consoleName desktop shortcut: $destination -> $($shortcut.TargetPath)" -ForegroundColor Green
    }
    catch {
        Write-Warning "$consoleName desktop shortcut was not created: $($_.Exception.Message). The console can still be opened from $GuestFolder\$Launcher."
    }
    finally {
        if ($shortcut -and [Runtime.InteropServices.Marshal]::IsComObject($shortcut)) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shortcut) }
        if ($shell -and [Runtime.InteropServices.Marshal]::IsComObject($shell)) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell) }
        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force }
    }
}

#Copies a large image into the VM once.
#LEARN: Copy-VMFile without -Force never overwrites - if the file is already in the VM, Hyper-V answers
#       "The file exists" (0x80070050), so an image copied by an earlier run is skipped instead of copied again.
function Copy-ALFGuestImage([string]$VMName, [string]$SourcePath, [string]$GuestFolder) {
    $name = Split-Path $SourcePath -Leaf
    $destination = Join-Path $GuestFolder $name
    if (-not (Test-Path -LiteralPath $SourcePath -PathType Leaf)) {
        Write-Warning "$name is not on the host ($SourcePath). Download it with Host Console step 2, then run this step again."
        return
    }
    $sizeGB = [math]::Round((Get-Item -LiteralPath $SourcePath).Length / 1GB, 1)
    Write-Host "  $name ($sizeGB GB) - this can take several minutes" -ForegroundColor Cyan
    try {
        Copy-VMFile -Name $VMName -SourcePath $SourcePath -DestinationPath $destination -CreateFullPath -FileSource Host -ErrorAction Stop
        Write-Host "    Copied to $destination in $VMName" -ForegroundColor Green
    }
    catch {
        if ($_.Exception.Message -match '0x80070050|file exists') {
            Write-Host "    Already in $destination in $VMName - skipped. If an earlier copy was interrupted, delete that file in $VMName and run this step again." -ForegroundColor Yellow
        }
        else {
            Write-Warning "$name was not copied into ${VMName}: $($_.Exception.Message) Check the free space on its C: drive and run this step again."
        }
    }
}

foreach ($VMName in $CopyPlan.Keys) {
    $Filter = $CopyPlan[$VMName]
    Write-Host "Copying $Filter to $VMName" -ForegroundColor Cyan

    $vm = Get-VM -Name $VMName -ErrorAction SilentlyContinue
    if (-not $vm)                { Write-Warning "$VMName doesn't exist yet - skipping"; continue }
    Write-Host "  Disable Hyper-V Time Synchronization on $VMName" -ForegroundColor Cyan
    Disable-VMIntegrationService -VMName $VMName -Name "Time Synchronization" -ErrorAction Stop
    if ($vm.State -ne "Running") { Write-Warning "$VMName is not running - skipping"; continue }

    $Scripts = @(Get-ChildItem -Path $SourceFolder -Filter $Filter -File)
    if (-not $Scripts) { Write-Warning "No scripts matching '$Filter' in $SourceFolder"; continue }
    $Required = @($ConsoleFiles) + @($GuestLaunchers[$VMName]) + @($GuestExtraFiles[$VMName] | Where-Object { $_ })
    $Missing = @($Required | Where-Object { -not (Test-Path -LiteralPath (Join-Path $SourceFolder $_) -PathType Leaf) })
    if ($Missing.Count) { throw "Guest console files missing from rollout: $($Missing -join ', '). Roll out the complete release again." }
    $Scripts += @($Required | ForEach-Object { Get-Item -LiteralPath (Join-Path $SourceFolder $_) })

    #Guest services must be on
    Enable-VMIntegrationService -VMName $VMName -Name "Guest Service Interface"

    foreach ($Script in $Scripts) {
        Write-Host "  $($Script.Name)" -ForegroundColor Cyan
        Copy-VMFile -Name $VMName -SourcePath $Script.FullName `
            -DestinationPath (Join-Path $GuestFolder $Script.Name) `
            -CreateFullPath -FileSource Host -Force
    }
    Copy-ALFGuestConsoleShortcut $VMName $GuestFolder ($GuestLaunchers[$VMName])
    $Images = @($GuestImageFiles[$VMName] | Where-Object { $_ })
    if ($CopyServerVhd) {
        foreach ($Image in $Images) { Copy-ALFGuestImage $VMName $Image $GuestImageFolder }
    }
    elseif ($Images.Count) {
        Write-Host "  Evaluation VHDX not copied (optional - tick the box on Host Console step 8, or run with -CopyServerVhd)" -ForegroundColor Gray
    }
}

Write-Host "Done. Inside the VM the scripts are in $GuestFolder" -ForegroundColor Green
Write-Host "On the DC or admin station: use the matching ALF Console shortcut on the Public Desktop, available to local and domain users, or the launcher in $GuestFolder. Existing elevation prompts still apply." -ForegroundColor Green
Write-Host "Guest consoles detect progress automatically. Reopen the same console after any restart." -ForegroundColor Green
################
