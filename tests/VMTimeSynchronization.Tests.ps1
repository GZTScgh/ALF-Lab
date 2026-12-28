# Run in an approved PowerShell session. Hyper-V operations are mocked; no VM is changed.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$script:Calls = [Collections.Generic.List[string]]::new()
function Disable-VMIntegrationService {
    [CmdletBinding()]
    param([string]$VMName, [string]$Name)
    if ($Name -ne 'Time Synchronization') { throw 'Only Time Synchronization may be disabled.' }
    $script:Calls.Add($VMName)
}
$passed = 0
foreach ($entry in @(
    @('04dc.Host-CreateDCVM.ps1', 'VMName', 'ContosoDC1'),
    @('04adm.Host-CreateAdminStationVM.ps1', 'VMName', 'AdminStation'),
    @('10.Host-CreateNodeVMs.ps1', 'NodeName', 'AzL2778Node1'),
    @('10.Host-CreateNodeVMs.ps1', 'NodeName', 'AzL2778Node2'),
    @('05.Host-CopyScriptsToVM.ps1', 'VMName', 'ContosoDC1'),
    @('05.Host-CopyScriptsToVM.ps1', 'VMName', 'AdminStation'),
    @('11.Host-PrepareNodes.ps1', 'NodeName', 'AzL2778Node1'),
    @('11.Host-PrepareNodes.ps1', 'NodeName', 'AzL2778Node2')
)) {
    $tokens = $null; $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root $entry[0]), [ref]$tokens, [ref]$errors)
    if ($errors.Count) { throw "Syntax errors in $($entry[0])" }
    $commands = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Disable-VMIntegrationService' }, $true))
    if (-not $commands.Count) { throw "Missing time synchronization action in $($entry[0])" }
    Set-Variable -Name $entry[1] -Value $entry[2]
    foreach ($command in $commands) {
        $script:Calls.Clear()
        . ([scriptblock]::Create($command.Extent.Text))
        if ($script:Calls.Count -ne 1 -or $script:Calls[0] -ne $entry[2]) { throw "Wrong VM target in $($entry[0])" }
        $passed++
    }
}

#Script 03 turns Microsoft NDIS Capture off on both lab switches unless $NdisCapture is set
$tokens = $null; $errors = $null
$switchAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root '03.Host-CreateVMSwitches.ps1'), [ref]$tokens, [ref]$errors)
$setting = $switchAst.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq '$NdisCapture' } | Select-Object -First 1
$loop = $switchAst.FindAll({ param($n) $n -is [Management.Automation.Language.ForEachStatementAst] -and $n.Body.Extent.Text -match 'Set-ALFSwitchCapture \$switchName \$NdisCapture' }, $true) | Select-Object -First 1
if ($setting.Right.Extent.Text -ne '$false' -or $loop.Condition.Extent.Text -ne '$NATSwitchName, $StorageSwitchName') { throw 'NDIS Capture must default to off on both lab switches.' }
$passed++
. ([scriptblock]::Create($switchAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Set-ALFSwitchCapture' }, $true)[0].Extent.Text))
function Write-Host { param($Object, $ForegroundColor) }
function Get-VMSwitchExtension { param($VMSwitchName, $Name, $ErrorAction) if ($script:Extension) { [pscustomobject]@{ Name = $Name; Enabled = $script:Extension -eq 'on' } } }
function Enable-VMSwitchExtension { param($VMSwitchName, $Name, $ErrorAction) $script:Changes += "enable $VMSwitchName $Name" }
function Disable-VMSwitchExtension { param($VMSwitchName, $Name, $ErrorAction) $script:Changes += "disable $VMSwitchName $Name" }
foreach ($case in @(
    @{ Now = 'on'; Want = $false; Change = 'disable StorageSwitch Microsoft NDIS Capture' },
    @{ Now = 'off'; Want = $false; Change = '' },
    @{ Now = 'off'; Want = $true; Change = 'enable StorageSwitch Microsoft NDIS Capture' },
    @{ Now = 'on'; Want = $true; Change = '' },
    @{ Now = ''; Want = $false; Change = '' }
)) {
    $script:Extension = $case.Now; $script:Changes = @()
    Set-ALFSwitchCapture 'StorageSwitch' $case.Want
    if (($script:Changes -join ';') -ne $case.Change) { throw "NDIS Capture from '$($case.Now)' to $($case.Want): expected '$($case.Change)', got '$($script:Changes -join ';')'." }
    $passed++
}

#Script 03 puts the host's adapter on InternalSwitchNAT in trunk mode, VLANs 0-750, native VLAN 0, and leaves it alone when already set
$trunkVlans = $switchAst.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -in '$NATTrunkVlans', '$NATNativeVlan' } | ForEach-Object { "$($_.Left.Extent.Text)=$($_.Right.Extent.Text)" }
$trunkCallAt = $switchAst.Extent.Text.IndexOf('Set-ALFHostTrunk $NATSwitchName $NATTrunkVlans $NATNativeVlan')
if (($trunkVlans -join ';') -ne '$NATTrunkVlans="0-750";$NATNativeVlan=0' -or $trunkCallAt -lt $switchAst.Extent.Text.IndexOf('New-VMSwitch -Name $NATSwitchName') -or $trunkCallAt -gt $switchAst.Extent.Text.IndexOf('New-NetNat')) { throw 'Script 03 must set the InternalSwitchNAT host adapter to trunk VLANs 0-750, native VLAN 0, right after creating the switch.' }
$passed++
. ([scriptblock]::Create($switchAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Set-ALFHostTrunk' }, $true)[0].Extent.Text))
function Get-VMNetworkAdapterVlan { param([switch]$ManagementOS, $VMNetworkAdapterName, $ErrorAction) $script:Asked = "$ManagementOS|$VMNetworkAdapterName"; $script:Vlan }
function Set-VMNetworkAdapterVlan { param([switch]$ManagementOS, $VMNetworkAdapterName, [switch]$Trunk, $AllowedVlanIdList, $NativeVlanId, $ErrorAction) $script:Changes += "ManagementOS=$ManagementOS $VMNetworkAdapterName Trunk=$Trunk $AllowedVlanIdList native $NativeVlanId" }
foreach ($case in @(
    @{ Now = [pscustomobject]@{ OperationMode = 'Untagged'; AllowedVlanIdListString = ''; NativeVlanId = 0 }; Change = 'ManagementOS=True InternalSwitchNAT Trunk=True 0-750 native 0' },
    @{ Now = [pscustomobject]@{ OperationMode = 'Trunk'; AllowedVlanIdListString = '0-100'; NativeVlanId = 0 }; Change = 'ManagementOS=True InternalSwitchNAT Trunk=True 0-750 native 0' },
    @{ Now = [pscustomobject]@{ OperationMode = 'Trunk'; AllowedVlanIdListString = '0-750'; NativeVlanId = 10 }; Change = 'ManagementOS=True InternalSwitchNAT Trunk=True 0-750 native 0' },
    @{ Now = [pscustomobject]@{ OperationMode = 'Trunk'; AllowedVlanIdListString = '0-750'; NativeVlanId = 0 }; Change = '' }
)) {
    $script:Vlan = $case.Now; $script:Changes = @()
    Set-ALFHostTrunk 'InternalSwitchNAT' '0-750' 0
    if (($script:Changes -join ';') -ne $case.Change -or $script:Asked -ne 'True|InternalSwitchNAT') { throw "Host trunk from $($case.Now.OperationMode) $($case.Now.AllowedVlanIdListString) native $($case.Now.NativeVlanId): expected '$($case.Change)', got '$($script:Changes -join ';')'." }
    $passed++
}
#Script 04adm enlarges the admin station's copied VHDX to $SystemDiskSize (100 GB) and extends C: before the VM starts
$tokens = $null; $errors = $null
$admAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root '04adm.Host-CreateAdminStationVM.ps1'), [ref]$tokens, [ref]$errors)
$sizeSetting = $admAst.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq '$SystemDiskSize' } | Select-Object -First 1
$copyAt = $admAst.Extent.Text.IndexOf('Copy-Item -Path $SourceVhd -Destination $VhdPath')
$expandAt = $admAst.Extent.Text.IndexOf('Expand-ALFSystemDisk $VhdPath $SystemDiskSize')
$newVmAt = $admAst.Extent.Text.IndexOf('New-VM -Name $VMName')
if ($sizeSetting.Right.Extent.Text -ne '100GB' -or -not ($copyAt -gt 0 -and $copyAt -lt $expandAt -and $expandAt -lt $newVmAt)) { throw 'Script 04adm must enlarge the copied VHDX to 100 GB after copying it and before creating the VM.' }
$passed++
& {
    . ([scriptblock]::Create($admAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Expand-ALFSystemDisk' }, $true)[0].Extent.Text))
    function Write-Host { param($Object, $ForegroundColor) $script:Out += "$Object" }
    function Write-Warning { param($Message) $script:Out += "WARNING: $Message" }
    function Get-VHD { param($Path) [pscustomobject]@{ Size = $script:VhdSize } }
    function Resize-VHD { param($Path, $SizeBytes) $script:Steps += "Resize-VHD $SizeBytes"; $script:VhdSize = $SizeBytes }
    function Mount-VHD { param($Path, [switch]$NoDriveLetter, [switch]$Passthru) $script:Steps += "Mount NoDriveLetter=$NoDriveLetter"; [pscustomobject]@{ Number = 7 } }
    function Get-Disk { param([Parameter(ValueFromPipeline)]$InputObject) process { [pscustomobject]@{ Number = 7; IsOffline = $script:Offline } } }
    function Set-Disk { param($Number, $IsOffline) $script:Steps += "Online $Number" }
    function Get-Partition { param($DiskNumber) $script:Parts }
    function Get-PartitionSupportedSize { param($DiskNumber, $PartitionNumber) [pscustomobject]@{ SizeMax = $script:Max } }
    function Resize-Partition { param($DiskNumber, $PartitionNumber, $Size) $script:Steps += "Resize-Partition $DiskNumber/$PartitionNumber $Size" }
    function Dismount-VHD { param($Path) $script:Steps += 'Dismount' }
    $gpt = @([pscustomobject]@{ PartitionNumber = 1; Type = 'System'; Size = 100MB }, [pscustomobject]@{ PartitionNumber = 2; Type = 'Reserved'; Size = 16MB }, [pscustomobject]@{ PartitionNumber = 3; Type = 'Basic'; Size = 59GB })
    $script:VhdSize = 60GB; $script:Offline = $false; $script:Parts = $gpt; $script:Max = 99GB; $script:Steps = @(); $script:Out = @()
    Expand-ALFSystemDisk 'F:\VMs\ADM1\adm1.vhdx' 100GB
    if (($script:Steps -join ';') -ne "Resize-VHD $(100GB);Mount NoDriveLetter=True;Resize-Partition 7/3 $(99GB);Dismount" -or ($script:Out -join '|') -notmatch 'enlarged from 60 GB to 100 GB\|.*C: extended from 59\.0 GB to 99\.0 GB') { throw "A 60 GB copy must be enlarged to 100 GB and C: (the largest data partition) extended, then dismounted: $($script:Steps -join ';')" }
    $script:VhdSize = 127GB; $script:Max = 126GB; $script:Steps = @(); $script:Out = @()
    $script:Parts = @([pscustomobject]@{ PartitionNumber = 1; Type = 'IFS'; Size = 126GB })
    Expand-ALFSystemDisk 'F:\VMs\ADM1\adm1.vhdx' 100GB
    if (($script:Steps -join ';') -ne 'Mount NoDriveLetter=True;Dismount' -or ($script:Out -join '|') -notmatch 'already 127 GB\|.*C: is already 126\.0 GB') { throw 'A disk that is already big enough must not be resized or shrunk.' }
    $script:VhdSize = 60GB; $script:Offline = $true; $script:Steps = @(); $script:Out = @()
    $script:Parts = $gpt + @([pscustomobject]@{ PartitionNumber = 4; Type = 'Recovery'; Size = 700MB }); $script:Max = 59GB
    Expand-ALFSystemDisk 'F:\VMs\ADM1\adm1.vhdx' 100GB
    if (($script:Steps -join ';') -ne "Resize-VHD $(100GB);Mount NoDriveLetter=True;Online 7;Dismount" -or ($script:Out -join '|') -notmatch 'WARNING: C: stays 59\.0 GB: a partition after it blocks the extension') { throw 'A recovery partition after C: must give a warning instead of an error, and an offline disk is brought online first.' }
    $script:Parts = @([pscustomobject]@{ PartitionNumber = 1; Type = 'Recovery'; Size = 1GB }); $script:Steps = @(); $script:Offline = $false
    $failed = $false
    try { Expand-ALFSystemDisk 'F:\VMs\ADM1\adm1.vhdx' 100GB } catch { $failed = $_.Exception.Message -match 'No Windows partition' }
    if (-not $failed -or $script:Steps[-1] -ne 'Dismount') { throw 'Without a Windows partition the script stops, and the disk is still dismounted.' }
}
$passed += 4
Write-Output "PASS: $passed creation/existing-VM action and switch extension checks; no Hyper-V changes."
