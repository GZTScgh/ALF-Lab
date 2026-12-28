# Version: ALF Lab Builder 2.2.16
# Read-only guest checks. Configuration scripts are inspected, never executed.

$ALFExpectedClusterName = '{{ClusterName}}'

function New-ALFGuestCheck([string]$State, [string]$Detail, [bool]$RunAllowed = $true, [bool]$RestartRequired = $false) {
    return @{ State=$State; Detail=$Detail; RunAllowed=$RunAllowed; RestartRequired=$RestartRequired }
}

function Get-ALFGuestScriptConfig([string]$Folder, [string]$File, [string[]]$Names) {
    $path = Join-Path $Folder $File
    $tokens = $null; $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
    if ($errors.Count) { throw "Cannot inspect $File; correct its syntax or redeliver it." }
    $config = @{}
    foreach ($name in $Names) {
        $assignment = @($ast.EndBlock.Statements | Where-Object {
            $_ -is [Management.Automation.Language.AssignmentStatementAst] -and
            $_.Left -is [Management.Automation.Language.VariableExpressionAst] -and
            $_.Left.VariablePath.UserPath -eq $name
        }) | Select-Object -First 1
        if (-not $assignment) { throw "Setting '$name' is missing from $File." }
        $text = $assignment.Right.Extent.Text.Trim()
        if ($name -in 'Prefix', 'PrefixLength') {
            $cidr = @($assignment.Right.FindAll({ param($n)
                $n -is [Management.Automation.Language.StringConstantExpressionAst] -and
                $n.Value -match '^\d{1,3}(\.\d{1,3}){3}/\d{1,2}$'
            }, $true))
            if ($cidr.Count -ne 1) { throw "Cannot read the subnet prefix in $File." }
            $config[$name] = [int]$cidr[0].Value.Split('/')[1]
            if ($config[$name] -lt 1 -or $config[$name] -gt 32) { throw "Invalid subnet prefix in $File." }
        }
        elseif ($text -match '^"([^"\r\n]*)"$' -or $text -match "^'([^'\r\n]*)'$") {
            if ($assignment.Right.FindAll({ param($n)
                $n -is [Management.Automation.Language.ExpandableStringExpressionAst] -and $n.NestedExpressions.Count
            }, $true).Count) { throw "Setting '$name' must be literal data in $File." }
            $config[$name] = $Matches[1]
        }
        elseif ($text -in '$true', '$false') { $config[$name] = $text -eq '$true' }
        elseif ($text -match '^\d+$') { $config[$name] = [int]$text }
        elseif ($text.StartsWith('@(')) {
            $dynamic = @($assignment.Right.FindAll({ param($n)
                $n -is [Management.Automation.Language.CommandAst] -or
                $n -is [Management.Automation.Language.VariableExpressionAst] -or
                $n -is [Management.Automation.Language.InvokeMemberExpressionAst]
            }, $true))
            if ($dynamic.Count) { throw "Setting '$name' must be literal data in $File." }
            $config[$name] = @($assignment.Right.FindAll({ param($n)
                $n -is [Management.Automation.Language.StringConstantExpressionAst]
            }, $true) | ForEach-Object Value)
        }
        else { throw "Cannot inspect setting '$name' without executing $File." }
        if (@($config[$name] | Where-Object { "$_" -match '\{\{|__NODENAME__|__NODEIP__' }).Count) {
            throw "$File still has unfilled settings; redeliver its prepared copy."
        }
    }
    return $config
}

function ConvertTo-ALFGuestTargetVersion([string]$Value = '') {
    $version = $Value.Trim()
    if ($version -and $version -notmatch '^[0-9]+(?:\.[0-9]+){3}$') {
        throw 'Enter the full Azure Local version as four numeric parts (Major.YYMM.Build.Revision), for example 12.2610.1004.59, or leave blank to use the delivered script default.'
    }
    return $version
}

#Target solution version drop-downs (Planning Console and Node Console); the boxes stay editable for other versions.
#Supported releases copied from Microsoft Learn "Azure Local release information" - add newer ones at the top.
#Only the newest revision of each release is listed: when Microsoft re-releases a build, Arc registration
#rejects the older revision. Move a replaced revision to Get-ALFReplacedTargetSolutionVersions.
function Get-ALFTargetSolutionVersionChoices([string]$Selected = '') {
    $choices = @('', '12.2611.1004.13', '12.2610.1004.59', '12.2609.1003.7', '12.2608.1003.9', '12.2607.1003.73', '12.2606.1003.205', '12.2605.1003.1003')
    $Selected = $Selected.Trim()
    if ($Selected -and $Selected -notin $choices) { $choices += $Selected }
    return $choices
}

#Revisions Microsoft replaced with a newer one ("Supersedes" on Microsoft Learn "Azure Local release information").
#The Arc bootstrap rejects them: "Given TargetSolutionVersion : <version> is not valid."
#Each one points straight at the newest revision of its release (the version the list offers).
function Get-ALFReplacedTargetSolutionVersions {
    return @{
        '12.2611.1004.12'  = '12.2611.1004.13'
        '12.2611.1004.10'  = '12.2611.1004.13'
        '12.2611.1004.9'   = '12.2611.1004.13'
        '12.2610.1004.57'  = '12.2610.1004.59'
        '12.2610.1004.55'  = '12.2610.1004.59'
        '12.2610.1004.54'  = '12.2610.1004.59'
        '12.2610.1004.50'  = '12.2610.1004.59'
        '12.2610.1004.41'  = '12.2610.1004.59'
        '12.2608.1003.8'   = '12.2608.1003.9'
        '12.2607.1003.71'  = '12.2607.1003.73'
        '12.2607.1003.69'  = '12.2607.1003.73'
        '12.2605.1003.210' = '12.2605.1003.1003'
    }
}

function Get-ALFTargetSolutionVersionReplacement([string]$Version = '') {
    $Version = $Version.Trim()
    $replaced = Get-ALFReplacedTargetSolutionVersions
    if ($Version -and $replaced.ContainsKey($Version)) { return $replaced[$Version] }
    return ''
}

function Get-ALFTargetSolutionVersionWarning([string]$Version = '') {
    $Version = $Version.Trim()
    $newer = Get-ALFTargetSolutionVersionReplacement $Version
    if (-not $newer) { return '' }
    return "$Version was replaced by $newer. Arc registration rejects it with 'Given TargetSolutionVersion : $Version is not valid'. Pick $newer (or no version, to choose from a list when Arc runs)."
}

function Get-ALFGuestArcTargetWarning([string]$Folder, [string]$TargetSolutionVersionOverride = '', [bool]$TargetSolutionVersionRemoved = $false) {
    if ($TargetSolutionVersionRemoved) { return '' }
    $override = ConvertTo-ALFGuestTargetVersion $TargetSolutionVersionOverride
    if ($override) { return Get-ALFTargetSolutionVersionWarning $override }
    $config = Get-ALFGuestScriptConfig $Folder '14.Node-ArcRegister.ps1' @('TargetSolutionVersion')
    return Get-ALFTargetSolutionVersionWarning $config.TargetSolutionVersion
}

#OS build -> Azure Local solution versions that ship it, copied from Microsoft Learn "Azure Local release
#information" (Solution version / OS build columns, 12.x only) - add each new release at the top.
#LEARN: Before deployment a node does not store its solution version (Microsoft reads it from the ISO name).
#       The OS build it reports is the reliable value, and one build can belong to several solution versions.
function Get-ALFOsBuildSolutionVersions {
    return [ordered]@{
        '26100.34034' = @('12.2611.1004.13')
        '26100.34029' = @('12.2611.1004.12')
        '26100.33822' = @('12.2611.1004.9', '12.2611.1004.10', '12.2610.1004.54', '12.2610.1004.55', '12.2610.1004.57', '12.2610.1004.59')
        '26100.33650' = @('12.2610.1004.41', '12.2610.1004.50')
        '26100.33438' = @('12.2609.1003.7')
        '26100.33296' = @('12.2608.1003.8', '12.2608.1003.9')
        '26100.33158' = @('12.2607.1003.69', '12.2607.1003.71', '12.2607.1003.73')
        '26100.32995' = @('12.2606.1003.205')
        '26100.32860' = @('12.2605.1003.210', '12.2605.1003.1003')
        '26100.32690' = @('12.2604.1003.209', '12.2604.1003.1002', '12.2604.1003.1005', '12.2604.1003.1006')
        '26100.32522' = @('12.2603.1002.15', '12.2603.1002.500', '12.2603.1002.502')
        '26100.32370' = @('12.2602.1002.7', '12.2602.1002.501')
        '26100.32230' = @('12.2601.1002.38', '12.2601.1002.503')
        '26100.7462'  = @('12.2512.1002.16')
        '26100.7171'  = @('12.2511.1002.5', '12.2511.1002.502')
        '26100.6899'  = @('12.2510.1002.94', '12.2510.1002.529', '12.2510.1002.531')
        '26100.6584'  = @('12.2509.1001.22')
        '26100.4946'  = @('12.2508.1001.52')
        '26100.4652'  = @('12.2507.1001.10')
        '26100.4349'  = @('12.2506.1001.29')
        '26100.4061'  = @('12.2505.1001.23')
        '26100.3775'  = @('12.2504.1001.20')
    }
}

#What the installed OS reports (product, version and full build with the update revision)
function Get-ALFGuestOsBuild {
    $os = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
    return [pscustomobject]@{ Product = "$($os.ProductName)"; Version = "$($os.DisplayVersion)"; Build = "$($os.CurrentBuild).$($os.UBR)" }
}

#"Current version" lines for the Arc values panel: the OS as reported, then the matching solution versions
#(grouped by build family, newest first, e.g. 12.2611.1004.9/.10 or 12.2610.1004.54/.55/.57/.59)
function Get-ALFGuestCurrentVersionLines($Os) {
    $label = 'Current version: '
    $pad = ' ' * $label.Length
    $lines = @("$label$(("$($Os.Product) $($Os.Version)").Trim()), OS build $($Os.Build)")
    $versions = (Get-ALFOsBuildSolutionVersions)[$Os.Build]
    if (-not $versions) {
        $lines += "$pad= not in the built-in table (newer release or extra updates) - check 'Azure Local release information'"
        return $lines
    }
    $families = [ordered]@{}
    foreach ($version in @($versions | Sort-Object { [version]$_ } -Descending)) {
        $family = $version.Substring(0, $version.LastIndexOf('.'))
        if (-not $families.Contains($family)) { $families[$family] = @() }
        $families[$family] += $version.Substring($version.LastIndexOf('.') + 1)
    }
    $groups = @(foreach ($family in $families.Keys) { "$family." + (@($families[$family] | Sort-Object { [int]$_ }) -join '/.') })
    $lines += "$pad= $($groups -join ' or ')"
    return $lines
}

function Get-ALFGuestArcSettingsText([string]$Folder, [string]$TargetSolutionVersionOverride = '', [bool]$TargetSolutionVersionRemoved = $false) {
    $config = Get-ALFGuestScriptConfig $Folder '14.Node-ArcRegister.ps1' @('Tenant', 'Subscription', 'RG', 'Region', 'TargetSolutionVersion')
    $override = ConvertTo-ALFGuestTargetVersion $TargetSolutionVersionOverride
    $version = if ($TargetSolutionVersionRemoved) { '(removed on this node - choose when the script runs)' } elseif ($override) { "$override (node override)" } elseif ($config.TargetSolutionVersion) { $config.TargetSolutionVersion } else { '(Choose when the script runs)' }
    $current = try { Get-ALFGuestCurrentVersionLines (Get-ALFGuestOsBuild) } catch { @("Current version: unavailable ($($_.Exception.Message))") }
    $lines = @(
        "Machine:         $env:COMPUTERNAME"
        "Tenant ID:       $($config.Tenant)"
        "Subscription ID: $($config.Subscription)"
        "Resource group:  $($config.RG)"
        "Region:          $($config.Region)"
    ) + $current + @(
        "Target version:  $version"
    )
    $warning = if ($TargetSolutionVersionRemoved) { '' } else { Get-ALFTargetSolutionVersionWarning $(if ($override) { $override } else { $config.TargetSolutionVersion }) }
    if ($warning) { $lines += "WARNING: $warning" }
    return $lines -join "`r`n"
}

function Get-ALFGuestTimeStatus {
    $previousExit = $global:LASTEXITCODE
    try {
        $output = @(& w32tm.exe /query /status 2>&1)
        if ($LASTEXITCODE -ne 0) { throw "w32tm /query /status failed (exit $LASTEXITCODE): $($output -join ' ')" }
        $text = ($output -join "`r`n").Trim()
        if ([string]::IsNullOrWhiteSpace($text)) { throw 'w32tm /query /status returned no time status.' }
        return $text
    }
    finally { $global:LASTEXITCODE = $previousExit }
}

#The signed-in user's Downloads folder (it can be moved, so read it from the user's shell folders first).
function Get-ALFDownloadsFolder {
    try {
        $path = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction Stop).'{374DE290-123F-4565-9164-39C4925E467B}'
        if ($path) { return [Environment]::ExpandEnvironmentVariables("$path") }
    }
    catch { }
    return Join-Path $env:USERPROFILE 'Downloads'
}

#The newest Windows Admin Center installer in a folder (Admin console step 4). Anything smaller than MinBytes
#is a web page saved by mistake, not the installer.
function Get-ALFGuestWacInstaller([string]$Folder, [int64]$MinBytes = 50MB) {
    if (-not $Folder -or -not (Test-Path -LiteralPath $Folder -PathType Container)) { return $null }
    return Get-ChildItem -LiteralPath $Folder -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like 'WindowsAdminCenter*' -and $_.Extension -in '.exe', '.msi' -and $_.Length -ge $MinBytes } |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
}

#The newest Windows Server evaluation image with this extension in a folder (Admin console steps 7-9: .iso in
#C:\ISOimages; .vhdx and .vhd in C:\VHDimages). Patterns pick one version's file by name (for example 26100* for
#2025), because several versions share a folder. A half-finished download (.download) or a file smaller than
#MinBytes is not the image.
function Get-ALFGuestImageFile([string]$Folder, [string]$Extension, [int64]$MinBytes = 5GB, [string[]]$Patterns = @('*')) {
    if (-not $Folder -or -not (Test-Path -LiteralPath $Folder -PathType Container)) { return $null }
    return Get-ChildItem -LiteralPath $Folder -File -ErrorAction SilentlyContinue |
        Where-Object { $name = $_.Name; $_.Extension -eq ".$Extension" -and $_.Length -ge $MinBytes -and @($Patterns | Where-Object { $name -like $_ }).Count } |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
}

#True if a TCP port answers within the timeout. Used for quick reachability checks that must not hold up the console.
function Test-ALFGuestTcpPort([string]$Address, [int]$Port, [int]$TimeoutMs = 300) {
    $client = [Net.Sockets.TcpClient]::new()
    try {
        $connect = $client.ConnectAsync($Address, $Port)
        return [bool]($connect.Wait($TimeoutMs) -and $client.Connected)
    }
    catch { return $false }
    finally { $client.Dispose() }
}

#Is the lab domain ready on the domain controller? Asks the DC directly (its planned IP), so it works before this
#guest's DNS points to it: LDAP (389) and DNS (53) answer, and the DC's DNS returns the domain's DC locator record.
function Get-ALFGuestDomainReady([string]$DCName, [string]$DCIP, [string]$Domain, [int]$TimeoutMs = 300) {
    if (-not (Test-ALFGuestTcpPort $DCIP 389 $TimeoutMs)) { return [pscustomobject]@{ Ready = $false; Detail = "Not detected yet: $DCName ($DCIP) does not answer on LDAP (port 389)." } }
    if (-not (Test-ALFGuestTcpPort $DCIP 53 $TimeoutMs)) { return [pscustomobject]@{ Ready = $false; Detail = "Not detected yet: $DCName ($DCIP) does not answer on DNS (port 53)." } }
    try {
        $records = @(Resolve-DnsName -Name "_ldap._tcp.dc._msdcs.$Domain" -Type SRV -Server $DCIP -TcpOnly -DnsOnly -QuickTimeout -ErrorAction Stop)
        if (-not @($records | Where-Object { "$($_.Type)" -eq 'SRV' }).Count) { throw 'no domain controller record' }
    }
    catch { return [pscustomobject]@{ Ready = $false; Detail = "Not detected yet: DNS on $DCName ($DCIP) has no $Domain domain controller record." } }
    return [pscustomobject]@{ Ready = $true; Detail = "Detected: $Domain answers on $DCName ($DCIP)." }
}

#Azure CLI on the admin station, read without starting az (that takes several seconds, and the console checks every 10).
#az.cmd: the 64-bit MSI folder (winget installs the 64-bit MSI), the older 32-bit folder or the machine PATH.
#Version: the Windows installed-programs entry whose name starts with "Microsoft Azure CLI".
function Get-ALFAzureCliInstall([string[]]$Folders = $null, [string[]]$UninstallKeys = $null) {
    if ($null -eq $Folders) {
        $Folders = @(
            @($env:ProgramFiles, ${env:ProgramFiles(x86)} | Where-Object { $_ } | ForEach-Object { Join-Path $_ 'Microsoft SDKs\Azure\CLI2\wbin' }) +
            @("$([Environment]::GetEnvironmentVariable('Path', 'Machine'))" -split ';')
        )
    }
    if ($null -eq $UninstallKeys) {
        $UninstallKeys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    }
    $azPath = $null
    foreach ($folder in @($Folders | ForEach-Object { "$_".Trim() } | Where-Object { $_ })) {
        $candidate = Join-Path $folder 'az.cmd'
        if (Test-Path -LiteralPath $candidate -PathType Leaf -ErrorAction SilentlyContinue) { $azPath = $candidate; break }
    }
    $entries = @(Get-ItemProperty -Path $UninstallKeys -ErrorAction SilentlyContinue | Where-Object { "$($_.DisplayName)" -like 'Microsoft Azure CLI*' })
    $latest = $entries | Sort-Object { $v = $null; if ([version]::TryParse("$($_.DisplayVersion)", [ref]$v)) { $v } else { [version]'0.0' } } -Descending | Select-Object -First 1
    return [pscustomobject]@{ Path = $azPath; Version = $(if ($latest) { "$($latest.DisplayVersion)" } else { '' }); Registered = $entries.Count -gt 0 }
}

function Test-ALFGuestSameSet($Actual, $Expected) {
    $a = @($Actual | ForEach-Object { "$_" } | Sort-Object -Unique)
    $b = @($Expected | ForEach-Object { "$_" } | Sort-Object -Unique)
    return ($a -join '|') -ieq ($b -join '|')
}

function Get-ALFGuestNetworkCheck($Config) {
    #No Name: check the network only (the admin station sets its name in a later step)
    if ($Config.Name) {
        $computer = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
        if ($computer.Name -ine $Config.Name) {
            $pending = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName' -ErrorAction Stop
            if ($pending.ComputerName -ieq $Config.Name) {
                return New-ALFGuestCheck 'Attention' 'Restart required to finish the computer name change.' $false $true
            }
            return New-ALFGuestCheck 'NotDone' 'Computer name is not configured yet.'
        }
    }
    $adapter = @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object Name -eq $Config.Alias)
    if ($adapter.Count -ne 1) { return New-ALFGuestCheck 'NotDone' "Adapter $($Config.Alias) is not configured." }
    $index = $adapter[0].ifIndex
    $addresses = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop | Where-Object InterfaceIndex -eq $index)
    $address = @($addresses | Where-Object {
        $_.IPAddress -eq $Config.IP -and $_.PrefixLength -eq $Config.Prefix -and "$($_.AddressState)" -eq 'Preferred'
    })
    $routes = @(Get-NetRoute -AddressFamily IPv4 -ErrorAction Stop | Where-Object {
        $_.InterfaceIndex -eq $index -and $_.DestinationPrefix -eq '0.0.0.0/0'
    })
    $ipInterface = Get-NetIPInterface -InterfaceIndex $index -AddressFamily IPv4 -ErrorAction Stop
    if ($address.Count -ne 1 -or $addresses.Count -ne 1 -or
        -not ($routes | Where-Object NextHop -eq $Config.Gateway) -or "$($ipInterface.Dhcp)" -ne 'Disabled') {
        return New-ALFGuestCheck 'NotDone' 'Static IP, prefix or gateway does not match the plan.'
    }
    if ($Config.DNS) {
        $dns = Get-DnsClientServerAddress -InterfaceIndex $index -AddressFamily IPv4 -ErrorAction Stop
        if (-not (Test-ALFGuestSameSet $dns.ServerAddresses @($Config.DNS))) {
            return New-ALFGuestCheck 'NotDone' 'DNS client does not point to the lab DC.'
        }
    }
    return New-ALFGuestCheck 'Done' "$(if ($Config.Name) { "$($Config.Name) | " })$($Config.IP)/$($Config.Prefix)"
}

function Get-ALFGuestForestCheck([string]$Folder) {
    $config = Get-ALFGuestScriptConfig $Folder '07dc.DC-CreateForest.ps1' @('DomainName', 'NetBIOS', 'ExpectedPC')
    $computer = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
    if ($computer.Name -ine $config.ExpectedPC -or $computer.DomainRole -notin 4, 5) {
        $restart = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
            (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
        if ($restart) { return New-ALFGuestCheck 'Attention' 'Restart required; domain promotion is not active yet.' $false $true }
        return New-ALFGuestCheck 'NotDone' 'Domain controller promotion is not active.'
    }
    $services = @(Get-Service -ErrorAction Stop | Where-Object Name -in @('NTDS', 'DNS', 'ADWS', 'Netlogon'))
    if ($services.Count -ne 4 -or @($services | Where-Object Status -ne 'Running').Count) {
        return New-ALFGuestCheck 'Attention' 'AD/DNS services are not all running.'
    }
    $domain = Get-ADDomain -Server localhost -ErrorAction Stop
    if ($domain.DNSRoot -ine $config.DomainName -or $domain.NetBIOSName -ine $config.NetBIOS) {
        return New-ALFGuestCheck 'Attention' 'The active domain does not match this lab.' $false
    }
    return New-ALFGuestCheck 'Done' $domain.DNSRoot
}

function Get-ALFGuestDnsCheck([string]$Folder) {
    $forest = Get-ALFGuestForestCheck $Folder
    if ($forest.State -ne 'Done') { return $forest }
    $config = Get-ALFGuestScriptConfig $Folder '08dc.DC-PostConfig.ps1' @(
        'DCIP', 'Forwarders', 'ReverseNet', 'InstallDHCP', 'DhcpStart', 'DhcpEnd', 'DhcpMask', 'Gateway', 'DnsDomain'
    )
    $octets = $config.ReverseNet.Split('/')[0].Split('.')
    $reverseZone = "$($octets[2]).$($octets[1]).$($octets[0]).in-addr.arpa"
    $forwarders = Get-DnsServerForwarder -ComputerName localhost -ErrorAction Stop
    $zones = @(Get-DnsServerZone -ComputerName localhost -ErrorAction Stop)
    $ip = @(Get-NetIPAddress -IPAddress $config.DCIP -AddressFamily IPv4 -ErrorAction Stop)
    if ($ip.Count -ne 1) { return New-ALFGuestCheck 'NotDone' 'The planned DC address is missing.' }
    $dns = Get-DnsClientServerAddress -InterfaceIndex $ip[0].InterfaceIndex -AddressFamily IPv4 -ErrorAction Stop
    if (-not (Test-ALFGuestSameSet $forwarders.IPAddress $config.Forwarders) -or
        -not ($zones | Where-Object { $_.ZoneName -eq $reverseZone -and $_.IsReverseLookupZone }) -or
        -not (Test-ALFGuestSameSet $dns.ServerAddresses @($config.DCIP, '127.0.0.1'))) {
        return New-ALFGuestCheck 'NotDone' 'DNS forwarders, reverse zone or DNS client settings are incomplete.'
    }
    if ($config.InstallDHCP) {
        $authorized = @(Get-DhcpServerInDC -ErrorAction Stop)
        $scopes = @(Get-DhcpServerv4Scope -ComputerName localhost -ErrorAction Stop)
        $scopeId = $config.ReverseNet.Split('/')[0]
        $scope = @($scopes | Where-Object { "$($_.ScopeId)" -eq $scopeId })
        $service = @(Get-Service -ErrorAction Stop | Where-Object Name -eq 'DHCPServer')
        if ($scope.Count -ne 1 -or "$($scope[0].State)" -ne 'Active' -or
            "$($scope[0].StartRange)" -ne $config.DhcpStart -or "$($scope[0].EndRange)" -ne $config.DhcpEnd -or
            "$($scope[0].SubnetMask)" -ne $config.DhcpMask -or
            -not ($authorized | Where-Object { "$($_.IPAddress)" -eq $config.DCIP }) -or
            $service.Count -ne 1 -or $service[0].Status -ne 'Running') {
            return New-ALFGuestCheck 'NotDone' 'DHCP authorization, service or scope is incomplete.'
        }
        $options = @(Get-DhcpServerv4OptionValue -ComputerName localhost -ScopeId $scopeId -ErrorAction Stop)
        if (-not (Test-ALFGuestSameSet ($options | Where-Object OptionId -eq 3).Value @($config.Gateway)) -or
            -not (Test-ALFGuestSameSet ($options | Where-Object OptionId -eq 6).Value @($config.DCIP)) -or
            -not (Test-ALFGuestSameSet ($options | Where-Object OptionId -eq 15).Value @($config.DnsDomain))) {
            return New-ALFGuestCheck 'NotDone' 'DHCP router, DNS or domain options do not match the plan.'
        }
    }
    return New-ALFGuestCheck 'Done' $(if ($config.InstallDHCP) { 'DNS and DHCP configured.' } else { 'DNS configured; DHCP is optional.' })
}

function Get-ALFGuestArcAgentInfo([string]$Path) {
    $previousExit = $global:LASTEXITCODE
    try {
        $text = & $Path show --json
        if ($LASTEXITCODE -ne 0) { throw "Arc agent status query failed (exit $LASTEXITCODE)." }
        return ($text -join "`n") | ConvertFrom-Json -ErrorAction Stop
    }
    finally { $global:LASTEXITCODE = $previousExit }
}

function Get-ALFGuestTaskCheck($Task, [string]$Role, [string]$Folder) {
    $clusterPresent = $false
    try {
        switch ("$Role/$($Task.Id)") {
            'DC/Network' {
                $c = Get-ALFGuestScriptConfig $Folder $Task.Script @('NewName', 'IPAddress', 'Prefix', 'Gateway', 'NicName')
                return Get-ALFGuestNetworkCheck @{ Name=$c.NewName; IP=$c.IPAddress; Prefix=$c.Prefix; Gateway=$c.Gateway; Alias=$c.NicName }
            }
            'DC/Forest' { return Get-ALFGuestForestCheck $Folder }
            'DC/DNS' { return Get-ALFGuestDnsCheck $Folder }
            'DC/Artifacts' {
                $c = Get-ALFGuestScriptConfig $Folder $Task.Script @('ModuleName')
                $modules = @(Get-Module -ListAvailable -Name $c.ModuleName -ErrorAction Stop)
                if (-not $modules) { return New-ALFGuestCheck 'NotDone' 'AD preparation module is not installed.' }
                return New-ALFGuestCheck 'Done' 'AD preparation module installed. OU/account creation remains optional.'
            }
            'Admin/Tools' {
                $c = Get-ALFGuestScriptConfig $Folder $Task.Script @('Tools')
                $features = @(Get-WindowsFeature -Name $c.Tools -ErrorAction Stop)
                if (@($features | Where-Object { "$($_.InstallState)" -eq 'InstallPending' }).Count) {
                    return New-ALFGuestCheck 'Attention' 'Restart required to finish management tools.' $false $true
                }
                if ($features.Count -ne $c.Tools.Count -or @($features | Where-Object { -not $_.Installed }).Count) {
                    return New-ALFGuestCheck 'NotDone' 'Management tools are not all installed.'
                }
                return New-ALFGuestCheck 'Done' 'Management tools installed.'
            }
            'Admin/Network' {
                $c = Get-ALFGuestScriptConfig $Folder $Task.Script @('IPAddress', 'Prefix', 'Gateway', 'DNSServer', 'NicName')
                return Get-ALFGuestNetworkCheck @{ IP=$c.IPAddress; Prefix=$c.Prefix; Gateway=$c.Gateway; Alias=$c.NicName; DNS=$c.DNSServer }
            }
            'Admin/Identity' {
                $c = Get-ALFGuestScriptConfig $Folder $Task.Script @('NewName', 'DomainName')
                $computer = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
                $pending = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName' -ErrorAction Stop
                $joined = $computer.PartOfDomain -and $computer.Domain -ieq $c.DomainName
                if ($computer.Name -ine $c.NewName) {
                    if ($pending.ComputerName -ieq $c.NewName) {
                        return New-ALFGuestCheck 'Attention' 'Restart required to finish the computer name change and domain join.' $false $true
                    }
                    return New-ALFGuestCheck 'NotDone' 'Computer name is not configured yet.'
                }
                if (-not $joined) { return New-ALFGuestCheck 'NotDone' "Not joined to $($c.DomainName) yet." }
                if (-not (Test-ComputerSecureChannel -ErrorAction Stop)) {
                    return New-ALFGuestCheck 'Attention' 'Domain connection is not ready; restart or check DC connectivity.'
                }
                return New-ALFGuestCheck 'Done' "$($c.NewName) joined to $($c.DomainName)."
            }
            'Admin/AzureCli' {
                $cli = Get-ALFAzureCliInstall
                if ($cli.Path) {
                    $name = if ($cli.Version) { "Azure CLI $($cli.Version)" } else { 'Azure CLI (version not listed)' }
                    return New-ALFGuestCheck 'Done' "$name installed."
                }
                if ($cli.Registered) { return New-ALFGuestCheck 'Attention' "Azure CLI $($cli.Version) is listed as installed, but az.cmd was not found. Run installs it again." }
                return New-ALFGuestCheck 'NotDone' 'Not installed (optional).'
            }
            'Node/Configure' {
                $clusterPresent = Test-Path 'HKLM:\Cluster' -ErrorAction Stop
                $c = Get-ALFGuestScriptConfig $Folder $Task.Script @('AZLnodename', 'IPAddress', 'PrefixLength', 'Gateway', 'DNSServer1', 'InterfaceAlias', 'LocalAdminName', 'ExpectedDataDisks')
                $network = Get-ALFGuestNetworkCheck @{ Name=$c.AZLnodename; IP=$c.IPAddress; Prefix=$c.PrefixLength; Gateway=$c.Gateway; Alias=$c.InterfaceAlias; DNS=$c.DNSServer1 }
                if ($network.State -ne 'Done') { if ($clusterPresent) { $network.RunAllowed=$false }; return $network }
                $user = @(Get-LocalUser -ErrorAction Stop | Where-Object Name -eq $c.LocalAdminName)
                $admins = @(Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction Stop)
                $rdp = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -ErrorAction Stop
                $rules = @(Get-NetFirewallRule -DisplayGroup 'Remote Desktop' -ErrorAction Stop)
                if ($user.Count -ne 1 -or -not $user[0].Enabled -or
                    -not ($admins | Where-Object { "$($_.SID)" -eq "$($user[0].SID)" }) -or
                    $rdp.fDenyTSConnections -ne 0 -or -not $rules.Count -or
                    @($rules | Where-Object { "$($_.Enabled)" -ne 'True' }).Count) {
                    return New-ALFGuestCheck 'NotDone' 'Local admin or remote access settings are incomplete.' (-not $clusterPresent)
                }
                if ($clusterPresent) {
                    $cluster = Get-Cluster -ErrorAction Stop
                    if ($ALFExpectedClusterName -match '\{\{' -or $cluster.Name -ine $ALFExpectedClusterName) {
                        return New-ALFGuestCheck 'Attention' 'This node already belongs to another cluster; do not rerun setup.' $false
                    }
                    return New-ALFGuestCheck 'Done' 'Node configured; storage is managed by the lab cluster.' $false
                }
                $disks = @(Get-Disk -ErrorAction Stop | Where-Object { -not $_.IsBoot -and -not $_.IsSystem -and "$($_.BusType)" -ne 'USB' })
                $pools = @(Get-StoragePool -ErrorAction Stop | Where-Object { -not $_.IsPrimordial })
                if ($disks.Count -ne $c.ExpectedDataDisks -or $pools.Count -or
                    @($disks | Where-Object { "$($_.PartitionStyle)" -ne 'RAW' -or $_.IsOffline -or $_.IsReadOnly }).Count) {
                    return New-ALFGuestCheck 'NotDone' 'Data disks are not ready. Run performs destructive disk cleanup.'
                }
                return New-ALFGuestCheck 'Done' 'Node configured; RAW data disks ready for cluster pooling.'
            }
            'Node/Arc' {
                $c = Get-ALFGuestScriptConfig $Folder $Task.Script @('Tenant', 'Subscription', 'RG', 'Region')
                $node = Get-ALFGuestScriptConfig $Folder '12.Node-Configure.ps1' @('AZLnodename')
                $agentPath = 'C:\Program Files\AzureConnectedMachineAgent\azcmagent.exe'
                if (-not (Test-Path -LiteralPath $agentPath) -or -not (Get-Command Get-ArcBootstrapStatus -ErrorAction SilentlyContinue)) {
                    return New-ALFGuestCheck 'NotDone' 'Arc registration components are not available yet.'
                }
                $bootstrap = Get-ArcBootstrapStatus -ErrorAction Stop
                if ([string]::IsNullOrWhiteSpace($bootstrap.Response.Status)) { throw 'Arc bootstrap returned no status.' }
                if ($bootstrap.Response.Status -eq 'Failed') { return New-ALFGuestCheck 'Failed' 'Arc bootstrap reports failure; review the registration log.' }
                if ($bootstrap.Response.Status -ne 'Succeeded') { return New-ALFGuestCheck 'Attention' 'Arc bootstrap is incomplete or still updating.' }
                $agent = Get-ALFGuestArcAgentInfo $agentPath
                foreach ($field in 'status', 'resourceName', 'tenantId', 'subscriptionId', 'resourceGroup', 'location') {
                    if ([string]::IsNullOrWhiteSpace($agent.$field)) { throw "Arc agent status is missing '$field'." }
                }
                if ($agent.status -ine 'Connected' -or $agent.resourceName -ine $node.AZLnodename -or $agent.tenantId -ine $c.Tenant -or
                    $agent.subscriptionId -ine $c.Subscription -or $agent.resourceGroup -ine $c.RG -or $agent.location -ine $c.Region) {
                    return New-ALFGuestCheck 'Attention' 'Arc is disconnected or registered to a different Azure target.'
                }
                return New-ALFGuestCheck 'Done' 'Arc bootstrap succeeded; agent is connected to the planned Azure target.'
            }
            default { throw "No status check exists for $Role/$($Task.Id)." }
        }
    }
    catch {
        $allowRun = -not $clusterPresent -and -not ($Role -eq 'Node' -and $Task.Id -eq 'Configure')
        return New-ALFGuestCheck 'Attention' "Status check failed: $($_.Exception.Message)" $allowRun
    }
}

function Resolve-ALFGuestTaskState($Check, $Record, [bool]$Running, $Receipt, [string]$ReceiptError) {
    if ($Running) { return New-ALFGuestCheck 'Running' 'In its own PowerShell window.' $false }
    if ($ReceiptError) { return New-ALFGuestCheck 'Attention' $ReceiptError $Check.RunAllowed }
    if ($Check.State -eq 'Done') {
        if ($Receipt -and $Receipt.ExitCode -ne 0) { $Check.Detail += ' Last run reported an error; configuration is currently detected.' }
        if ($Record.LaunchError) { $Check.Detail += " $($Record.LaunchError)" }
        return $Check
    }
    if ($Check.RestartRequired -or $Check.State -eq 'Failed') { return $Check }
    if ($Record.LaunchError) { return New-ALFGuestCheck 'Failed' $Record.LaunchError $Check.RunAllowed }
    if ($Receipt -and $Receipt.ExitCode -ne 0) { return New-ALFGuestCheck 'Failed' "Last run failed. $($Check.Detail)" $Check.RunAllowed }
    if ($Receipt) { return New-ALFGuestCheck 'Attention' "Configuration incomplete. $($Check.Detail)" $Check.RunAllowed }
    if ($Record.Started) { return New-ALFGuestCheck 'Attention' "Restarted or interrupted. $($Check.Detail)" $Check.RunAllowed }
    return $Check
}

function ConvertTo-ALFGuestRecords($Saved, [string]$Role, [string]$Version, [string[]]$Ids) {
    $compatible = @($Version, '2.0.7', '2.0.8', '2.0.9', '2.0.10', '2.0.11', '2.0.12', '2.0.13', '2.0.14', '2.0.15', '2.0.16', '2.0.17', '2.0.18', '2.0.19', '2.0.20', '2.0.21', '2.0.22', '2.0.23', '2.1.0', '2.1.1', '2.1.2', '2.1.3', '2.1.4', '2.1.5', '2.1.6', '2.1.7', '2.1.8', '2.1.9', '2.2.0', '2.1.11', '2.1.12', '2.1.13', '2.2.00', '2.2.01', '2.2.02', '2.2.03', '2.2.04', '2.2.05', '2.2.06', '2.2.07', '2.2.08', '2.2.09', '2.2.10', '2.2.11', '2.2.12', '2.2.13', '2.2.14', '2.2.15')
    if ($Saved.Role -ne $Role -or $Saved.Version -notin $compatible -or
        ($Saved.SchemaVersion -and $Saved.SchemaVersion -notin 1, 2) -or -not $Saved.Steps) {
        throw 'State belongs to another role/release, or has an unsupported schema.'
    }
    $records = @{}
    foreach ($property in $Saved.Steps.PSObject.Properties) {
        if ($property.Name -notin $Ids) { continue }
        $record = @{}
        foreach ($field in $property.Value.PSObject.Properties) {
            if ($field.Name -in 'Started', 'ResultPath', 'ProcessId', 'ProcessStarted', 'LaunchError') { $record[$field.Name] = $field.Value }
        }
        $records[$property.Name] = $record
    }
    return $records
}
