##############################################################
# Version: ALF Lab Builder 2.2.15   (should match VERSION.txt - if this file was replaced on its own, check it is from the same release)
# 04adm.Host-CreateAdminStationVM.ps1
# Creates the admin station VM from the Server 2025 evaluation VHDX
#
# RUN ON: the Hyper-V host, elevated PowerShell
# AFTER:  04dc.Host-CreateDCVM.ps1 (uses the same evaluation VHDX)
#
# LEARN: The admin station is a separate management server inside the lab. You sign in to it
#        to run Failover Cluster Manager, Hyper-V Manager, Active Directory and DNS tools
#        against the cluster - the same way you'd manage a real Azure Local cluster from a
#        management server, rather than signing in to the nodes themselves.
#        We COPY the evaluation VHDX so the original in C:\ISO stays clean and can be
#        reused, then enlarge the copy so C: is 100 GB. The disk's partition style decides the VM generation:
#        GPT = Generation 2 (UEFI, Secure Boot), MBR = Generation 1.
##############################################################

$VMName     = "{{AdminStationName}}"   #set in the Lab Builder
$VMRoot     = "F:\VMs"
$SourceVhd  = "C:\ISO\26100.1742.amd64fre.ge_release_svc_refresh.240906-0331_server_serverdatacentereval_en-us.vhdx"
$SwitchName = "InternalSwitchNAT"
. (Join-Path $PSScriptRoot 'ALFGuestSizing.ps1')
$Sizing = Get-ALFPlannedGuestSizing
$Budget = Test-ALFLabSizing $Sizing
Assert-ALFGuestSizingHost $Sizing $Budget
$Memory = [long]$Sizing.AdminMemoryGB * 1GB
$vCPU = [int]$Sizing.AdminVcpus
#C: size of the admin station. The copied evaluation VHDX is smaller, so the copy is enlarged before the VM starts
#(room for the downloads of Admin Console steps 7-9, Windows Admin Center and updates).
$SystemDiskSize = 100GB

####### End of variables ######################


#Enlarges the copied disk to $Size and grows its Windows partition into the new space, before the VM first starts.
#LEARN: Resize-VHD makes the virtual disk bigger, but the partition inside keeps its size until it is extended -
#       like a bigger physical disk with the old partition on it. The copy is mounted on the host without a drive
#       letter, the largest data partition (the Windows one, C: inside the VM) is resized to the most it can take,
#       and the disk is dismounted again. A partition after C: (such as a recovery partition) would block this;
#       the script then says so and the space can be added later in Disk Management.
function Expand-ALFSystemDisk([string]$Path, [int64]$Size) {
    $vhd = Get-VHD -Path $Path
    if ($vhd.Size -lt $Size) {
        Resize-VHD -Path $Path -SizeBytes $Size
        Write-Host ("    Virtual disk enlarged from {0:N0} GB to {1:N0} GB" -f ($vhd.Size / 1GB), ($Size / 1GB))
    }
    else { Write-Host ("    Virtual disk is already {0:N0} GB" -f ($vhd.Size / 1GB)) }
    $disk = Mount-VHD -Path $Path -NoDriveLetter -Passthru | Get-Disk
    try {
        if ($disk.IsOffline) { Set-Disk -Number $disk.Number -IsOffline $false }
        $os = Get-Partition -DiskNumber $disk.Number | Where-Object { "$($_.Type)" -in 'Basic', 'IFS' } | Sort-Object Size -Descending | Select-Object -First 1
        if (-not $os) { throw "No Windows partition found on $Path" }
        $max = (Get-PartitionSupportedSize -DiskNumber $disk.Number -PartitionNumber $os.PartitionNumber).SizeMax
        if ($max -gt $os.Size + 1MB) {
            Resize-Partition -DiskNumber $disk.Number -PartitionNumber $os.PartitionNumber -Size $max
            Write-Host ("    C: extended from {0:N1} GB to {1:N1} GB" -f ($os.Size / 1GB), ($max / 1GB))
        }
        elseif ($os.Size -lt $Size - 2GB) {
            Write-Warning ("C: stays {0:N1} GB: a partition after it blocks the extension. In the VM, open Disk Management and extend C: (or remove the partition that follows it)." -f ($os.Size / 1GB))
        }
        else { Write-Host ("    C: is already {0:N1} GB" -f ($os.Size / 1GB)) }
    }
    finally { Dismount-VHD -Path $Path }
}

#Stop if this is the template (values not filled in by the Lab Builder yet)
if ("$VMName" -match '\{\{') {
    throw "This script still has placeholders ({{...}}). Open the Planning Console (Launch-ALFLabBuilder.cmd), fill in the values, and use 'Roll out scripts'."
}

Write-Host "Creating admin station VM: $VMName" -ForegroundColor Cyan

$VMFolder = Join-Path $VMRoot $VMName
$DiskPath = Join-Path $VMFolder "Virtual Hard Disks"
$VhdPath  = Join-Path $DiskPath "$VMName.vhdx"

#Pre-checks
Write-Host "  Run pre-checks" -ForegroundColor Cyan
if (-not (Test-Path $SourceVhd -PathType Leaf)) { throw "Source VHDX not found: $SourceVhd - run 01.Host-PrepareDataDisk.ps1 to download it" }
if (Get-VM -Name $VMName -ErrorAction SilentlyContinue) { throw "VM '$VMName' already exists" }
if (-not (Get-VMSwitch -Name $SwitchName -ErrorAction SilentlyContinue)) { throw "Switch '$SwitchName' not found - run 03.Host-CreateVMSwitches.ps1" }
if (Test-Path $VhdPath) { throw "Disk already exists: $VhdPath" }

#Detect partition style -> VM generation
Write-Host "  Detect disk partition style" -ForegroundColor Cyan
$style = (Mount-VHD -Path $SourceVhd -ReadOnly -NoDriveLetter -Passthru | Get-Disk).PartitionStyle
Dismount-VHD -Path $SourceVhd
$Gen = if ($style -eq 'GPT') { 2 } else { 1 }
Write-Host "    $style -> Generation $Gen"

#Copy the disk
Write-Host "  Copy evaluation VHDX to $VhdPath" -ForegroundColor Cyan
New-Item -Path $DiskPath -ItemType Directory -Force | Out-Null
Copy-Item -Path $SourceVhd -Destination $VhdPath

#Give the admin station a bigger C: drive
Write-Host "  Enlarge the system disk to $($SystemDiskSize / 1GB) GB" -ForegroundColor Cyan
Expand-ALFSystemDisk $VhdPath $SystemDiskSize

#Create the VM
Write-Host "  Create the VM" -ForegroundColor Cyan
New-VM -Name $VMName -Generation $Gen -MemoryStartupBytes $Memory `
       -VHDPath $VhdPath -Path $VMRoot -SwitchName $SwitchName | Out-Null

#Configure CPU, memory, checkpoints, start/stop behaviour
Write-Host "  Set $vCPU vCPU, static memory, no checkpoints" -ForegroundColor Cyan
Set-VM -Name $VMName -ProcessorCount $vCPU -StaticMemory -CheckpointType Disabled `
       -AutomaticStartAction Start -AutomaticStopAction ShutDown
if ($Gen -eq 2) { Set-VMFirmware -VMName $VMName -EnableSecureBoot On -SecureBootTemplate MicrosoftWindows }

#Let Windows Time use the guest's configured source/domain hierarchy, not the Hyper-V host.
Write-Host "  Disable Hyper-V Time Synchronization" -ForegroundColor Cyan
Disable-VMIntegrationService -VMName $VMName -Name "Time Synchronization" -ErrorAction Stop

#Guest services on - lets us copy scripts into the VM with Copy-VMFile
Write-Host "  Enable Guest Service Interface" -ForegroundColor Cyan
Enable-VMIntegrationService -VMName $VMName -Name "Guest Service Interface"

#Start
Write-Host "  Start the VM" -ForegroundColor Cyan
Start-VM -Name $VMName

Get-VM -Name $VMName | Format-Table Name, State, Generation, ProcessorCount, @{n='MemoryGB';e={$_.MemoryStartup/1GB}} -AutoSize
Write-Host "Admin station VM created." -ForegroundColor Green
Write-Host "Next: vmconnect localhost $VMName  - finish first-boot setup and set the Administrator password" -ForegroundColor Green
Write-Host "Configure it with the ALF Admin Console (or 08adm.Admin-Configure.ps1): the tools step can run now; networking and the domain join need the domain controller ready (scripts 06dc, 07dc and 08dc)." -ForegroundColor Green
################
