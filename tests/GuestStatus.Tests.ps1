# Run normally in an approved PowerShell session. All guest queries are mocked.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'ALFGuestStatus.ps1')
$script:Passed = 0
function Assert($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
    $script:Passed++
}
function Assert-Throws([scriptblock]$Action, [string]$Message) {
    $threw=$false
    try { & $Action } catch { $threw=$true }
    Assert $threw $Message
}
$folder = Join-Path ([IO.Path]::GetTempPath()) ('ALF-GuestStatus-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -Path $folder -ItemType Directory
try {
    $replacements = @{
        '{{LabSubnet}}'='10.44.0.0/24'; '{{DCIP}}'='10.44.0.10'; '{{GatewayIP}}'='10.44.0.1'
        '{{AdminStationName}}'='ContosoADM1'; '{{AdminStationIP}}'='10.44.0.11'; '{{LocalAdminName}}'='NodeAdmin'
        '{{DhcpStart}}'='10.44.0.100'; '{{DhcpEnd}}'='10.44.0.150'
        '{{DomainFqdn}}'='contosolab.local'; '{{DomainNetbios}}'='CONTOSOLAB'
        '{{TenantId}}'='11111111-1111-1111-1111-111111111111'; '{{SubscriptionId}}'='22222222-2222-2222-2222-222222222222'
        '{{ClusterResourceGroup}}'='LabRG'; '{{ArcRegion}}'='southcentralus'; '{{TargetSolutionVersion}}'=''
        '__NODENAME__'='LastMinuteNode3'; '__NODEIP__'='10.44.0.3'
    }
    foreach ($name in '06dc.DC-SetNameAndIP.ps1','07dc.DC-CreateForest.ps1','08dc.DC-PostConfig.ps1','08adm.Admin-Configure.ps1','09dc.DC-PrepareADForAzureLocal.ps1','12.Node-Configure.ps1','14.Node-ArcRegister.ps1') {
        $text = Get-Content -LiteralPath (Join-Path $root $name) -Raw
        foreach ($key in $replacements.Keys) { $text=$text.Replace($key, $replacements[$key]) }
        Set-Content -LiteralPath (Join-Path $folder $name) -Value $text
    }
    $node = Get-ALFGuestScriptConfig $folder '12.Node-Configure.ps1' @('AZLnodename','IPAddress','PrefixLength')
    Assert ($node.AZLnodename -eq 'LastMinuteNode3' -and $node.IPAddress -eq '10.44.0.3' -and $node.PrefixLength -eq 24) 'Detect the delivered node override, not a planning-default name/IP.'
    Assert-Throws { Get-ALFGuestScriptConfig $root '12.Node-Configure.ps1' @('AZLnodename') } 'Unfilled node identity must fail explicitly.'
    Set-Content -LiteralPath (Join-Path $folder 'dynamic.ps1') -Value '$Name = (Get-Date)'
    Assert-Throws { Get-ALFGuestScriptConfig $folder 'dynamic.ps1' @('Name') } 'Never execute expressions when inspecting settings.'
    Set-Content -LiteralPath (Join-Path $folder 'dynamic.ps1') -Value '$Name = "$(Get-Date)"'
    Assert-Throws { Get-ALFGuestScriptConfig $folder 'dynamic.ps1' @('Name') } 'Do not present interpolated expressions as literal registration inputs.'
    $arcPath = Join-Path $folder '14.Node-ArcRegister.ps1'
    $arcSource = Get-Content -LiteralPath $arcPath -Raw
    $values = Get-ALFGuestArcSettingsText $folder
    foreach ($value in $replacements['{{TenantId}}'], $replacements['{{SubscriptionId}}'], 'LabRG', 'southcentralus', $env:COMPUTERNAME) {
        Assert ($values.Contains($value)) 'Show the delivered Azure target and actual machine used by the Arc script.'
    }
    Assert ($values.Contains('(Choose when the script runs)')) 'Blank target solution version describes the existing interactive selection.'
    $osLines = @(Get-ALFGuestCurrentVersionLines ([pscustomobject]@{ Product = 'Azure Stack HCI'; Version = '24H2'; Build = '26100.33822' }))
    Assert ($osLines[0] -ceq 'Current version: Azure Stack HCI 24H2, OS build 26100.33822' -and $osLines[1] -ceq '                 = 12.2611.1004.9/.10 or 12.2610.1004.54/.55/.57/.59') 'A build shared by two releases lists every matching solution version, newest first.'
    Assert ((@(Get-ALFGuestCurrentVersionLines ([pscustomobject]@{ Product = 'Azure Stack HCI'; Version = '24H2'; Build = '26100.33438' }))[1]) -ceq '                 = 12.2609.1003.7') 'A build with one release names it.'
    Assert ((@(Get-ALFGuestCurrentVersionLines ([pscustomobject]@{ Product = 'Azure Stack HCI'; Version = '24H2'; Build = '26100.99999' }))[1]) -match "^ {17}= not in the built-in table .*'Azure Local release information'$") 'An unknown build says so instead of guessing.'
    $tableBuilds = @((Get-ALFOsBuildSolutionVersions).Keys)
    $tableVersions = @((Get-ALFOsBuildSolutionVersions).Values | ForEach-Object { $_ })
    Assert ($tableBuilds.Count -eq @($tableBuilds | Select-Object -Unique).Count -and $tableVersions.Count -eq @($tableVersions | Select-Object -Unique).Count -and @(Get-ALFTargetSolutionVersionChoices | Where-Object { $_ -and $_ -notin $tableVersions }).Count -eq 0) 'Each build and solution version appears once, and every target-list version has its OS build.'
    $os = Get-ALFGuestOsBuild
    Assert ($os.Build -match '^\d+\.\d+$' -and $os.Product) 'The OS product and full build (with update revision) are read from this machine.'
    function Get-ALFGuestOsBuild { [pscustomobject]@{ Product = 'Azure Stack HCI'; Version = '24H2'; Build = '26100.33438' } }
    $valueLines = @((Get-ALFGuestArcSettingsText $folder) -split "`r`n")
    $at = [array]::IndexOf($valueLines, ($valueLines | Where-Object { $_ -like 'Current version:*' } | Select-Object -First 1))
    Assert ($valueLines[$at - 1] -like 'Region:*' -and $valueLines[$at] -ceq 'Current version: Azure Stack HCI 24H2, OS build 26100.33438' -and $valueLines[$at + 1] -ceq '                 = 12.2609.1003.7' -and $valueLines[$at + 2] -like 'Target version:*') 'Current version sits right above Target version in the Arc values.'
    function Get-ALFGuestOsBuild { throw 'registry unavailable' }
    Assert ((Get-ALFGuestArcSettingsText $folder).Contains('Current version: unavailable (registry unavailable)')) 'If the OS cannot be read, the Arc values still show, with the reason.'
    Remove-Item function:Get-ALFGuestOsBuild
    . (Join-Path $root 'ALFGuestStatus.ps1')
    Assert ((Get-ALFGuestArcSettingsText $folder ' 12.2602.1002.11 ').Contains('12.2602.1002.11 (node override)')) 'Show the applied node override as the next Arc target.'
    foreach ($invalid in '12.2602', '12.2602.1002.x', '12.2602.1002.10"; Get-Date') {
        Assert-Throws { ConvertTo-ALFGuestTargetVersion $invalid } 'Reject malformed or executable target text before saving or constructing launch arguments.'
    }
    $choices = @(Get-ALFTargetSolutionVersionChoices)
    $known = @($choices | Select-Object -Skip 1)
    Assert ($choices[0] -eq '' -and $known.Count -ge 1 -and $known[0] -eq '12.2611.1004.13' -and $known -contains '12.2610.1004.59') 'Version list starts with blank (pick on the node) then the newest supported release.'
    foreach ($replaced in '12.2611.1004.12','12.2611.1004.10','12.2611.1004.9','12.2610.1004.57','12.2610.1004.55','12.2610.1004.54','12.2610.1004.50') {
        Assert ($known -notcontains $replaced) "Replaced revision $replaced is not offered - Arc rejects it."
    }
    foreach ($choice in $known) {
        Assert ($choice -match '^[0-9]+(\.[0-9]+){3}$' -and (ConvertTo-ALFGuestTargetVersion $choice) -eq $choice -and [int]$choice.Split('.')[1] -ge 2605) "Listed version $choice is valid and still supported."
        Assert ((Get-ALFTargetSolutionVersionReplacement $choice) -eq '' -and (Get-ALFTargetSolutionVersionWarning $choice) -eq '') "Listed version $choice is the newest revision, not a replaced one."
    }
    Assert (@($choices | Select-Object -Unique).Count -eq $choices.Count) 'Version list has no duplicates.'
    $custom = @(Get-ALFTargetSolutionVersionChoices ' 12.2612.1005.1 ')
    Assert ($custom.Count -eq $choices.Count + 1 -and $custom[-1] -eq '12.2612.1005.1') 'A saved version missing from the list is appended once, trimmed.'
    Assert (@(Get-ALFTargetSolutionVersionChoices '12.2610.1004.59').Count -eq $choices.Count) 'A listed version is not duplicated.'
    $replacedMap = Get-ALFReplacedTargetSolutionVersions
    foreach ($old in $replacedMap.Keys) {
        Assert ($known -contains $replacedMap[$old]) "Replaced version $old points at a version offered in the list."
    }
    Assert ((Get-ALFTargetSolutionVersionReplacement '12.2611.1004.12') -eq '12.2611.1004.13' -and (Get-ALFTargetSolutionVersionReplacement '12.2611.1004.10') -eq '12.2611.1004.13' -and (Get-ALFTargetSolutionVersionReplacement '12.2610.1004.57') -eq '12.2610.1004.59') 'Revisions superseded in December 2026 (.12, .10, .57) map to the newest revision of their release.'
    Assert ((Get-ALFTargetSolutionVersionReplacement ' 12.2610.1004.55 ') -eq '12.2610.1004.59') 'The reported failing version maps to its newest revision (trimmed).'
    $warning = Get-ALFTargetSolutionVersionWarning '12.2610.1004.55'
    Assert ($warning.Contains('12.2610.1004.59') -and $warning.Contains('not valid')) 'The warning names the newer revision and the Arc error it prevents.'
    Assert ((Get-ALFTargetSolutionVersionWarning '') -eq '' -and (Get-ALFTargetSolutionVersionWarning '12.2612.1005.1') -eq '') 'Blank and unknown newer versions are not flagged.'
    $values = Get-ALFGuestArcSettingsText $folder '12.2610.1004.55'
    Assert ($values.Contains('Target version:  12.2610.1004.55 (node override)') -and $values.Contains('WARNING:') -and $values.Contains('12.2610.1004.59')) 'The Arc values panel warns about a replaced override and names the newer revision.'
    Assert (-not (Get-ALFGuestArcSettingsText $folder '12.2610.1004.59').Contains('WARNING')) 'A current revision shows no warning.'
    Assert ((Get-ALFGuestArcTargetWarning $folder '12.2610.1004.55').Contains('12.2610.1004.59') -and (Get-ALFGuestArcTargetWarning $folder '') -eq '') 'The Arc guard checks the override, and a blank delivered default needs no warning.'
    Set-Content -LiteralPath $arcPath -Value ($arcSource.Replace('$TargetSolutionVersion = ""', '$TargetSolutionVersion = "12.2602.1002.10"').Replace('"LabRG"', '"UpdatedRG"'))
    $values = Get-ALFGuestArcSettingsText $folder
    Assert ($values.Contains('12.2602.1002.10') -and $values.Contains('UpdatedRG') -and -not $values.Contains('Resource group:  LabRG')) 'Reread pinned versions and edited delivered inputs instead of caching planning values.'
    Assert ((Get-ALFGuestArcSettingsText $folder '').Contains('Target version:  12.2602.1002.10')) 'Clearing the node override returns to a pinned delivered default, not an unconditional empty version.'
    Assert-Throws { Get-ALFGuestArcSettingsText $root } 'Unfilled registration inputs are reported, not shown as a usable target.'
    Set-Content -LiteralPath $arcPath -Value ($arcSource.Replace('$TargetSolutionVersion = ""', '$TargetSolutionVersion = "12.2610.1004.55"'))
    Assert ((Get-ALFGuestArcTargetWarning $folder '').Contains('12.2610.1004.59') -and (Get-ALFGuestArcSettingsText $folder).Contains('WARNING:')) 'A replaced version pinned by the planning values is flagged when no override is set.'
    Assert ((Get-ALFGuestArcTargetWarning $folder '12.2610.1004.59') -eq '') 'A current override wins over a replaced delivered default.'
    $values = Get-ALFGuestArcSettingsText $folder '' $true
    Assert ($values.Contains('Target version:  (removed on this node - choose when the script runs)') -and -not $values.Contains('WARNING') -and $values.Contains('Resource group:  LabRG')) 'A removed node target replaces a planned (even replaced) version with a pick-from-list note and keeps the other values.'
    Assert ((Get-ALFGuestArcTargetWarning $folder '' $true) -eq '') 'A removed node target needs no replaced-version warning.'
    Set-Content -LiteralPath $arcPath -Value $arcSource
    $script:TimeOutput = @('Leap Indicator: 0(no warning)', 'Stratum: 3', 'Last Successful Sync Time: 11/21/2026 9:00:00 PM', 'Source: DCFixture')
    $script:TimeExit = 0
    function w32tm.exe {
        param($Query, $Status)
        $script:TimeArgs = @($Query, $Status)
        $global:LASTEXITCODE = $script:TimeExit
        return $script:TimeOutput
    }
    try {
        $priorExit = $global:LASTEXITCODE
        $global:LASTEXITCODE = 42
        Assert ((Get-ALFGuestTimeStatus) -ceq ($script:TimeOutput -join "`r`n")) 'Show time source, last synchronization and stratum without rewriting or claiming NTP health.'
        Assert (($script:TimeArgs -join ' ') -eq '/query /status' -and $global:LASTEXITCODE -eq 42) 'Use only a read-only time query and preserve native exit status.'
        $script:TimeExit = 1; $script:TimeOutput = @('The service has not been started.')
        Assert-Throws { Get-ALFGuestTimeStatus } 'A failed or stopped Windows Time query must remain explicit.'
        Assert ($global:LASTEXITCODE -eq 42) 'Restore native exit status after a failed query.'
        $script:TimeExit = 0; $script:TimeOutput = @()
        Assert-Throws { Get-ALFGuestTimeStatus } 'Empty time status cannot look like a successful query.'
    }
    finally {
        $global:LASTEXITCODE = $priorExit
        Microsoft.PowerShell.Management\Remove-Item -LiteralPath 'function:w32tm.exe'
    }
    foreach ($version in '2.0.7','2.0.14','2.0.15','2.0.16','2.0.17','2.0.18','2.0.19','2.0.20','2.0.21','2.0.22','2.0.23','2.1.0','2.1.1','2.1.2','2.1.3','2.1.4','2.1.5','2.1.6','2.1.7','2.1.8','2.1.9','2.2.0','2.1.11','2.1.12','2.1.13','2.2.00','2.2.01','2.2.02','2.2.03','2.2.04','2.2.05','2.2.06','2.2.07','2.2.08','2.2.09','2.2.10','2.2.11','2.2.12','2.2.13','2.2.14','2.2.15') {
        $saved = [pscustomobject]@{
            Role='Node'; Version=$version
            Steps=[pscustomobject]@{
                Ready=[pscustomobject]@{ Confirmed=$true }
                Configure=[pscustomobject]@{ Confirmed=$true; ConfirmedAt='old'; Started='start'; ResultPath='receipt'; ProcessId=42; ProcessStarted='UTC' }
            }
        }
        $records = ConvertTo-ALFGuestRecords $saved 'Node' '2.2.16' @('Configure','Arc')
        Assert ($records.Configure.Started -eq 'start' -and $records.Configure.ProcessId -eq 42 -and $records.Configure.ProcessStarted -eq 'UTC' -and $records.Configure.ResultPath -eq 'receipt') 'Preserve compatible execution/process metadata.'
        Assert (-not $records.ContainsKey('Ready') -and -not $records.Configure.ContainsKey('Confirmed')) 'Discard manual cards and confirmation proof.'
    }
    Assert-Throws { ConvertTo-ALFGuestRecords $saved 'DC' '2.2.16' @('Network') } 'Reject cross-role state.'
    $saved.Version='9.0.0'
    Assert-Throws { ConvertTo-ALFGuestRecords $saved 'Node' '2.2.16' @('Configure') } 'Reject unsupported state releases.'
    Assert ((Resolve-ALFGuestTaskState (New-ALFGuestCheck 'NotDone' 'Missing') @{Confirmed=$true} $false $null '').State -eq 'NotDone') 'Old confirmations never turn a step green.'
    Assert ((Resolve-ALFGuestTaskState (New-ALFGuestCheck 'NotDone' 'Missing') @{} $false @{ExitCode=0} '').State -eq 'Attention') 'Successful exit is not configuration completion.'
    Assert ((Resolve-ALFGuestTaskState (New-ALFGuestCheck 'Done' 'Detected') @{} $true $null '').State -eq 'Running') 'Running process remains visible.'
    Assert ((Resolve-ALFGuestTaskState (New-ALFGuestCheck 'Done' 'Detected') @{} $false @{ExitCode=1} '').Detail -match 'Last run') 'Detected state wins over a prior failure while preserving its warning.'
    Assert ((Resolve-ALFGuestTaskState (New-ALFGuestCheck 'NotDone' 'Missing') @{LaunchError='Launch failed'} $false $null '').State -eq 'Failed') 'Persisted launch failures remain visible.'
    Assert ((Resolve-ALFGuestTaskState (New-ALFGuestCheck 'Attention' 'Restart required' $false $true) @{} $false @{ExitCode=1} '').RestartRequired) 'Restart information is not replaced by an old failure.'

    $script:Computer = [pscustomobject]@{Name='LastMinuteNode3'; DomainRole=3; PartOfDomain=$false; Domain='WORKGROUP'}
    $script:PendingName='LastMinuteNode3'; $script:IP='10.44.0.3'; $script:Alias='1-MGMTCOMP1'
    $script:DNS=@('10.44.0.10'); $script:ClusterPresent=$false; $script:ClusterName='ClusterFixture'
    $script:Raw=$true; $script:UserEnabled=$true; $script:DhcpThrows=$false; $script:ToolsInstalled=$true
    $script:ClusterLookupFails=$false; $script:SecureChannel=$true; $script:ModuleInstalled=$true; $script:HasGateway=$true
    $script:ExistingPool=$false; $script:PoolQueryFails=$false
    $script:Bootstrap='Succeeded'; $script:AgentThrows=$false
    $script:Agent=[pscustomobject]@{status='Connected';resourceName='LastMinuteNode3';tenantId=$replacements['{{TenantId}}'];subscriptionId=$replacements['{{SubscriptionId}}'];resourceGroup='LabRG';location='southcentralus'}
    $ALFExpectedClusterName='ClusterFixture'
    function Get-CimInstance { param($ClassName,$ErrorAction) return $script:Computer }
    function Get-NetAdapter { param([switch]$Physical,$ErrorAction) [pscustomobject]@{Name=$script:Alias;ifIndex=1} }
    function Get-NetIPAddress { param($InterfaceIndex,$IPAddress,$AddressFamily,$ErrorAction) [pscustomobject]@{IPAddress=$script:IP;PrefixLength=24;AddressState='Preferred';InterfaceIndex=1} }
    function Get-NetRoute {
        param($InterfaceIndex,$DestinationPrefix,$AddressFamily,$ErrorAction)
        if ($script:HasGateway) { [pscustomobject]@{InterfaceIndex=1;DestinationPrefix='0.0.0.0/0';NextHop='10.44.0.1'} }
    }
    function Get-NetIPInterface { param($InterfaceIndex,$AddressFamily,$ErrorAction) [pscustomobject]@{Dhcp='Disabled'} }
    function Get-DnsClientServerAddress { param($InterfaceIndex,$AddressFamily,$ErrorAction) [pscustomobject]@{ServerAddresses=$script:DNS} }
    function Get-ItemProperty {
        param($Path,$ErrorAction)
        if ("$Path" -match 'Uninstall') { return $script:CliEntries }
        if ($Path -like '*ComputerName') { return [pscustomobject]@{ComputerName=$script:PendingName} }
        return [pscustomobject]@{fDenyTSConnections=0}
    }
    function Get-LocalUser { param($ErrorAction) [pscustomobject]@{Name='NodeAdmin';Enabled=$script:UserEnabled;SID='S-1-5-21-123-1001'} }
    function Get-LocalGroupMember { param($SID,$ErrorAction) [pscustomobject]@{SID='S-1-5-21-123-1001'} }
    function Get-NetFirewallRule { param($DisplayGroup,$ErrorAction) [pscustomobject]@{Enabled=$true} }
    function Get-Disk {
        param($ErrorAction)
        if ($script:ClusterPresent) { throw 'Cluster-owned physical disks need not appear in Get-Disk.' }
        1..4 | ForEach-Object { [pscustomobject]@{IsBoot=$false;IsSystem=$false;BusType='SCSI';PartitionStyle=$(if($script:Raw){'RAW'}else{'GPT'});IsOffline=$false;IsReadOnly=$false} }
    }
    function Get-StoragePool {
        param($IsPrimordial,$ErrorAction)
        if ($script:PoolQueryFails) { throw 'Storage provider query failed' }
        if ($PSBoundParameters.ContainsKey('IsPrimordial') -and -not $IsPrimordial -and -not $script:ExistingPool) {
            throw "No MSFT_StoragePool objects found with property 'IsPrimordial' equal to 'False'."
        }
        [pscustomobject]@{Name='Primordial';IsPrimordial=$true}
        if ($script:ExistingPool) { [pscustomobject]@{Name='ExistingPool';IsPrimordial=$false} }
    }
    function Test-Path {
        param($Path,$LiteralPath,$PathType,$ErrorAction)
        $actual=if($LiteralPath){$LiteralPath}else{$Path}
        if ($actual -eq 'HKLM:\Cluster') {
            if ($script:ClusterLookupFails) { throw 'Cluster membership could not be read' }
            return $script:ClusterPresent
        }
        if ($actual -like 'HKLM:*') { return $false }
        if ($actual -like '*azcmagent.exe') { return $true }
        return Microsoft.PowerShell.Management\Test-Path -LiteralPath $actual
    }
    function Get-Cluster { param($ErrorAction) [pscustomobject]@{Name=$script:ClusterName} }
    function Get-Service {
        param($ErrorAction)
        'NTDS','DNS','ADWS','Netlogon','DHCPServer' | ForEach-Object { [pscustomobject]@{Name=$_;Status='Running'} }
    }
    function Get-ADDomain { param($Server,$ErrorAction) [pscustomobject]@{DNSRoot='contosolab.local';NetBIOSName='CONTOSOLAB'} }
    function Get-DnsServerForwarder { param($ComputerName,$ErrorAction) [pscustomobject]@{IPAddress=@('8.8.8.8','1.1.1.1')} }
    function Get-DnsServerZone { param($ComputerName,$ErrorAction) [pscustomobject]@{ZoneName='0.44.10.in-addr.arpa';IsReverseLookupZone=$true} }
    function Get-DhcpServerInDC {
        param($ErrorAction)
        if ($script:DhcpThrows) { throw 'DHCP query failed' }
        [pscustomobject]@{IPAddress='10.44.0.10'}
    }
    function Get-DhcpServerv4Scope { param($ComputerName,$ErrorAction) [pscustomobject]@{ScopeId='10.44.0.0';State='Active';StartRange='10.44.0.100';EndRange='10.44.0.150';SubnetMask='255.255.255.0'} }
    function Get-DhcpServerv4OptionValue {
        param($ComputerName,$ScopeId,$ErrorAction)
        @([pscustomobject]@{OptionId=3;Value=@('10.44.0.1')},[pscustomobject]@{OptionId=6;Value=@('10.44.0.10')},[pscustomobject]@{OptionId=15;Value=@('contosolab.local')})
    }
    function Get-WindowsFeature { param($Name,$ErrorAction) $Name | ForEach-Object { [pscustomobject]@{Name=$_;Installed=$script:ToolsInstalled;InstallState='Installed'} } }
    function Test-ComputerSecureChannel { param($ErrorAction) return $script:SecureChannel }
    function Get-Module {
        param([switch]$ListAvailable,$Name,$ErrorAction)
        if ($script:ModuleInstalled) { [pscustomobject]@{Name=$Name} }
    }
    function Get-ArcBootstrapStatus { param($ErrorAction) [pscustomobject]@{Response=[pscustomobject]@{Status=$script:Bootstrap}} }
    function Get-ALFGuestArcAgentInfo {
        param($Path)
        if ($script:AgentThrows) { throw 'Agent output was malformed' }
        return $script:Agent
    }
    $nodeTask=@{Id='Configure';Script='12.Node-Configure.ps1'}
    Assert ((Get-ALFGuestTaskCheck $nodeTask Node $folder).State -eq 'Done') 'Prepared RAW node disks and actual node settings are detected.'
    Assert ((Get-ALFGuestTaskCheck $nodeTask Node $folder).Detail -match 'RAW data disks ready') 'No non-primordial pool is the expected ready-to-pool state.'
    $script:ExistingPool=$true
    Assert ((Get-ALFGuestTaskCheck $nodeTask Node $folder).State -eq 'NotDone') 'An actual non-primordial pool still prevents claiming unpooled RAW readiness.'
    $script:ExistingPool=$false; $script:PoolQueryFails=$true
    $check=Get-ALFGuestTaskCheck $nodeTask Node $folder
    Assert ($check.State -eq 'Attention' -and -not $check.RunAllowed -and $check.Detail -match 'Storage provider query failed') 'Genuine storage lookup failures remain explicit and cannot allow disk cleanup.'
    $script:PoolQueryFails=$false; $script:Raw=$false
    Assert ((Get-ALFGuestTaskCheck $nodeTask Node $folder).State -eq 'NotDone') 'No pool alone is not proof of RAW disk readiness.'
    $script:Raw=$true
    $script:HasGateway=$false
    $check=Get-ALFGuestTaskCheck $nodeTask Node $folder
    Assert ($check.State -eq 'NotDone' -and $check.RunAllowed) 'A missing default route is ordinary incomplete setup, not a blocked status failure.'
    $script:HasGateway=$true
    $script:ClusterLookupFails=$true
    $check=Get-ALFGuestTaskCheck $nodeTask Node $folder
    Assert ($check.State -eq 'Attention' -and -not $check.RunAllowed) 'Unknown cluster membership must not allow destructive setup.'
    $script:ClusterLookupFails=$false
    $script:Computer.Name='OLD'; $script:PendingName='LastMinuteNode3'
    $check=Get-ALFGuestTaskCheck $nodeTask Node $folder
    Assert ($check.RestartRequired -and -not $check.RunAllowed) 'Pending name changes require restart, not a green card or disk-cleanup rerun.'
    $script:Computer.Name='LastMinuteNode3'; $script:UserEnabled=$false
    Assert ((Get-ALFGuestTaskCheck $nodeTask Node $folder).State -eq 'NotDone') 'Disabled local admin prevents completion.'
    $script:UserEnabled=$true; $script:Raw=$false; $script:ClusterPresent=$true
    $check=Get-ALFGuestTaskCheck $nodeTask Node $folder
    Assert ($check.State -eq 'Done' -and -not $check.RunAllowed) 'Deployed lab storage does not regress to NotDone or allow destructive rerun.'
    $script:ClusterName='AnotherCluster'
    $check=Get-ALFGuestTaskCheck $nodeTask Node $folder
    Assert ($check.State -eq 'Attention' -and -not $check.RunAllowed) 'Another cluster is reported explicitly and protected from cleanup.'
    $script:ClusterPresent=$false
    $script:Computer.Name='ContosoDC1'; $script:Computer.DomainRole=5; $script:Computer.PartOfDomain=$true
    $script:IP='10.44.0.10'; $script:Alias='LAN'; $script:DNS=@('10.44.0.10','127.0.0.1')
    Assert ((Get-ALFGuestTaskCheck @{Id='Network';Script='06dc.DC-SetNameAndIP.ps1'} DC $folder).State -eq 'Done') 'DC network stays done after DNS legitimately changes to itself.'
    $dnsTask=@{Id='DNS';Script='08dc.DC-PostConfig.ps1'}
    Assert ((Get-ALFGuestTaskCheck $dnsTask DC $folder).State -eq 'Done') 'Actual DNS and DHCP settings are required for completion.'
    $script:DhcpThrows=$true
    Assert ((Get-ALFGuestTaskCheck $dnsTask DC $folder).State -eq 'Attention') 'DHCP probe errors remain visible.'
    $dnsFile=Join-Path $folder $dnsTask.Script
    Set-Content -LiteralPath $dnsFile -Value ((Get-Content -LiteralPath $dnsFile -Raw).Replace('$InstallDHCP = $true','$InstallDHCP = $false'))
    Assert ((Get-ALFGuestTaskCheck $dnsTask DC $folder).State -eq 'Done') 'Optional DHCP is not probed when disabled.'
    $artifactsTask=@{Id='Artifacts';Script='09dc.DC-PrepareADForAzureLocal.ps1'}
    Assert ((Get-ALFGuestTaskCheck $artifactsTask DC $folder).Detail -match 'OU/account creation remains optional') 'Installed AD module does not claim optional AD objects were created.'
    $script:ModuleInstalled=$false
    Assert ((Get-ALFGuestTaskCheck $artifactsTask DC $folder).State -eq 'NotDone') 'Missing AD preparation module is not done.'
    $script:Computer.Name='ContosoADM1'; $script:Computer.Domain='contosolab.local'; $script:IP='10.44.0.11'; $script:DNS=@('10.44.0.10')
    $toolsTask=@{Id='Tools';Script='08adm.Admin-Configure.ps1'}
    $adminNetTask=@{Id='Network';Script='08adm.Admin-Configure.ps1'}
    $identityTask=@{Id='Identity';Script='08adm.Admin-Configure.ps1'}
    Assert ((Get-ALFGuestTaskCheck $toolsTask Admin $folder).State -eq 'Done' -and (Get-ALFGuestTaskCheck $adminNetTask Admin $folder).State -eq 'Done' -and (Get-ALFGuestTaskCheck $identityTask Admin $folder).State -eq 'Done') 'All three admin steps are detected on a finished admin station.'
    $script:ToolsInstalled=$false
    Assert ((Get-ALFGuestTaskCheck $toolsTask Admin $folder).State -eq 'NotDone' -and (Get-ALFGuestTaskCheck $adminNetTask Admin $folder).State -eq 'Done') 'Missing admin tools only affect the tools step.'
    $script:ToolsInstalled=$true
    $script:Computer.Name='WIN-NEW'; $script:Computer.PartOfDomain=$false; $script:Computer.Domain='WORKGROUP'; $script:PendingName='WIN-NEW'
    $netCheck = Get-ALFGuestTaskCheck $adminNetTask Admin $folder
    Assert ($netCheck.State -eq 'Done' -and $netCheck.Detail -eq '10.44.0.11/24' -and (Get-ALFGuestTaskCheck $identityTask Admin $folder).State -eq 'NotDone') 'Networking is done before the rename and join; identity is not.'
    $script:PendingName='ContosoADM1'
    $idCheck = Get-ALFGuestTaskCheck $identityTask Admin $folder
    Assert ($idCheck.State -eq 'Attention' -and $idCheck.RestartRequired -and -not $idCheck.RunAllowed) 'After the rename and join, identity asks for the restart.'
    $script:Computer.Name='ContosoADM1'; $script:PendingName='ContosoADM1'
    Assert ((Get-ALFGuestTaskCheck $identityTask Admin $folder).State -eq 'NotDone') 'The right name without the domain join is not done.'
    $script:Computer.PartOfDomain=$true; $script:Computer.Domain='contosolab.local'; $script:DNS=@('10.44.0.99')
    Assert ((Get-ALFGuestTaskCheck $adminNetTask Admin $folder).State -eq 'NotDone') 'DNS that does not point to the DC leaves networking not done.'
    $script:DNS=@('10.44.0.10'); $script:SecureChannel=$false
    Assert ((Get-ALFGuestTaskCheck $identityTask Admin $folder).State -eq 'Attention') 'Pending/broken domain connectivity does not falsely complete admin setup.'
    $script:SecureChannel=$true
    #Domain note on the Admin console: a real TCP check, then the domain check with the network mocked
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0); $listener.Start(); $openPort = $listener.LocalEndpoint.Port
    try { Assert (Test-ALFGuestTcpPort '127.0.0.1' $openPort) 'A listening port answers.' } finally { $listener.Stop() }
    Assert (-not (Test-ALFGuestTcpPort '127.0.0.1' $openPort 200)) 'A closed port does not answer.'
    & {
        function Test-ALFGuestTcpPort { param($Address, $Port, $TimeoutMs) $script:Probed += "$Address`:$Port"; $Port -in $script:OpenPorts }
        function Resolve-DnsName {
            param($Name, $Type, $Server, [switch]$TcpOnly, [switch]$DnsOnly, [switch]$QuickTimeout, $ErrorAction)
            $script:DnsAsked = "$Name|$Type|$Server|$TcpOnly|$DnsOnly"
            if (-not $script:HasSrv) { throw 'DNS name does not exist' }
            [pscustomobject]@{ Type = 'SRV'; NameTarget = 'ContosoDC1.contosolab.local' }
        }
        foreach ($case in @(
            @{ Open = @(); Srv = $true; Ready = $false; Detail = 'does not answer on LDAP \(port 389\)' },
            @{ Open = @(389); Srv = $true; Ready = $false; Detail = 'does not answer on DNS \(port 53\)' },
            @{ Open = @(389, 53); Srv = $false; Ready = $false; Detail = 'has no contosolab\.local domain controller record' },
            @{ Open = @(389, 53); Srv = $true; Ready = $true; Detail = '^Detected: contosolab\.local answers on ContosoDC1 \(10\.44\.0\.10\)\.$' }
        )) {
            $script:OpenPorts = $case.Open; $script:HasSrv = $case.Srv; $script:Probed = @(); $script:DnsAsked = ''
            $state = Get-ALFGuestDomainReady 'ContosoDC1' '10.44.0.10' 'contosolab.local'
            Assert ($state.Ready -eq $case.Ready -and $state.Detail -match $case.Detail -and $script:Probed[0] -eq '10.44.0.10:389') "Domain check: $($case.Detail)"
        }
        Assert ($script:DnsAsked -eq '_ldap._tcp.dc._msdcs.contosolab.local|SRV|10.44.0.10|True|True') 'The domain check asks the DC itself for the domain controller locator record over TCP.'
    }
    #Azure CLI: az.cmd in a folder, the version from the installed-programs list (the newest entry if there are several)
    $cliFolder = Join-Path $folder 'CLI2\wbin'
    [void](New-Item -ItemType Directory -Path $cliFolder -Force)
    $script:CliEntries = @([pscustomobject]@{DisplayName='Microsoft Azure CLI (64-bit)';DisplayVersion='2.94.1'}, [pscustomobject]@{DisplayName='Microsoft Azure CLI';DisplayVersion='2.67.0'}, [pscustomobject]@{DisplayName='Other';DisplayVersion='9.9'})
    $cli = Get-ALFAzureCliInstall @('', (Join-Path $folder 'missing'), $cliFolder) @('HKLM:\Uninstall\*')
    Assert (-not $cli.Path -and $cli.Version -eq '2.94.1' -and $cli.Registered) 'Without az.cmd the Azure CLI is listed but not found.'
    [IO.File]::WriteAllText((Join-Path $cliFolder 'az.cmd'), '@echo off')
    $cli = Get-ALFAzureCliInstall @((Join-Path $folder 'missing'), " $cliFolder ") @('HKLM:\Uninstall\*')
    Assert ($cli.Path -eq (Join-Path $cliFolder 'az.cmd') -and $cli.Version -eq '2.94.1') 'az.cmd is found in any listed folder and the newest listed version is reported.'
    $script:CliEntries = @()
    $cli = Get-ALFAzureCliInstall @($cliFolder) @('HKLM:\Uninstall\*')
    Assert ($cli.Path -and -not $cli.Version -and -not $cli.Registered) 'az.cmd without an installed-programs entry has no version.'
    $cliTask = @{Id='AzureCli';Script='08adm.Admin-InstallAzureCli.ps1'}
    #Windows Admin Center installer in Downloads: the newest WindowsAdminCenter*.exe/.msi that is big enough
    $dlFolder = Join-Path $folder 'Downloads'
    [void](New-Item -ItemType Directory -Path $dlFolder -Force)
    Assert ($null -eq (Get-ALFGuestWacInstaller $dlFolder 1KB) -and $null -eq (Get-ALFGuestWacInstaller (Join-Path $folder 'missing') 1KB)) 'No installer in an empty or missing folder.'
    [IO.File]::WriteAllBytes((Join-Path $dlFolder 'WindowsAdminCenter2611.exe.download'), [byte[]]::new(4KB))
    [IO.File]::WriteAllBytes((Join-Path $dlFolder 'WindowsAdminCenter2611.exe'), [byte[]]::new(100))
    [IO.File]::WriteAllBytes((Join-Path $dlFolder 'Other.exe'), [byte[]]::new(4KB))
    Assert ($null -eq (Get-ALFGuestWacInstaller $dlFolder 1KB)) 'A half-finished download, a tiny file and other programs are not the installer.'
    [IO.File]::WriteAllBytes((Join-Path $dlFolder 'WindowsAdminCenter2511.msi'), [byte[]]::new(2KB))
    (Get-Item (Join-Path $dlFolder 'WindowsAdminCenter2511.msi')).LastWriteTime = (Get-Date).AddDays(-30)
    [IO.File]::WriteAllBytes((Join-Path $dlFolder 'WindowsAdminCenter2611.exe'), [byte[]]::new(2KB))
    Assert ((Get-ALFGuestWacInstaller $dlFolder 1KB).Name -eq 'WindowsAdminCenter2611.exe') 'The newest installer is reported.'
    foreach ($case in @(
        @{ Cli = [pscustomobject]@{Path='C:\az.cmd';Version='2.94.1';Registered=$true}; State = 'Done'; Detail = 'Azure CLI 2.94.1 installed.' },
        @{ Cli = [pscustomobject]@{Path='C:\az.cmd';Version='';Registered=$false}; State = 'Done'; Detail = 'Azure CLI (version not listed) installed.' },
        @{ Cli = [pscustomobject]@{Path=$null;Version='2.94.1';Registered=$true}; State = 'Attention'; Detail = 'az.cmd was not found' },
        @{ Cli = [pscustomobject]@{Path=$null;Version='';Registered=$false}; State = 'NotDone'; Detail = 'Not installed (optional).' }
    )) {
        $script:StubCli = $case.Cli
        function Get-ALFAzureCliInstall { return $script:StubCli }
        $check = Get-ALFGuestTaskCheck $cliTask Admin $folder
        Assert ($check.State -eq $case.State -and $check.Detail -match [regex]::Escape($case.Detail) -and $check.RunAllowed) "Azure CLI status: $($case.State) shows '$($case.Detail)'."
    }
    $arcTask=@{Id='Arc';Script='14.Node-ArcRegister.ps1'}
    Assert ((Get-ALFGuestTaskCheck $arcTask Node $folder).State -eq 'Done') 'Arc requires bootstrap success and a matching connected agent.'
    $script:Agent.resourceName='OldNodeName'
    Assert ((Get-ALFGuestTaskCheck $arcTask Node $folder).State -eq 'Attention') 'Arc resource name must honor the delivered node override.'
    $script:Agent.resourceName='LastMinuteNode3'
    $script:Bootstrap='Failed'
    Assert ((Get-ALFGuestTaskCheck $arcTask Node $folder).State -eq 'Failed') 'Connected agent alone does not hide a failed bootstrap.'
    $script:Bootstrap='Succeeded'; $script:Agent.subscriptionId='different'
    Assert ((Get-ALFGuestTaskCheck $arcTask Node $folder).State -eq 'Attention') 'A different Azure target is not done.'
    $script:Agent.subscriptionId=$replacements['{{SubscriptionId}}']; $script:AgentThrows=$true
    Assert ((Get-ALFGuestTaskCheck $arcTask Node $folder).Detail -match 'Status check failed') 'Malformed agent output is explicitly reported.'

    $forestPath = Join-Path $root '07dc.DC-CreateForest.ps1'
    $forestAst = [Management.Automation.Language.Parser]::ParseFile($forestPath, [ref]$null, [ref]$null)
    Assert (@($forestAst.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Read-Host' }, $true)).Count -eq 0) '07dc creates the forest without prompting for a DSRM password.'
    $genFn = $forestAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'New-ALFRandomPassword' }, $true)[0]
    . ([scriptblock]::Create($genFn.Extent.Text))
    $toPlain = { param($s) (New-Object Net.NetworkCredential('', $s)).Password }
    $dsrm = New-ALFRandomPassword
    Assert ($dsrm -is [Security.SecureString] -and $dsrm.Length -eq 32) 'The DSRM password is a 32-character SecureString.'
    Assert ((& $toPlain $dsrm) -cne (& $toPlain (New-ALFRandomPassword))) 'Each DSRM password is random.'
    $complex = $true
    foreach ($i in 1..200) {
        $p = & $toPlain (New-ALFRandomPassword 4)
        if ($p.Length -ne 4 -or $p -cnotmatch '[A-Z]' -or $p -cnotmatch '[a-z]' -or $p -notmatch '[0-9]' -or $p -notmatch '[^A-Za-z0-9]') { $complex = $false }
    }
    Assert $complex 'Even a 4-character password has an upper, lower, digit and symbol, so it meets Windows complexity rules.'
    Write-Output "PASS: $script:Passed detected-status/state cases; no guest settings changed."
}
finally { Microsoft.PowerShell.Management\Remove-Item -LiteralPath $folder -Recurse -Force }
