##############################################################
# Version: ALF Lab Builder 2.2.14   (should match VERSION.txt - if this file was replaced on its own, check it is from the same release)
# 01.Host-PrepareDataDisk.ps1
# Prepares the lab host:
#   1. Attempts the optional time-zone change (falls back to Eastern Standard Time if anything fails)
#   2. Adds an "ALF Host Console" shortcut to your desktop, to open the Host Console again
#   3. Checks this VM can run Hyper-V (nested virtualization) - stops unless you type YES
#   4. Brings the 1 TB data disk online as F: and creates C:\ISO and F:\VMs
#   5. Gets the two install images into C:\ISO (downloads them if missing)
#      (with -DiskOnly it stops after step 4 - the Host Console downloads the images itself)
#        - Windows Server 2025 evaluation VHDX  (for the domain controller)
#        - Azure Local ISO                      (for the cluster nodes)
#
# RUN ON: the Hyper-V host (Azure VM), elevated PowerShell
#
# BEFORE YOU RUN THIS (one time, typed by hand):
#   New-Item -Path C:\ISO -ItemType Directory -Force
#   ...copy all the lab .ps1 files into C:\ISO, then:
#   Get-ChildItem C:\ISO\*.ps1 | Unblock-File
#   Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
#   cd C:\ISO
#   .\01.Host-PrepareDataDisk.ps1
#
# LEARN: A new Azure data disk arrives "RAW" - no partition table, no file system.
#        We only touch RAW disks bigger than 900 GB, so the OS disk is never at risk.
#        ReFS + 64 KB clusters is the recommended format for volumes holding VHDX files.
#        Downloading INSIDE the Azure VM is much faster than uploading through RDP -
#        the files come straight from Microsoft's network.
##############################################################

#-DiskOnly: time zone, desktop shortcut, Hyper-V check, data disk and folders only. The Host Console runs it this way and
#           downloads the two images itself, with a progress bar.
param([switch]$DiskOnly)

#Time zone - set in the Lab Builder (detected from the PC running it). If it can't be set, Eastern Standard Time is tried.
$TimeZone     = "{{TimeZone}}"

#Desktop shortcut that opens the Host Console again (points to Launch-ALFHostConsole.cmd beside this script)
$ConsoleShortcutName = "ALF Host Console.lnk"

#Data disk
$DriveLetter  = "F"
$VolumeLabel  = "LabData"
$MinDiskSize  = 900GB
$LabFolders   = @("C:\ISO", "F:\VMs")    #C:\ISO = scripts + images.  F:\VMs = every lab VM

#Image 1 - Windows Server 2025 evaluation VHDX (domain controller)
#LEARN: This is the Evaluation Center's "VHD download 64-bit edition" (English) link from
#       https://www.microsoft.com/en-us/evalcenter/download-windows-server-2025
#       It's a go.microsoft.com/fwlink link that points to the current evaluation build.
#       If the download ever fails, copy a fresh link from that page and paste it here.
$ServerVhd    = "C:\ISO\26100.1742.amd64fre.ge_release_svc_refresh.240906-0331_server_serverdatacentereval_en-us.vhdx"
$ServerVhdUrl = "https://go.microsoft.com/fwlink/?linkid=2345826&clcid=0x409&culture=en-us&country=us"
$ServerVhdPage = "https://www.microsoft.com/en-us/evalcenter/download-windows-server-2025"

#Image 2 - Azure Local ISO (cluster nodes)
#LEARN: aka.ms/hcireleaseimage/<release> points to the Azure Local ISO for that release.
#       The release is the YYMM number chosen in the Lab Builder (2608 = August 2026).
#       $AzureLocalPage is Microsoft's OS image tracking table (Azure-Samples on GitHub): every Azure Local
#       solution version with its OS image download link. The Host Console's step 3 'Open page' opens it,
#       and if $AzureLocalIsoUrl is ever blank this script opens it and waits for you to download the ISO.
#       The download keeps Microsoft's file name (...LCM.12.<release>.x.y...iso); an ISO
#       already in C:\ISO with that name for the same release is used as is - it is not
#       downloaded again. Before downloading, the link is checked: if it doesn't lead to that
#       release's ISO (Microsoft hasn't published it yet), the script stops and says so.
#       $AzureLocalIso is the name for an ISO you save there yourself.
$AzureLocalImageRelease = "{{AzureLocalImageRelease}}"   #set in the Lab Builder (2601-2611)
$AzureLocalIso    = "C:\ISO\AzureLocal-{{AzureLocalImageRelease}}.iso"
$AzureLocalIsoUrl = "https://aka.ms/hcireleaseimage/{{AzureLocalImageRelease}}"
$AzureLocalPage   = "https://github.com/Azure-Samples/AzureLocal/blob/main/os-image/os-image-tracking-table.md"

####### End of variables ######################


#========== TIME ZONE ==========
#LEARN: Azure VMs start in UTC. Setting the host to the same time zone as the rest of the lab
#       makes Hyper-V, event log and script timestamps line up with the DC, admin station and nodes.
#       This only changes how the time is SHOWN - the clock itself still comes from Azure.
#       If the planned time zone can't be set for any reason (unknown ID, lookup or Set-TimeZone failure),
#       Eastern Standard Time is tried instead. If that fails too, a warning is shown and step 1 carries on.
function Set-ALFOptionalHostTimeZone([string]$RequestedId) {
    $fallback = 'Eastern Standard Time'
    function Set-ALFHostTimeZoneId([string]$Id) {
        $available = @(Get-TimeZone -ListAvailable -ErrorAction Stop)
        if (-not ($available | Where-Object Id -eq $Id)) { throw 'it is unavailable on this host.' }
        if ((Get-TimeZone -ErrorAction Stop).Id -eq $Id) {
            Write-Host "    Already $Id - skipping." -ForegroundColor Yellow
            return
        }
        Set-TimeZone -Id $Id -ErrorAction Stop
        Write-Host "    Set to $Id." -ForegroundColor Cyan
    }
    if ([string]::IsNullOrWhiteSpace($RequestedId) -or $RequestedId -match '\{\{|^<TimeZone>$') {
        Write-Host '    Optional time zone not supplied - keeping the current setting.' -ForegroundColor Yellow
        return
    }
    try {
        Set-ALFHostTimeZoneId $RequestedId
        return
    }
    catch {
        if ($RequestedId -eq $fallback) {
            Write-Host "    Optional time-zone change skipped: $($_.Exception.Message) Host configuration will continue." -ForegroundColor Yellow
            return
        }
        Write-Host "    Time zone '$RequestedId' could not be set: $($_.Exception.Message) Trying $fallback." -ForegroundColor Yellow
    }
    try { Set-ALFHostTimeZoneId $fallback }
    catch {
        Write-Host "    Optional time-zone change skipped: $fallback could not be set either: $($_.Exception.Message) Host configuration will continue." -ForegroundColor Yellow
    }
}

Write-Host "Setting optional time zone" -ForegroundColor Cyan
Set-ALFOptionalHostTimeZone $TimeZone


#========== HOST CONSOLE DESKTOP SHORTCUT ==========
#LEARN: The shortcut goes on the desktop of the account running this script - the account you signed in
#       with (elevating keeps the same account). It opens Launch-ALFHostConsole.cmd in this folder, which
#       asks for administrator rights. Running step 1 again refreshes it; if it can't be made, step 1 carries on.
function Add-ALFHostConsoleShortcut([string]$Folder, [string]$Desktop) {
    $shell = $null
    $shortcut = $null
    try {
        $launcher = Join-Path $Folder 'Launch-ALFHostConsole.cmd'
        if (-not (Test-Path -LiteralPath $launcher -PathType Leaf)) { throw "$launcher was not found." }
        if ([string]::IsNullOrWhiteSpace($Desktop)) { throw 'This account has no desktop folder.' }
        $path = Join-Path $Desktop $ConsoleShortcutName
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($path)
        $shortcut.TargetPath = $launcher
        $shortcut.WorkingDirectory = $Folder
        $shortcut.Description = 'Open the ALF Lab Builder Host Console'
        $shortcut.IconLocation = 'C:\Windows\System32\shell32.dll,18'
        $shortcut.Save()
        Write-Host "    $path -> $launcher" -ForegroundColor Cyan
    }
    catch {
        Write-Host "    Desktop shortcut not created: $($_.Exception.Message) Open the Host Console with Launch-ALFHostConsole.cmd in $Folder." -ForegroundColor Yellow
    }
    finally {
        if ($shortcut -and [Runtime.InteropServices.Marshal]::IsComObject($shortcut)) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shortcut) }
        if ($shell -and [Runtime.InteropServices.Marshal]::IsComObject($shell)) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell) }
    }
}

Write-Host "Adding the Host Console shortcut to your desktop" -ForegroundColor Cyan
Add-ALFHostConsoleShortcut $PSScriptRoot ([Environment]::GetFolderPath('Desktop'))


#========== HELPER: download a large file safely ==========
#LEARN: BITS (Background Intelligent Transfer Service) is Windows' built-in download engine.
#       It's much faster than Invoke-WebRequest for multi-GB files and shows a progress bar.
#       We download to a temporary ".download" name so a half-finished file is never used.
function Get-LabFile {
    param([string]$Url, [string]$Destination, [string]$Name, [double]$MinSizeGB)

    $TempFile = "$Destination.download"
    Write-Host "    Downloading $Name..." -ForegroundColor Cyan
    try {
        Start-BitsTransfer -Source $Url -Destination $TempFile -DisplayName $Name -ErrorAction Stop
    }
    catch {
        Write-Host "    BITS failed ($($_.Exception.Message)) - retrying with Invoke-WebRequest" -ForegroundColor Yellow
        $ProgressPreference = "SilentlyContinue"   #the progress bar makes Invoke-WebRequest very slow
        Invoke-WebRequest -Uri $Url -OutFile $TempFile -UseBasicParsing
        $ProgressPreference = "Continue"
    }

    #A tiny file means we downloaded a web page instead of the image
    $SizeGB = [math]::Round((Get-Item $TempFile).Length / 1GB, 1)
    if ($SizeGB -lt $MinSizeGB) {
        Remove-Item $TempFile -Force
        throw "$Name download is only $SizeGB GB - the link is probably wrong or expired. Copy a fresh link."
    }
    Move-Item -Path $TempFile -Destination $Destination -Force
    Write-Host "    Downloaded: $Destination ($SizeGB GB)" -ForegroundColor Green
}

#========== HELPER: wait for a browser download, then move it to C:\ISO ==========
#A file whose name matches every -KeepNameLike pattern keeps its own name in the destination folder.
#Returns the final path.
function Wait-ForBrowserDownload {
    param([string]$Page, [string]$Pattern, [string]$Destination, [string]$Name, [double]$MinSizeGB, [string[]]$KeepNameLike)

    $Downloads = Join-Path $env:USERPROFILE "Downloads"
    Write-Host "    Opening $Name download page in the browser..." -ForegroundColor Cyan
    Start-Process $Page
    Write-Host "    Download $Name in the browser (it saves to $Downloads)." -ForegroundColor Yellow
    Read-Host "    Press Enter here when the download has FINISHED" | Out-Null

    $File = Get-ChildItem -Path $Downloads -Filter $Pattern -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $File) { throw "No file matching '$Pattern' found in $Downloads - download it, then run this script again" }

    $SizeGB = [math]::Round($File.Length / 1GB, 1)
    if ($SizeGB -lt $MinSizeGB) { throw "$($File.Name) is only $SizeGB GB - is the download still running?" }

    if ($KeepNameLike -and -not ($KeepNameLike | Where-Object { $File.Name -notlike $_ })) {
        $Destination = Join-Path (Split-Path $Destination) $File.Name
    }
    Write-Host "    Moving $($File.Name) to $Destination" -ForegroundColor Cyan
    Move-Item -LiteralPath $File.FullName -Destination $Destination -Force
    Write-Host "    Ready: $Destination ($SizeGB GB)" -ForegroundColor Green
    return $Destination
}


Write-Host "Preparing the lab host: $env:COMPUTERNAME" -ForegroundColor Cyan

#Show the host size - default guests need 78 GB RAM in total (2 x 36 GB nodes + 2 GB DC + 4 GB admin station)
Write-Host "  Host resources" -ForegroundColor Cyan
$cs = Get-CimInstance Win32_ComputerSystem
Write-Host "    Logical processors: $($cs.NumberOfLogicalProcessors)"
Write-Host "    Memory            : $([math]::Round($cs.TotalPhysicalMemory/1GB)) GB"

#No sense building anything if this VM size can't run Hyper-V
#LEARN: Azure turns nested virtualization on for supported sizes - you can't switch it on inside the VM.
. (Join-Path $PSScriptRoot 'ALFNodeSettings.ps1')
Write-Host "  Check this VM can run Hyper-V" -ForegroundColor Cyan
Assert-ALFHyperVCapable 'step 1'

#Create C:\ISO first (holds the scripts and the two images)
Write-Host "  Create C:\ISO" -ForegroundColor Cyan
New-Item -Path "C:\ISO" -ItemType Directory -Force | Out-Null


#========== DATA DISK ==========

#Show all disks
Write-Host "  Current disks" -ForegroundColor Cyan
Get-Disk | Format-Table Number, FriendlyName, @{n='SizeGB';e={[math]::Round($_.Size/1GB)}}, PartitionStyle, OperationalStatus, BusType -AutoSize

#Bring the data disk online and format it (skips if F: already exists)
Write-Host "  Bring the data disk online as ${DriveLetter}:" -ForegroundColor Cyan
if (Get-Volume -DriveLetter $DriveLetter -ErrorAction SilentlyContinue) {
    Write-Host "    ${DriveLetter}: already exists - skipping" -ForegroundColor Yellow
} else {
    $disk = Get-Disk | Where-Object { $_.PartitionStyle -eq 'RAW' -and $_.Size -gt $MinDiskSize } | Select-Object -First 1
    if (-not $disk) { throw "No RAW disk larger than $($MinDiskSize/1GB) GB found - is the data disk attached?" }
    Write-Host "    Using disk $($disk.Number): $([math]::Round($disk.Size/1GB)) GB"

    #Online + writable
    if ($disk.IsOffline)  { Set-Disk -Number $disk.Number -IsOffline $false }
    if ($disk.IsReadOnly) { Set-Disk -Number $disk.Number -IsReadOnly $false }

    #Initialize (GPT), partition, format
    Write-Host "  Initialize GPT, create partition, format ReFS 64 KB" -ForegroundColor Cyan
    Initialize-Disk -Number $disk.Number -PartitionStyle GPT -PassThru |
        New-Partition -DriveLetter $DriveLetter -UseMaximumSize |
        Format-Volume -FileSystem ReFS -AllocationUnitSize 65536 -NewFileSystemLabel $VolumeLabel -Confirm:$false | Out-Null
}

#Create the lab folders
Write-Host "  Create lab folders" -ForegroundColor Cyan
foreach ($folder in $LabFolders) {
    New-Item -Path $folder -ItemType Directory -Force | Out-Null
    Write-Host "    $folder"
}

if ($DiskOnly) {
    Write-Host "Data disk ready. Download the two images with the Host Console (or run this script without -DiskOnly)." -ForegroundColor Green
    return
}


#========== IMAGE 1: WINDOWS SERVER 2025 EVALUATION VHDX ==========
Write-Host "  Image 1: Windows Server 2025 evaluation VHDX" -ForegroundColor Cyan
if (Test-Path $ServerVhd -PathType Leaf) {
    Write-Host "    Found: $ServerVhd ($([math]::Round((Get-Item $ServerVhd).Length/1GB,1)) GB) - skipping download" -ForegroundColor Yellow
}
elseif ($ServerVhdUrl -match '^https://') {
    Get-LabFile -Url $ServerVhdUrl -Destination $ServerVhd -Name "Windows Server 2025 evaluation VHDX" -MinSizeGB 5
}
else {
    Write-Host "    No download link set in `$ServerVhdUrl - using the browser instead" -ForegroundColor Yellow
    $ServerVhd = Wait-ForBrowserDownload -Page $ServerVhdPage -Pattern "*.vhdx" -Destination $ServerVhd `
        -Name "Windows Server 2025 evaluation VHDX (English, 'VHD download 64-bit edition')" -MinSizeGB 5
}

#Confirm it's a usable virtual disk
#LEARN: Hyper-V isn't installed yet (that's script 02), so we use the built-in Storage
#       cmdlet Mount-DiskImage, which can open VHDX files read-only without Hyper-V.
try {
    $vhdMount = Mount-DiskImage -ImagePath $ServerVhd -Access ReadOnly -NoDriveLetter -PassThru -ErrorAction Stop
    $VhdStyle = ($vhdMount | Get-Disk).PartitionStyle
    Dismount-DiskImage -ImagePath $ServerVhd | Out-Null
    Write-Host "    VHDX opens correctly (partition style: $VhdStyle)" -ForegroundColor Green
}
catch { throw "$ServerVhd is not a valid virtual disk - delete it and run this script again" }


#========== IMAGE 2: AZURE LOCAL ISO ==========
Test-ALFAzureLocalImageRelease $AzureLocalImageRelease
$AzureLocalIso = Resolve-ALFAzureLocalIso $AzureLocalIso $AzureLocalImageRelease
Write-Host "  Image 2: Azure Local ISO (release $AzureLocalImageRelease)" -ForegroundColor Cyan
if (Test-Path $AzureLocalIso -PathType Leaf) {
    Write-Host "    Found: $AzureLocalIso ($([math]::Round((Get-Item $AzureLocalIso).Length/1GB,1)) GB) - skipping download" -ForegroundColor Yellow
}
elseif ($AzureLocalIsoUrl -match '^https://') {
    #Check the link first: an unpublished release ends at a web page instead of the ISO
    $IsoLink = Test-ALFAzureLocalIsoLink $AzureLocalIsoUrl $AzureLocalImageRelease
    if ($IsoLink.State -ne 'Iso') { throw $IsoLink.Message }
    $AzureLocalIso = Join-Path (Split-Path $AzureLocalIso -Parent) $IsoLink.Name
    Write-Host "    $($IsoLink.Message)" -ForegroundColor Cyan
    Write-Host "    Saving as $(Split-Path $AzureLocalIso -Leaf)" -ForegroundColor Cyan
    Get-LabFile -Url $AzureLocalIsoUrl -Destination $AzureLocalIso -Name "Azure Local $AzureLocalImageRelease ISO" -MinSizeGB 3
}
else {
    Write-Host "    In the OS image tracking table, open the download link for release $AzureLocalImageRelease" -ForegroundColor Yellow
    $AzureLocalIso = Wait-ForBrowserDownload -Page $AzureLocalPage -Pattern "*.iso" -Destination $AzureLocalIso `
        -Name "Azure Local ISO" -MinSizeGB 3 -KeepNameLike 'AzureLocal*.iso', "*.LCM.12.$AzureLocalImageRelease.*"
}

#Confirm the ISO opens
#LEARN: Mounting the ISO read-only proves the file isn't corrupt or half-downloaded.
$mount = Mount-DiskImage -ImagePath $AzureLocalIso -PassThru
$IsoLabel = ($mount | Get-Volume).FileSystemLabel
Dismount-DiskImage -ImagePath $AzureLocalIso | Out-Null
Write-Host "    ISO mounts correctly (label: $IsoLabel)" -ForegroundColor Green


#========== VERIFY ==========
Write-Host "  Verify" -ForegroundColor Cyan
Get-Volume -DriveLetter $DriveLetter | Format-Table DriveLetter, FileSystemLabel, FileSystem,
    @{n='SizeGB';e={[math]::Round($_.Size/1GB)}}, @{n='FreeGB';e={[math]::Round($_.SizeRemaining/1GB)}} -AutoSize
Get-ChildItem C:\ISO -File | Format-Table Name, @{n='SizeGB';e={[math]::Round($_.Length/1GB,1)}} -AutoSize

Write-Host "Host prepared. Next: run 02.Host-InstallHyperV.ps1" -ForegroundColor Green
################
