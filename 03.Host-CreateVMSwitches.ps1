##############################################################
# Version: ALF Lab Builder 2.2.16   (should match VERSION.txt - if this file was replaced on its own, check it is from the same release)
# 03.Host-CreateVMSwitches.ps1
# Creates the lab virtual switches on the Hyper-V host
#
#   InternalSwitchNAT - management/compute traffic, internet access through NAT;
#                       the host's adapter on it is in trunk mode, VLANs 0-750 ($NATTrunkVlans below)
#   StorageSwitch     - storage traffic, node-to-node only (no host, no internet)
#   Microsoft NDIS Capture is turned off on both ($NdisCapture below)
#
# RUN ON: the Hyper-V host (Azure VM), elevated PowerShell, after Hyper-V is installed
#
# LEARN: Why NAT and not an External switch?
#   Azure only delivers traffic to the IP/MAC addresses it assigned to the VM's NIC.
#   Nested VMs on an External switch get no DHCP and their traffic is dropped.
#   With NAT, the host acts like a home router: lab VMs use 192.168.44.x and the
#   host translates their traffic to its own Azure address.
#   The lab range must NOT overlap the Azure VNet the host sits on.
##############################################################

#NAT switch (management + compute)
$NATSwitchName = "InternalSwitchNAT"
$GatewayIP     = "{{GatewayIP}}"       #host side of the NAT switch = default gateway for all lab VMs
$PrefixLength  = [int]("{{LabSubnet}}".Split("/")[1])   #taken from the lab subnet
$NATPrefix     = "{{LabSubnet}}"    #lab network - must NOT overlap the Azure VNet
$NATName       = "LabNAT"

#Private switch (storage)
$StorageSwitchName = "StorageSwitch"

#Firewall rule name
$FirewallRuleName = "Allow ICMPv4 from AzLocal lab"

#Microsoft NDIS Capture on both lab switches. Hyper-V turns it on for every new switch; the lab doesn't need it.
#$false = off (default). Set $true and run this script again to capture lab traffic (for example with netsh trace).
$NdisCapture = $false

#VLANs on the host's adapter on the NAT switch (vEthernet (InternalSwitchNAT)): trunk mode, these VLAN IDs allowed,
#untagged traffic treated as the native VLAN
$NATTrunkVlans  = "0-750"
$NATNativeVlan  = 0

####### End of variables ######################


#LEARN: A trunk port carries traffic for many VLANs, each frame tagged with its VLAN ID - like the uplink between two
#       physical switches. Set-VMNetworkAdapterVlan -ManagementOS puts the host's own adapter on the switch in trunk
#       mode: frames tagged with an allowed VLAN ID pass, and untagged frames count as the native VLAN (0 = untagged).
#       Running the script again leaves the setting alone if it is already right.
function Set-ALFHostTrunk([string]$AdapterName, [string]$AllowedVlans, [int]$NativeVlan) {
    $vlan = Get-VMNetworkAdapterVlan -ManagementOS -VMNetworkAdapterName $AdapterName -ErrorAction Stop
    if ("$($vlan.OperationMode)" -eq 'Trunk' -and "$($vlan.AllowedVlanIdListString)" -eq $AllowedVlans -and [int]$vlan.NativeVlanId -eq $NativeVlan) {
        Write-Host "    Already trunk, VLANs $AllowedVlans, native VLAN $NativeVlan - skipping" -ForegroundColor Yellow
        return
    }
    Set-VMNetworkAdapterVlan -ManagementOS -VMNetworkAdapterName $AdapterName -Trunk -AllowedVlanIdList $AllowedVlans -NativeVlanId $NativeVlan -ErrorAction Stop
    Write-Host "    $AdapterName set to trunk, VLANs $AllowedVlans, native VLAN $NativeVlan" -ForegroundColor Cyan
}

#LEARN: NDIS Capture is a monitoring extension: it lets packet-capture tools see traffic crossing the virtual
#       switch, including VM-to-VM traffic that never reaches a physical NIC. It can't change or drop packets.
function Set-ALFSwitchCapture([string]$SwitchName, [bool]$Enabled) {
    $extension = Get-VMSwitchExtension -VMSwitchName $SwitchName -Name 'Microsoft NDIS Capture' -ErrorAction SilentlyContinue
    $state = if ($Enabled) { 'on' } else { 'off' }
    if (-not $extension) { Write-Host "    $SwitchName has no Microsoft NDIS Capture extension - skipping" -ForegroundColor Yellow; return }
    if ([bool]$extension.Enabled -eq $Enabled) { Write-Host "    $SwitchName - already $state" -ForegroundColor Yellow; return }
    if ($Enabled) { Enable-VMSwitchExtension -VMSwitchName $SwitchName -Name 'Microsoft NDIS Capture' -ErrorAction Stop | Out-Null }
    else { Disable-VMSwitchExtension -VMSwitchName $SwitchName -Name 'Microsoft NDIS Capture' -ErrorAction Stop | Out-Null }
    Write-Host "    $SwitchName - turned $state" -ForegroundColor Cyan
}

#Stop if this is the template (values not filled in by the Lab Builder yet)
if ("$GatewayIP$NATPrefix" -match '\{\{') {
    throw "This script still has placeholders ({{...}}). Open the Planning Console (Launch-ALFLabBuilder.cmd), fill in the values, and use 'Roll out scripts'."
}

Write-Host "Creating lab virtual switches" -ForegroundColor Cyan

#Confirm Hyper-V is running
if (-not (Get-Command New-VMSwitch -ErrorAction SilentlyContinue)) {
    throw "Hyper-V PowerShell module not found - run 02.Host-InstallHyperV.ps1 first"
}

#Show the host's Azure IP so you can confirm the lab range doesn't overlap it
Write-Host "  Host's Azure network address (must NOT be in $NATPrefix):" -ForegroundColor Cyan
Get-NetIPAddress -AddressFamily IPv4 | Where-Object PrefixOrigin -eq "Dhcp" |
    ForEach-Object { Write-Host "    $($_.InterfaceAlias): $($_.IPAddress)/$($_.PrefixLength)" }


#========== NAT SWITCH ==========

#Create the internal switch
Write-Host "  Create internal switch $NATSwitchName" -ForegroundColor Cyan
if (Get-VMSwitch -Name $NATSwitchName -ErrorAction SilentlyContinue) {
    Write-Host "    Already exists - skipping" -ForegroundColor Yellow
} else {
    New-VMSwitch -Name $NATSwitchName -SwitchType Internal | Out-Null
}

#Trunk mode on the host's adapter on that switch, so VLAN-tagged lab traffic passes
Write-Host "  Set $NATSwitchName host adapter to trunk mode (VLANs $NATTrunkVlans, native VLAN $NATNativeVlan)" -ForegroundColor Cyan
Set-ALFHostTrunk $NATSwitchName $NATTrunkVlans $NATNativeVlan

#Assign the gateway IP to the host's adapter on that switch
$HostAdapter = "vEthernet ($NATSwitchName)"
Write-Host "  Assign gateway IP $GatewayIP/$PrefixLength to $HostAdapter" -ForegroundColor Cyan
if (Get-NetIPAddress -InterfaceAlias $HostAdapter -IPAddress $GatewayIP -ErrorAction SilentlyContinue) {
    Write-Host "    Already assigned - skipping" -ForegroundColor Yellow
} else {
    New-NetIPAddress -InterfaceAlias $HostAdapter -IPAddress $GatewayIP -PrefixLength $PrefixLength | Out-Null
}

#Create the NAT
Write-Host "  Create NAT $NATName for $NATPrefix" -ForegroundColor Cyan
if (Get-NetNat | Where-Object InternalIPInterfaceAddressPrefix -eq $NATPrefix) {
    Write-Host "    NAT for $NATPrefix already exists - skipping" -ForegroundColor Yellow
} else {
    New-NetNat -Name $NATName -InternalIPInterfaceAddressPrefix $NATPrefix | Out-Null
}

#Allow lab VMs to ping the gateway (needed by the Azure Local infra IP check)
Write-Host "  Create firewall rule: $FirewallRuleName" -ForegroundColor Cyan
if (Get-NetFirewallRule -DisplayName $FirewallRuleName -ErrorAction SilentlyContinue) {
    Write-Host "    Already exists - skipping" -ForegroundColor Yellow
} else {
    New-NetFirewallRule -DisplayName $FirewallRuleName -Direction Inbound `
        -Protocol ICMPv4 -IcmpType 8 -RemoteAddress $NATPrefix -Action Allow -Profile Any | Out-Null
}


#========== STORAGE SWITCH ==========

#Create the private switch
Write-Host "  Create private switch $StorageSwitchName" -ForegroundColor Cyan
if (Get-VMSwitch -Name $StorageSwitchName -ErrorAction SilentlyContinue) {
    Write-Host "    Already exists - skipping" -ForegroundColor Yellow
} else {
    New-VMSwitch -Name $StorageSwitchName -SwitchType Private | Out-Null
}


#========== SWITCH EXTENSIONS ==========
Write-Host "  Microsoft NDIS Capture: $(if ($NdisCapture) { 'on' } else { 'off' }) (set `$NdisCapture at the top of this script)" -ForegroundColor Cyan
foreach ($switchName in $NATSwitchName, $StorageSwitchName) { Set-ALFSwitchCapture $switchName $NdisCapture }


#========== VERIFY ==========
Write-Host "  Verify" -ForegroundColor Cyan
Get-VMSwitch | Format-Table Name, SwitchType -AutoSize
Get-VMNetworkAdapterVlan -ManagementOS -VMNetworkAdapterName $NATSwitchName | Format-Table ParentAdapter, OperationMode, NativeVlanId, AllowedVlanIdListString -AutoSize
Get-NetIPAddress -InterfaceAlias $HostAdapter -AddressFamily IPv4 | Format-Table InterfaceAlias, IPAddress, PrefixLength -AutoSize
Get-NetNat | Format-Table Name, InternalIPInterfaceAddressPrefix -AutoSize

Write-Host "Virtual switches ready. Next: run 04dc.Host-CreateDCVM.ps1" -ForegroundColor Green
################
