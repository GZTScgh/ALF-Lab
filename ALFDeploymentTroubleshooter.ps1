# Version: ALF Lab Builder 2.1.13
# Admin station deployment troubleshooter. Watches an Azure Local deployment on a node from ADM1:
# where the logs are, whether they are still being written, and read-only guided checks.
# The only local change it can make is adding the nodes to this computer's WinRM TrustedHosts (Trust nodes).

$ALFVersion = '2.1.13'
$Here = $PSScriptRoot
try {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase -ErrorAction Stop
}
catch {
    Write-Host "The deployment troubleshooter cannot load WPF: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

# Values from the Planning Console, filled in by Roll out scripts.
$PlanNodeNames = @('{{NodeName1}}', '{{NodeName2}}')
$PlanNodeCount = '{{NodeCount}}'
$PlanIPStart = '{{NodeIPStart}}'
$PlanIPEnd = '{{NodeIPEnd}}'
$PlanLocalAdmin = '{{LocalAdminName}}'
$PlanDomain = '{{DomainNetbios}}'

#Suggests the next node name (AzL2113Node2 -> AzL2113Node3), like Get-ALFNextNodeName on the host.
function Get-ALFTroubleshooterNextName([string[]]$Names) {
    $last = if ($Names.Count) { $Names[-1] } else { 'Node1' }
    if ($last -match '^(.*?)([0-9]+)$' -and $Matches[1]) { $prefix = $Matches[1]; $number = [long]$Matches[2]; $width = $Matches[2].Length }
    else { $prefix = $last; $number = 1; $width = 1 }
    for ($i = 1; $i -le 1000; $i++) {
        $digits = ($number + $i).ToString().PadLeft($width, '0')
        $stem = if ($prefix.Length + $digits.Length -gt 15) { $prefix.Substring(0, [Math]::Max(0, 15 - $digits.Length)) } else { $prefix }
        $candidate = $stem + $digits
        if ($candidate -match '^[A-Za-z0-9][A-Za-z0-9-]{0,14}$' -and $candidate -notmatch '^[0-9]+$' -and $Names -notcontains $candidate) { return $candidate }
    }
    for ($i = 1; $i -le 1000; $i++) { if ($Names -notcontains "Node$i") { return "Node$i" } }
}

#The planned nodes with the IP that script 11 gives each one (start address + position).
#Returns nothing while the plan values are still placeholders.
function Get-ALFTroubleshooterNodes([string[]]$Names, [string]$Count, [string]$IPStart, [string]$IPEnd) {
    if ("$($Names -join '')$Count$IPStart$IPEnd" -match '\{\{') { return @() }
    $wanted = 0
    if (-not [int]::TryParse($Count, [ref]$wanted)) { $wanted = @($Names).Count }
    $wanted = [Math]::Max(1, [Math]::Min(16, $wanted))
    $list = [Collections.Generic.List[string]]::new()
    foreach ($name in $Names) { if ($name -and $list.Count -lt $wanted) { $list.Add($name.Trim()) } }
    while ($list.Count -lt $wanted) { $list.Add((Get-ALFTroubleshooterNextName $list.ToArray())) }
    $startBytes = $null; $endLast = 255
    $ipv4 = '^\s*\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}\s*$'
    $address = $null
    if ($IPStart -match $ipv4 -and [Net.IPAddress]::TryParse($IPStart.Trim(), [ref]$address)) { $startBytes = $address.GetAddressBytes() }
    $address = $null
    if ($IPEnd -match $ipv4 -and [Net.IPAddress]::TryParse($IPEnd.Trim(), [ref]$address)) { $endLast = [int]$address.GetAddressBytes()[3] }
    for ($n = 0; $n -lt $list.Count; $n++) {
        $ip = ''
        if ($startBytes) {
            $last = [int]$startBytes[3] + $n
            if ($last -le $endLast -and $last -le 254) { $ip = "{0}.{1}.{2}.{3}" -f $startBytes[0], $startBytes[1], $startBytes[2], $last }
        }
        $label = if ($ip) { "$($list[$n]) - $ip" } else { $list[$n] }
        [pscustomobject]@{ Name = $list[$n]; IP = $ip; Label = $label }
    }
}

#Turns the node box text into the computer to connect to: the name (default) or the IP.
function Get-ALFTroubleshooterTarget([string]$Text, $Nodes, [string]$By = 'Name') {
    $value = "$Text".Trim()
    if (-not $value) { return '' }
    foreach ($node in @($Nodes)) {
        if (-not $node) { continue }
        if ($value -ieq $node.Label -or $value -ieq $node.Name -or ($node.IP -and $value -ieq $node.IP)) {
            if ($By -eq 'Name' -or -not $node.IP) { return $node.Name }
            return $node.IP
        }
    }
    if ($value -match '^\s*(\S+)\s+-\s+(\S+)\s*$') {
        if ($By -eq 'Name') { return $Matches[1] }
        return $Matches[2]
    }
    return $value
}

#Remoting does not accept ".\user". A bare local account is sent as NODE\user when the node name is known.
function Get-ALFRemoteUserName([string]$User, [string]$NodeName) {
    $value = "$User".Trim()
    if ($value.StartsWith('.\')) { $value = $value.Substring(2) }
    if ($value -and $NodeName -and $value -notmatch '[\\@]') { $value = "$($NodeName.Trim())\$value" }
    return $value
}

#Merges names into the TrustedHosts list: comma separated, no duplicates, and "*" stays "*".
function Get-ALFTrustedHostsValue([string]$Current, [string[]]$Add) {
    $items = [Collections.Generic.List[string]]::new()
    foreach ($item in (@("$Current" -split ',') + @($Add))) {
        $value = "$item".Trim()
        if (-not $value) { continue }
        if ($value -eq '*') { return '*' }
        $known = $false
        foreach ($existing in $items) { if ($existing -ieq $value) { $known = $true; break } }
        if (-not $known) { $items.Add($value) }
    }
    return ($items -join ',')
}

#A plain-language next step for a remoting error.
function Get-ALFRemotingHint([string]$Message, [string]$LocalAdmin, [string]$Domain) {
    $text = "$Message"
    if ($text -match '(?i)TrustedHosts') {
        return 'This admin station does not trust the node yet. Click "Trust nodes..." once, then connect again. Connecting by IP address always needs this.'
    }
    if ($text -match '(?i)Access is denied') {
        return "Use the node's local administrator ($LocalAdmin, or NODE\$LocalAdmin). After the deployment joins the node to the domain you can also use $Domain\$LocalAdmin or a domain admin. If a local account other than the built-in Administrator is still denied, the node may need LocalAccountTokenFilterPolicy=1, or try the built-in Administrator."
    }
    if ($text -match '(?i)user name or password|logon failure|password is incorrect') {
        return "The user name or password was not accepted. Use the node's local administrator ($LocalAdmin) and the password set in the Planning Console."
    }
    if ($text -match '(?i)cannot connect|cannot be reached|timed out|network path|WinRM cannot complete|did not respond') {
        return 'The node did not answer on WinRM (port 5985). It may be off or restarting (normal during a deployment), or the name or IP address is wrong. Wait a few minutes and try again. If this admin station cannot find the node by name, set Connect by to IP address.'
    }
    if ($text -match '(?i)Kerberos|cannot find the computer|no logon servers|computer name') {
        return "Name-based sign-in failed (the nodes are not in the domain until the deployment joins them). Click `"Trust nodes...`" once, or set Connect by to IP address, and sign in with the local administrator ($LocalAdmin)."
    }
    return 'Check that the node is running, then test WinRM from here with: Test-WSMan <node IP>'
}

#Succeeded only when the newest CloudDeployment log reports Success for the whole deployment, then that the CloudDeployment action plan completed, and nothing ran after it.
function Get-ALFDeploymentOutcome($Snapshot) {
    $result = [ordered]@{ Succeeded = $false; Line = '' }
    if (-not $Snapshot -or -not $Snapshot.LogsFound) { return [pscustomobject]$result }
    $lines = @($Snapshot.Markers | Where-Object { $_ } | ForEach-Object { "$_" })
    if (-not $lines.Count -and $Snapshot.Tail) { $lines = @("$($Snapshot.Tail)" -split "`r?`n" | Where-Object { $_ }) }
    $done = -1
    for ($i = $lines.Count - 1; $i -ge 0; $i--) {
        if ($lines[$i] -match "(?i)Action plan 'CloudDeployment' completed(\.|\s*$)") { $done = $i; break }
    }
    if ($done -lt 0) { return [pscustomobject]$result }
    $status = ''
    for ($i = 0; $i -lt $done; $i++) {
        $match = [regex]::Match($lines[$i], "(?i)Status of ('FullCloudDeployment'|step '0 - Deploy[^']*') is '([^']+)'")
        if ($match.Success) { $status = $match.Groups[2].Value }
    }
    if ($status -ne 'Success') { return [pscustomobject]$result }
    for ($i = $done + 1; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match "(?i)Status of .+ is '(?!Success')" -or $lines[$i] -match '(?i)action plan .*(start|fail|error)') { return [pscustomobject]$result }
    }
    $line = $lines[$done].Trim()
    if ($line.Length -gt 160) { $line = $line.Substring(0, 157) + '...' }
    $result.Succeeded = $true
    $result.Line = $line
    return [pscustomobject]$result
}

#Decides whether the deployment looks alive from two snapshots of the same node.
function Get-ALFDeploymentVerdict($Snapshot, $Previous) {
    $result = [ordered]@{ State = 'Unknown'; Color = '#605E5C'; TextColor = '#FFFFFF'; Reason = ''; Advice = ''; AgeMinutes = $null; Completed = $false }
    if (-not $Snapshot) {
        $result.Reason = 'No information from the node yet.'
        $result.Advice = 'Pick a node and click "Connect and check".'
        return [pscustomobject]$result
    }
    if (-not $Snapshot.LogsFound) {
        $result.State = 'Not started on this node'
        $result.Reason = "C:\CloudDeployment\Logs does not exist or is empty on $($Snapshot.Computer)."
        $result.Advice = 'The deployment writes its main logs on the seed node (usually node 1). Check that node. If the deployment has not been started in the Azure portal yet, this is expected.'
    }
    else {
        $age = [Math]::Round([double]$Snapshot.AgeMinutes, 1)
        $result.AgeMinutes = $age
        $grew = $false
        if ($Previous -and $Previous.LogsFound -and "$($Previous.Computer)" -eq "$($Snapshot.Computer)") {
            if ([long]$Snapshot.LatestWriteTicks -gt [long]$Previous.LatestWriteTicks -or [long]$Snapshot.TotalLength -gt [long]$Previous.TotalLength) { $grew = $true }
        }
        if ((Get-ALFDeploymentOutcome $Snapshot).Succeeded) {
            $result.State = 'Deployment completed'
            $result.Color = '#107C10'
            $result.Completed = $true
            $result.Reason = "The newest deployment log says the deployment finished with Success (last write $age minutes ago). The logs stay quiet now because there is nothing left to do."
            $result.Advice = 'Confirm Succeeded on the Deployments page of the Azure Local instance in the Azure portal. You can turn off "Check every 60 seconds".'
        }
        elseif ($grew -or $age -le 10) {
            $result.State = 'Progressing'
            # Light green needs dark text to stay readable.
            $result.Color = '#90EE90'
            $result.TextColor = '#0B3D0B'
            $result.Reason = if ($grew) { "The logs changed since the last check. Newest write: $age minutes ago." } else { "The newest deployment log was written $age minutes ago." }
            $result.Advice = 'Nothing to do. Turn on auto-refresh or check again in a few minutes.'
        }
        elseif ($age -le 30 -or ($age -le 90 -and "$($Snapshot.TaskState)" -eq 'Running')) {
            $result.State = 'Quiet - keep watching'
            $result.Color = '#8A6100'
            $result.Reason = "No log writes for $age minutes. Restarts, updates and storage steps can be quiet for a while."
            $result.Advice = 'Check again in 10-15 minutes. Read the end of the newest file to see which step is running.'
        }
        else {
            $result.State = 'Possibly stalled'
            $result.Color = '#A4262C'
            $result.Reason = "No deployment log writes for $age minutes."
            $result.Advice = 'Look at the deployment in the Azure portal first. Succeeded: quiet logs are expected. Failed: read the end of the newest file and the errors. Still in progress: run the guided checks (orchestrator service, scheduled task, failure scan).'
        }
    }
    if (-not $result.Completed -and $null -ne $Snapshot.UptimeMinutes -and "$($Snapshot.UptimeMinutes)" -ne '' -and [double]$Snapshot.UptimeMinutes -le 20) {
        $result.Reason += " The node restarted $($Snapshot.UptimeMinutes) minutes ago; deployments restart nodes, so give it time."
    }
    return [pscustomobject]$result
}

#The whole window turns green once the deployment has completed successfully.
function Get-ALFWindowColors($Verdict) {
    if ($Verdict -and $Verdict.Completed) { return [pscustomobject]@{ Window = '#6BBF59'; Tabs = '#DFF6DD' } }
    return [pscustomobject]@{ Window = '#F3F3F3'; Tabs = '' }
}

#Reads the Add-Check entries of AzureLocal-DeploymentTroubleshooter.ps1 without running that script.
function Get-ALFTroubleshooterCatalog([string]$Path) {
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    if ($errors -and $errors.Count) { throw "The checks in $Path could not be read: $($errors[0].Message)" }
    $calls = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Add-Check' }, $true)
    foreach ($call in $calls) {
        $values = @{}
        $core = $false
        $elements = $call.CommandElements
        for ($i = 1; $i -lt $elements.Count; $i++) {
            $element = $elements[$i]
            if ($element -isnot [System.Management.Automation.Language.CommandParameterAst]) { continue }
            $name = $element.ParameterName
            if ($name -eq 'Core') { $core = $true; continue }
            $argument = $element.Argument
            if (-not $argument -and $i + 1 -lt $elements.Count -and $elements[$i + 1] -isnot [System.Management.Automation.Language.CommandParameterAst]) {
                $i++
                $argument = $elements[$i]
            }
            if ($argument -is [System.Management.Automation.Language.StringConstantExpressionAst]) { $values[$name] = $argument.Value }
        }
        if (-not $values['Name'] -or -not $values['Command']) { continue }
        $marker = if ($core) { ' *' } else { '' }
        [pscustomobject]@{
            Category = "$($values['Category'])"
            Name     = "$($values['Name'])"
            Why      = "$($values['Why'])"
            When     = "$($values['When'])"
            LookFor  = "$($values['LookFor'])"
            Command  = "$($values['Command'])".Trim()
            Core     = $core
            Label    = ('{0}: {1}{2}' -f $values['Category'], $values['Name'], $marker)
        }
    }
}

#Only commands that read and finish on their own are sent to a node.
function Test-ALFReadOnlyCommand([string]$Command) {
    if (-not "$Command".Trim()) { return $false }
    $verbs = @('Restart', 'Stop', 'Set', 'Remove', 'Install', 'Uninstall', 'Enable', 'Disable', 'Repair', 'Resume', 'Suspend', 'Clear', 'Rename', 'Move', 'Update', 'Register', 'Unregister', 'Invoke')
    if ($Command -match ('(?i)\b(' + ($verbs -join '|') + ')-')) { return $false }
    if ($Command -match '(?i)\bStart-(Service|ScheduledTask|Process|Job)') { return $false }
    if ($Command -match '(?i)\s-Wait\b|\bRead-Host\b|\bOut-GridView\b') { return $false }
    return $true
}

function Format-ALFSnapshotSummary($Snapshot) {
    if (-not $Snapshot) { return 'No information yet.' }
    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add("Node: $($Snapshot.Computer)    Time on the node: $($Snapshot.NodeTime) ($($Snapshot.TimeZone))")
    $domain = if ($Snapshot.PartOfDomain) { "$($Snapshot.Domain)" } else { 'not joined yet (workgroup)' }
    $lines.Add("Last restart: $($Snapshot.BootTime) (up $($Snapshot.UptimeMinutes) minutes)    Domain: $domain")
    if ($Snapshot.LogsFound) {
        $lines.Add(('Deployment logs (C:\CloudDeployment\Logs): {0} files, {1:N1} MB, newest write {2} ({3} minutes ago)' -f $Snapshot.FileCount, ([double]$Snapshot.TotalLength / 1MB), $Snapshot.LatestWrite, $Snapshot.AgeMinutes))
        $outcome = Get-ALFDeploymentOutcome $Snapshot
        if ($outcome.Succeeded) { $lines.Add("Deployment result in the log: Succeeded ($($outcome.Line))") }
    }
    else { $lines.Add('Deployment logs: C:\CloudDeployment\Logs was not found or is empty on this node.') }
    if ($Snapshot.MasLogsTime) { $lines.Add("C:\MASLogs: newest write $($Snapshot.MasLogsTime) ($($Snapshot.MasLogsAgeMinutes) minutes ago)") }
    else { $lines.Add('C:\MASLogs: not found or empty.') }
    $task = if ($Snapshot.TaskState) { "$($Snapshot.TaskState)" } else { 'not found' }
    if ($Snapshot.TaskLastRun) { $task += " (last run $($Snapshot.TaskLastRun), result $($Snapshot.TaskResult))" }
    $lines.Add("LCMController service: $($Snapshot.LcmService)    Scheduled task LCMAzureStackDeploy: $task")
    $problems = @($Snapshot.Errors | Where-Object { $_ })
    if ($problems.Count) { $lines.Add('Could not read: ' + ($problems -join '; ')) }
    return ($lines -join "`r`n")
}

function Format-ALFSnapshotReport($Snapshot, $Verdict, [string]$Target) {
    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add("ALF Lab Builder $ALFVersion - Azure Local deployment report")
    $lines.Add('Created on the admin station: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
    $lines.Add("Target: $Target")
    $lines.Add('')
    if ($Verdict) {
        $lines.Add("Verdict: $($Verdict.State)")
        $lines.Add("Why: $($Verdict.Reason)")
        $lines.Add("Next: $($Verdict.Advice)")
        $lines.Add('')
    }
    $lines.Add((Format-ALFSnapshotSummary $Snapshot))
    if ($Snapshot) {
        $stamp = @($Snapshot.StampInfo | Where-Object { $_ })
        if ($stamp.Count) {
            $lines.Add('')
            $lines.Add('Deployment stamp information (registry):')
            foreach ($item in $stamp) { $lines.Add("  $item") }
        }
        $files = @($Snapshot.Files | Where-Object { $_ })
        if ($files.Count) {
            $lines.Add('')
            $lines.Add('Newest files in C:\CloudDeployment\Logs:')
            foreach ($file in $files) { $lines.Add(('  {0}  {1,10} KB  {2}' -f $file.When, $file.SizeKB, $file.Name)) }
        }
        if ($Snapshot.Tail) {
            $lines.Add('')
            $lines.Add("End of $($Snapshot.TailFile):")
            $lines.Add("$($Snapshot.Tail)")
        }
    }
    return ($lines -join "`r`n")
}

#The "Where are the logs?" tab.
function Get-ALFLogGuide($Nodes, [string]$LocalAdmin) {
    $known = @($Nodes | Where-Object { $_ })
    $seed = if ($known.Count) { $known[0].Label } else { 'node 1' }
    $admin = if ($LocalAdmin -and $LocalAdmin -notmatch '\{\{') { $LocalAdmin } else { 'the local administrator' }
    $text = @'
WHERE TO LOOK WHILE AZURE LOCAL DEPLOYS

1. Main deployment logs - on the seed node
   The deployment is driven from one node, the seed node. It is usually the first node
   (in this lab: [SEED]). Its main logs are in:
       C:\CloudDeployment\Logs
   The CloudDeployment*.log files describe each step. Validation results are written here too.
   Newest files (run on the node):
       Get-ChildItem C:\CloudDeployment\Logs -Recurse -File | Sort-Object LastWriteTime -Descending | Select-Object -First 10 LastWriteTime, Length, FullName
   Follow the newest file live (Ctrl+C stops):
       Get-Content "<full path of the file>" -Tail 50 -Wait

2. Other places on the nodes
   C:\MASLogs                                       More deployment and validation logs
   C:\ProgramData\GuestConfig\extension_logs        Azure Arc extensions, including the LCM controller
   C:\ProgramData\AzureConnectedMachineAgent\Log    Azure Arc agent (himds.log, azcmagent.log)
   C:\Windows\Cluster\Reports                       Cluster validation and creation reports

3. In the Azure portal
   Open the Azure Local instance and its Deployments page to see each step and its status.

IS IT PROGRESSING OR STALLED?
   Normal quiet periods: node restarts, updates, storage setup and other long steps can
   leave the logs quiet for 10-30 minutes, sometimes longer.
   Signs of a stall:
     - no new writes in C:\CloudDeployment\Logs for 30-60 minutes or more
     - the LCMController service is not running
     - the LCMAzureStackDeploy scheduled task is not running
     - the same error repeats at the end of the newest log
     - the step shown in the portal has not changed for hours
   If it really stopped: find the first real error (Guided checks tab, failure scan), fix the
   cause, then resume (retry) the deployment from the Azure portal.

HOW A FINISHED DEPLOYMENT LOOKS
   When the deployment succeeds, the newest CloudDeployment*.log ends with lines like:
       Action: Status of 'FullCloudDeployment' is 'Success'.
       Step: Status of step '0 - Deploy Azure Stack HCI' is 'Success'.
       Action plan execution completed for action plan 'CloudDeployment'.
       Action: Action plan 'CloudDeployment' completed.
   After that the logs stay quiet for good, because there is nothing left to do. Monitor
   progress then turns the window green and shows "Deployment completed" instead of
   "Possibly stalled". Confirm Succeeded on the Deployments page in the Azure portal.

CLOCK AND TIME SYNC
   Azure sign-in, Arc registration and certificates fail when a node clock is off by more than
   a few minutes. Guided checks > Node context > "Time synchronization (w32tm)" shows the time
   source and last sync, and compares the node clock with the domain controllers. On a node:
       w32tm /query /status /verbose
       w32tm /monitor
   In the domain the source should be a domain controller (ContosoDC1 in this lab). Offsets
   under one second are healthy; minutes of drift break sign-in.

HOW THIS TOOL CONNECTS
   It uses PowerShell remoting (WinRM, port 5985) from this admin station and connects by node
   name by default. Before the deployment the nodes are not in the domain, so sign in as [ADMIN]
   with the password set in the Planning Console, and click "Trust nodes..." once so this
   computer may connect to them. If the node name cannot be found, set Connect by to IP address.
   "Check every 60 seconds" is on by default: after the first "Connect and check" it keeps the
   verdict current while the window is open.
   Everything this tool runs on a node only reads; nothing on the nodes is changed.
'@
    return $text.Replace('[SEED]', $seed).Replace('[ADMIN]', $admin)
}

# Runs on the node and returns one JSON string; times are the node's own clock.
$SnapshotScript = @'
$format = 'yyyy-MM-dd HH:mm:ss'
$now = Get-Date
$errors = [Collections.Generic.List[string]]::new()
$root = 'C:\CloudDeployment\Logs'
$r = [ordered]@{ Computer = $env:COMPUTERNAME; NodeTime = $now.ToString($format); LogRoot = $root; LogsFound = $false }
try { $r.TimeZone = (Get-TimeZone).Id } catch { $errors.Add("Time zone: $($_.Exception.Message)") }
try {
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
    $r.BootTime = $os.LastBootUpTime.ToString($format)
    $r.UptimeMinutes = [int][Math]::Floor(($now - $os.LastBootUpTime).TotalMinutes)
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
    $r.Domain = "$($cs.Domain)"
    $r.PartOfDomain = [bool]$cs.PartOfDomain
}
catch { $errors.Add("Computer: $($_.Exception.Message)") }
try {
    if (Test-Path -LiteralPath $root) {
        $files = @(Get-ChildItem -LiteralPath $root -Recurse -File -ErrorAction SilentlyContinue)
        if ($files.Count) {
            $sorted = @($files | Sort-Object LastWriteTime -Descending)
            $newest = $sorted[0]
            $r.LogsFound = $true
            $r.FileCount = $files.Count
            $r.TotalLength = [long]($files | Measure-Object Length -Sum).Sum
            $r.LatestWrite = $newest.LastWriteTime.ToString($format)
            $r.LatestWriteTicks = [long]$newest.LastWriteTimeUtc.Ticks
            $r.AgeMinutes = [Math]::Round(($now - $newest.LastWriteTime).TotalMinutes, 1)
            $r.Files = @($sorted | Select-Object -First 15 | ForEach-Object {
                    [pscustomobject]@{ When = $_.LastWriteTime.ToString($format); SizeKB = [Math]::Round($_.Length / 1KB, 1); Name = $_.FullName.Substring($root.Length).TrimStart('\') }
                })
            $tailFile = $sorted | Where-Object { $_.Name -like 'CloudDeployment*' } | Select-Object -First 1
            if (-not $tailFile) { $tailFile = $newest }
            $r.TailFile = $tailFile.FullName
            # [string[]] drops the PSPath properties Get-Content adds, so the lines serialize as plain text.
            $end = [string[]]@(Get-Content -LiteralPath $tailFile.FullName -Tail 400 -ErrorAction Stop)
            $r.Tail = (@($end | Select-Object -Last 60) -join "`r`n")
            $r.Markers = @($end | Where-Object { $_ -match "(?i)action plan '|status of " } | Select-Object -Last 30)
        }
    }
}
catch { $errors.Add("Deployment logs: $($_.Exception.Message)") }
try {
    if (Test-Path -LiteralPath 'C:\MASLogs') {
        $mas = Get-ChildItem -LiteralPath 'C:\MASLogs' -Recurse -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($mas) {
            $r.MasLogsTime = $mas.LastWriteTime.ToString($format)
            $r.MasLogsAgeMinutes = [Math]::Round(($now - $mas.LastWriteTime).TotalMinutes, 1)
            $r.MasLogsFile = $mas.FullName
        }
    }
}
catch { $errors.Add("MASLogs: $($_.Exception.Message)") }
try {
    $service = Get-Service -Name 'LCMController' -ErrorAction SilentlyContinue
    $r.LcmService = if ($service) { [string]$service.Status } else { 'Not found' }
}
catch { $errors.Add("LCMController: $($_.Exception.Message)") }
try {
    $task = Get-ScheduledTask -TaskName 'LCMAzureStackDeploy' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($task) {
        $r.TaskState = [string]$task.State
        $info = $task | Get-ScheduledTaskInfo -ErrorAction SilentlyContinue
        if ($info) {
            if ($info.LastRunTime) { $r.TaskLastRun = $info.LastRunTime.ToString($format) }
            $r.TaskResult = '0x{0:X}' -f [long]$info.LastTaskResult
        }
    }
}
catch { $errors.Add("Scheduled task: $($_.Exception.Message)") }
try {
    $key = 'HKLM:\SOFTWARE\Microsoft\LCMAzureStackStampInformation'
    if (Test-Path -LiteralPath $key) {
        $properties = Get-ItemProperty -LiteralPath $key -ErrorAction Stop
        $r.StampInfo = @($properties.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object { '{0} = {1}' -f $_.Name, $_.Value })
    }
}
catch { $errors.Add("Stamp information: $($_.Exception.Message)") }
$r.Errors = @($errors)
[pscustomobject]$r | ConvertTo-Json -Depth 4 -Compress
'@

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$PSCommandPath`""
    return
}
if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$PSCommandPath`""
    return
}

# Runs in a background runspace so the window stays responsive while a node is slow to answer.
$WorkerScript = {
    param([string]$Computer, $Credential, [string]$ScriptText, [object[]]$Arguments)
    try {
        $invoke = @{
            ComputerName  = $Computer
            ScriptBlock   = [scriptblock]::Create($ScriptText)
            SessionOption = (New-PSSessionOption -OpenTimeout 20000 -OperationTimeout 600000)
            ErrorAction   = 'Stop'
        }
        if ($Arguments) { $invoke.ArgumentList = $Arguments }
        if ($Credential) { $invoke.Credential = $Credential }
        $data = Invoke-Command @invoke
        [pscustomobject]@{ Ok = $true; Data = $data; Error = '' }
    }
    catch { [pscustomobject]@{ Ok = $false; Data = $null; Error = $_.Exception.Message } }
}
$TailScript = 'param($Path, $Lines) Get-Content -LiteralPath $Path -Tail $Lines -ErrorAction Stop | Out-String -Width 400'
$CheckScript = 'param($Text) try { & ([scriptblock]::Create($Text)) 2>&1 | Out-String -Width 250 } catch { "The check failed on the node: $($_.Exception.Message)" }'

[xml]$Xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="ALF Lab Builder - Deployment Troubleshooter" Width="1080" Height="760" MinWidth="700" MinHeight="520"
        WindowStartupLocation="CenterScreen" FontFamily="Segoe UI" FontSize="14" Background="#F3F3F3">
  <DockPanel Margin="12">
    <StackPanel DockPanel.Dock="Top" Margin="0,0,0,8">
      <WrapPanel>
        <TextBlock Name="txtTitle" Text="Azure Local deployment troubleshooter" FontSize="22" FontWeight="SemiBold" Foreground="#0B5394"/>
        <Border Background="#0B5394" CornerRadius="4" Padding="8,2" Margin="12,4,0,4" VerticalAlignment="Center">
          <TextBlock Name="txtVersion" Foreground="White" FontWeight="SemiBold"/>
        </Border>
      </WrapPanel>
      <TextBlock Name="txtIntro" TextWrapping="Wrap" Foreground="#444444" Margin="0,2,0,0"
                 Text="Watch a deployment from this admin station: where the logs are, whether they are still being written, and read-only checks on a node. Start with the seed node (usually node 1)."/>
      <Border Name="borderPlaceholder" Background="#FFF4CE" CornerRadius="4" Padding="8" Margin="0,6,0,0" Visibility="Collapsed">
        <TextBlock Name="txtPlaceholder" TextWrapping="Wrap"/>
      </Border>
    </StackPanel>
    <TextBlock Name="txtStatus" DockPanel.Dock="Bottom" Foreground="#444444" TextWrapping="Wrap" Margin="0,8,0,0"/>
    <Border DockPanel.Dock="Top" Background="White" BorderBrush="#DDDDDD" BorderThickness="1" CornerRadius="4" Padding="10" Margin="0,0,0,8">
      <WrapPanel Name="panelConnection">
        <StackPanel Margin="0,0,8,0">
          <TextBlock Text="Node" FontSize="12" Foreground="Gray"/>
          <ComboBox Name="cmbNode" Width="290" Height="28" IsEditable="True"
                    ToolTip="Pick a planned node or type a name or IP address. The main deployment logs are on the seed node (usually node 1)."/>
        </StackPanel>
        <StackPanel Margin="0,0,8,0">
          <TextBlock Text="Connect by" FontSize="12" Foreground="Gray"/>
          <ComboBox Name="cmbConnectBy" Width="110" Height="28" SelectedIndex="1"
                    ToolTip="Name is the default. Before the nodes join the domain, click Trust nodes once. If this admin station cannot find the node by name, pick IP address.">
            <ComboBoxItem Content="IP address"/>
            <ComboBoxItem Content="Name"/>
          </ComboBox>
        </StackPanel>
        <StackPanel Margin="0,0,8,0">
          <TextBlock Text="User (node local admin)" FontSize="12" Foreground="Gray"/>
          <TextBox Name="txtUser" Width="150" Height="28" VerticalContentAlignment="Center"
                   ToolTip="The node's local administrator from the Planning Console. Leave empty to use your own sign-in (needs a domain-joined node and connect by name)."/>
        </StackPanel>
        <StackPanel Margin="0,0,8,0">
          <TextBlock Text="Password" FontSize="12" Foreground="Gray"/>
          <PasswordBox Name="pwd" Width="140" Height="28" VerticalContentAlignment="Center"/>
        </StackPanel>
        <Button Name="btnConnect" Content="Connect and check" Width="150" Height="28" Margin="0,0,8,0" VerticalAlignment="Bottom"
                ToolTip="Connect with PowerShell remoting (WinRM) and read the deployment logs. Nothing on the node is changed."/>
        <Button Name="btnTrust" Content="Trust nodes..." Width="110" Height="28" VerticalAlignment="Bottom"
                ToolTip="Add the planned nodes to this admin station's WinRM TrustedHosts list (needed before the nodes join the domain, and always by IP address). Asks before changing anything."/>
      </WrapPanel>
    </Border>
    <TabControl Name="tabs">
      <TabItem Header="Monitor progress">
        <Grid Margin="8">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*" MinHeight="60"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="2*" MinHeight="60"/>
          </Grid.RowDefinitions>
          <Grid Grid.Row="0" Margin="0,0,0,8">
            <Grid.ColumnDefinitions><ColumnDefinition Width="320"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <Border Name="borderVerdict" Background="#605E5C" CornerRadius="4" Padding="10" Margin="0,0,8,0" Height="190">
              <ScrollViewer Name="scrollVerdict" VerticalScrollBarVisibility="Auto">
                <StackPanel>
                  <TextBlock Name="txtVerdict" Text="Not checked yet" Foreground="White" FontSize="18" FontWeight="SemiBold" TextWrapping="Wrap"/>
                  <TextBlock Name="txtReason" Foreground="White" TextWrapping="Wrap" Margin="0,4,0,0"/>
                  <TextBlock Name="txtAdvice" Foreground="White" TextWrapping="Wrap" Margin="0,4,0,0" FontStyle="Italic"/>
                </StackPanel>
              </ScrollViewer>
            </Border>
            <TextBox Name="txtSummary" Grid.Column="1" Height="190" IsReadOnly="True" FontFamily="Consolas" FontSize="12"
                     TextWrapping="Wrap" VerticalScrollBarVisibility="Auto"/>
          </Grid>
          <WrapPanel Grid.Row="1" Margin="0,0,0,4">
            <Button Name="btnRefresh" Content="Check again" Width="120" Height="28" Margin="0,0,8,4"/>
            <CheckBox Name="chkAuto" Content="Check every 60 seconds" IsChecked="True" VerticalAlignment="Center" Margin="0,0,16,4"
                      ToolTip="On by default. Starts after the first Connect and check and keeps the verdict current while this window is open."/>
            <Button Name="btnShowFile" Content="Show end of selected file" Width="200" Height="28" Margin="0,0,8,4"
                    ToolTip="Read the last 200 lines of the file selected in the list below."/>
            <Button Name="btnOpenLogs" Content="Open log folder" Width="140" Height="28" Margin="0,0,8,4"
                    ToolTip="Open \\node\C$\CloudDeployment\Logs in File Explorer. Sign in as NODE\local admin if asked."/>
            <Button Name="btnSaveReport" Content="Save report" Width="120" Height="28" Margin="0,0,8,4"
                    ToolTip="Save the verdict, summary, file list and log tail to a text file in the scripts folder."/>
          </WrapPanel>
          <ListView Name="lstFiles" Grid.Row="2" FontSize="12">
            <ListView.View>
              <GridView>
                <GridViewColumn Header="Last write (node time)" Width="160" DisplayMemberBinding="{Binding When}"/>
                <GridViewColumn Header="Size (KB)" Width="90" DisplayMemberBinding="{Binding SizeKB}"/>
                <GridViewColumn Header="File (under C:\CloudDeployment\Logs)" Width="620" DisplayMemberBinding="{Binding Name}"/>
              </GridView>
            </ListView.View>
          </ListView>
          <GridSplitter Grid.Row="3" Height="6" HorizontalAlignment="Stretch" Background="#E1E1E1" ResizeDirection="Rows" Margin="0,4,0,0"/>
          <DockPanel Grid.Row="4">
            <TextBlock Name="txtTailTitle" DockPanel.Dock="Top" Text="End of the newest deployment log" FontWeight="SemiBold" Margin="0,4,0,4" TextTrimming="CharacterEllipsis"/>
            <TextBox Name="txtTail" IsReadOnly="True" FontFamily="Consolas" FontSize="12" TextWrapping="NoWrap"
                     HorizontalScrollBarVisibility="Auto" VerticalScrollBarVisibility="Auto"/>
          </DockPanel>
        </Grid>
      </TabItem>
      <TabItem Header="Where are the logs?">
        <TextBox Name="txtGuide" Margin="8" IsReadOnly="True" FontFamily="Consolas" FontSize="13" TextWrapping="NoWrap"
                 HorizontalScrollBarVisibility="Auto" VerticalScrollBarVisibility="Auto"/>
      </TabItem>
      <TabItem Header="Guided checks">
        <Grid Margin="8">
          <Grid.ColumnDefinitions><ColumnDefinition Width="340"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <DockPanel Grid.Column="0" Margin="0,0,8,0">
            <TextBlock DockPanel.Dock="Top" TextWrapping="Wrap" Foreground="#444444" Margin="0,0,0,4"
                       Text="Read-only checks from AzureLocal-DeploymentTroubleshooter.ps1. Checks marked * are the best place to start."/>
            <ListBox Name="lstChecks" DisplayMemberPath="Label"/>
          </DockPanel>
          <Grid Grid.Column="1">
            <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
            <TextBox Name="txtCheckInfo" Grid.Row="0" Height="190" IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" FontSize="13"/>
            <WrapPanel Grid.Row="1" Margin="0,6,0,6">
              <Button Name="btnRunCheck" Content="Run on node" Width="130" Height="28" Margin="0,0,8,0"
                      ToolTip="Run the selected read-only check on the node in the Node box."/>
              <Button Name="btnCopyCommand" Content="Copy command" Width="130" Height="28" Margin="0,0,8,0"/>
              <Button Name="btnOpenScript" Content="Open source script" Width="160" Height="28"
                      ToolTip="Open AzureLocal-DeploymentTroubleshooter.ps1 in Notepad. Run that script itself on a node; on this admin station it would only check this computer."/>
            </WrapPanel>
            <TextBox Name="txtCheckOutput" Grid.Row="2" IsReadOnly="True" FontFamily="Consolas" FontSize="12" TextWrapping="NoWrap"
                     HorizontalScrollBarVisibility="Auto" VerticalScrollBarVisibility="Auto"/>
          </Grid>
        </Grid>
      </TabItem>
    </TabControl>
  </DockPanel>
</Window>
'@

$Brush = New-Object Windows.Media.BrushConverter
try { $window = [Windows.Markup.XamlReader]::Load([Xml.XmlNodeReader]::new($Xaml)) }
catch { Write-Host "The troubleshooter window failed: $($_.Exception.Message)" -ForegroundColor Red; exit 1 }
$ui = @{}
$Xaml.SelectNodes('//*[@Name]') | ForEach-Object { $ui[$_.Name] = $window.FindName($_.Name) }
$ui.txtVersion.Text = "v$ALFVersion"
$script:Job = $null
$script:LastSnapshot = $null
$script:LastTarget = ''
$script:LastVerdict = $null
# Automatic checks wait for a check that started with a working sign-in, so they never prompt on their own.
$script:AutoReady = $false
$Nodes = @(Get-ALFTroubleshooterNodes $PlanNodeNames $PlanNodeCount $PlanIPStart $PlanIPEnd)
$LocalAdmin = if ($PlanLocalAdmin -notmatch '\{\{') { $PlanLocalAdmin } else { '' }
$DomainName = if ($PlanDomain -notmatch '\{\{') { $PlanDomain } else { 'DOMAIN' }
foreach ($node in $Nodes) { $ui.cmbNode.Items.Add($node.Label) | Out-Null }
if ($Nodes.Count) { $ui.cmbNode.SelectedIndex = 0 }
else {
    $ui.borderPlaceholder.Visibility = 'Visible'
    $ui.txtPlaceholder.Text = 'The planned node names and IP addresses are not filled in. Use Roll out scripts in the Planning Console and run step 8 (Copy scripts) in the Host Console again, or type a node name or IP address in the Node box.'
}
$ui.txtUser.Text = $LocalAdmin
$ui.txtGuide.Text = Get-ALFLogGuide $Nodes $LocalAdmin
$CatalogPath = Join-Path $Here 'AzureLocal-DeploymentTroubleshooter.ps1'
$Checks = @()
if (Test-Path -LiteralPath $CatalogPath -PathType Leaf) {
    try { $Checks = @(Get-ALFTroubleshooterCatalog $CatalogPath | Where-Object { Test-ALFReadOnlyCommand $_.Command }) }
    catch { $ui.txtCheckInfo.Text = "The checks could not be read: $($_.Exception.Message)" }
}
else { $ui.txtCheckInfo.Text = 'AzureLocal-DeploymentTroubleshooter.ps1 is not in this folder. Run step 8 (Copy scripts) again in the Host Console to deliver it.' }
foreach ($check in $Checks) { $ui.lstChecks.Items.Add($check) | Out-Null }
if ($Checks.Count) { $ui.txtCheckInfo.Text = 'Select a check on the left to see why and when to use it.' }

function Set-TsStatus([string]$Text) { $ui.txtStatus.Text = (Get-Date -Format 'HH:mm:ss') + "  $Text" }
function Show-TsMessage([string]$Text, [string]$Title = 'Deployment troubleshooter', [string]$Icon = 'Information') {
    [Windows.MessageBox]::Show($window, $Text, $Title, 'OK', $Icon) | Out-Null
}
function Set-TsBusy([bool]$Busy) {
    foreach ($name in 'btnConnect', 'btnRefresh', 'btnShowFile', 'btnRunCheck', 'btnTrust') { $ui[$name].IsEnabled = -not $Busy }
}
function Get-TsTarget {
    $by = if ($ui.cmbConnectBy.SelectedIndex -eq 1) { 'Name' } else { 'IP' }
    return (Get-ALFTroubleshooterTarget $ui.cmbNode.Text $Nodes $by)
}
function Get-TsNodeName([string]$Target) {
    foreach ($node in $Nodes) { if ($Target -ieq $node.IP -or $Target -ieq $node.Name) { return $node.Name } }
    if ($Target -and $Target -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { return ($Target -split '\.')[0] }
    return ''
}

#Returns a credential, $null for "use my own sign-in", or $false when the user must fix the sign-in first.
function Get-TsCredential([string]$Target) {
    $user = Get-ALFRemoteUserName $ui.txtUser.Text (Get-TsNodeName $Target)
    $problem = ''
    if (-not $user) {
        if ($Target -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { return $null }
        $example = if ($LocalAdmin) { " ($LocalAdmin)" } else { '' }
        $problem = "Connecting by IP address needs a user name and password. Enter the node's local administrator$example and its password."
    }
    elseif ($ui.pwd.SecurePassword.Length -eq 0) { $problem = "Enter the password for $user." }
    if ($problem) {
        $script:AutoReady = $false
        Show-TsMessage $problem 'Sign-in needed' 'Warning'
        return $false
    }
    return (New-Object Management.Automation.PSCredential($user, $ui.pwd.SecurePassword))
}

function Start-TsJob([string]$Kind, [string]$Target, [string]$ScriptText, [object[]]$Arguments, [string]$Context) {
    if ($script:Job) { Set-TsStatus 'Still waiting for the previous answer...'; return }
    if (-not $Target) { Show-TsMessage 'Pick a node or type its name or IP address in the Node box.' 'No node' 'Warning'; return }
    $credential = Get-TsCredential $Target
    if ($credential -is [bool]) { return }
    $shell = [PowerShell]::Create()
    $null = $shell.AddScript($WorkerScript.ToString()).AddArgument($Target).AddArgument($credential).AddArgument($ScriptText).AddArgument($Arguments)
    $script:Job = [pscustomobject]@{ Kind = $Kind; Target = $Target; Context = $Context; Shell = $shell; Handle = $shell.BeginInvoke(); Started = Get-Date }
    if ($Kind -eq 'Snapshot') {
        $script:AutoReady = $true
        if ($ui.chkAuto.IsChecked) { $AutoTimer.Stop(); $AutoTimer.Start() }
    }
    Set-TsBusy $true
    Set-TsStatus "Contacting $Target..."
    $JobTimer.Start()
}
function Start-TsSnapshot { Start-TsJob 'Snapshot' (Get-TsTarget) $SnapshotScript $null '' }

function Set-TsWindowColors($Verdict) {
    $colors = Get-ALFWindowColors $Verdict
    $window.Background = $Brush.ConvertFromString($colors.Window)
    if ($colors.Tabs) { $ui.tabs.Background = $Brush.ConvertFromString($colors.Tabs) }
    else { $ui.tabs.ClearValue([Windows.Controls.Control]::BackgroundProperty) }
}

function Set-TsVerdictColors([string]$Back, [string]$Text) {
    $foreground = $Brush.ConvertFromString($Text)
    $ui.borderVerdict.Background = $Brush.ConvertFromString($Back)
    $ui.txtVerdict.Foreground = $foreground
    $ui.txtReason.Foreground = $foreground
    $ui.txtAdvice.Foreground = $foreground
}

#Every new verdict starts at its heading, even if a longer earlier message was scrolled down.
function Set-TsVerdictText([string]$State, [string]$Reason, [string]$Advice) {
    $ui.txtVerdict.Text = $State
    $ui.txtReason.Text = $Reason
    $ui.txtAdvice.Text = $Advice
    $ui.scrollVerdict.ScrollToTop()
}

function Show-TsSnapshot($Snapshot, [string]$Target) {
    $previous = if ($script:LastTarget -eq $Target) { $script:LastSnapshot } else { $null }
    $verdict = Get-ALFDeploymentVerdict $Snapshot $previous
    $script:LastSnapshot = $Snapshot
    $script:LastTarget = $Target
    $script:LastVerdict = $verdict
    Set-TsWindowColors $verdict
    Set-TsVerdictColors $verdict.Color $verdict.TextColor
    Set-TsVerdictText $verdict.State $verdict.Reason $verdict.Advice
    $ui.txtSummary.Text = Format-ALFSnapshotSummary $Snapshot
    $ui.lstFiles.Items.Clear()
    foreach ($file in @($Snapshot.Files | Where-Object { $_ })) { $ui.lstFiles.Items.Add($file) | Out-Null }
    if ($Snapshot.Tail) {
        $ui.txtTailTitle.Text = "End of $($Snapshot.TailFile) (last 60 lines)"
        $ui.txtTail.Text = "$($Snapshot.Tail)"
        $ui.txtTail.ScrollToEnd()
    }
    else {
        $ui.txtTailTitle.Text = 'End of the newest deployment log'
        $ui.txtTail.Text = ''
    }
    $next = if ($ui.chkAuto.IsChecked) { ' Next check in 60 seconds.' } else { '' }
    Set-TsStatus "Checked $Target ($($Snapshot.Computer)): $($verdict.State).$next"
}

function Complete-TsJob($Job, $Result) {
    if (-not $Result -or -not $Result.Ok) {
        $message = if ($Result -and $Result.Error) { "$($Result.Error)" } else { 'The node did not return anything.' }
        $hint = Get-ALFRemotingHint $message $LocalAdmin $DomainName
        $text = "Could not reach $($Job.Target):`r`n$message`r`n`r`nWhat to try: $hint"
        if ($Job.Kind -eq 'Snapshot') {
            Set-TsWindowColors $null
            Set-TsVerdictColors '#605E5C' '#FFFFFF'
            Set-TsVerdictText 'Could not connect' $message $hint
            $ui.txtSummary.Text = $text
        }
        elseif ($Job.Kind -eq 'Tail') { $ui.txtTail.Text = $text }
        else { $ui.txtCheckOutput.Text = $text }
        Set-TsStatus "Could not reach $($Job.Target). $hint"
        return
    }
    $output = (@($Result.Data) | ForEach-Object { "$_" }) -join "`r`n"
    if ($Job.Kind -eq 'Snapshot') {
        try { $snapshot = "$(@($Result.Data)[-1])" | ConvertFrom-Json -ErrorAction Stop }
        catch { Set-TsStatus "The answer from $($Job.Target) could not be read: $($_.Exception.Message)"; return }
        Show-TsSnapshot $snapshot $Job.Target
    }
    elseif ($Job.Kind -eq 'Tail') {
        $ui.txtTailTitle.Text = "End of $($Job.Context) on $($Job.Target) (last 200 lines)"
        $ui.txtTail.Text = $output
        $ui.txtTail.ScrollToEnd()
        Set-TsStatus "Read the end of $($Job.Context)."
    }
    else {
        $ui.txtCheckOutput.Text = if ($output.Trim()) { $output } else { '(The check returned no output.)' }
        Set-TsStatus "Ran '$($Job.Context)' on $($Job.Target)."
    }
}

function Set-TsTrustedHosts {
    $wanted = [Collections.Generic.List[string]]::new()
    foreach ($node in $Nodes) { $wanted.Add($node.Name); if ($node.IP) { $wanted.Add($node.IP) } }
    $target = Get-TsTarget
    if ($target) { $wanted.Add($target) }
    if (-not $wanted.Count) { Show-TsMessage 'Type a node name or IP address in the Node box first.' 'Trust nodes'; return }
    try { $current = "$((Get-Item -Path 'WSMan:\localhost\Client\TrustedHosts' -ErrorAction Stop).Value)" }
    catch {
        Show-TsMessage "The TrustedHosts list could not be read. The Windows Remote Management (WinRM) service must be running on this admin station.`r`n`r`n$($_.Exception.Message)" 'Trust nodes' 'Warning'
        return
    }
    $new = Get-ALFTrustedHostsValue $current $wanted.ToArray()
    if ($new -eq $current) { Set-TsStatus 'The nodes are already in the TrustedHosts list of this admin station.'; return }
    $question = "Add the lab nodes to this admin station's WinRM TrustedHosts list? This lets it sign in to them with the node's local administrator, by name or IP address. Only this computer is changed.`r`n`r`nNew list:`r`n$new"
    if ([Windows.MessageBox]::Show($window, $question, 'Trust nodes', 'YesNo', 'Question') -ne 'Yes') { return }
    try {
        Set-Item -Path 'WSMan:\localhost\Client\TrustedHosts' -Value $new -Force -ErrorAction Stop
        Set-TsStatus "TrustedHosts is now: $new"
    }
    catch { Show-TsMessage "TrustedHosts was not changed: $($_.Exception.Message)" 'Trust nodes' 'Warning' }
}

$JobTimer = New-Object Windows.Threading.DispatcherTimer
$JobTimer.Interval = [TimeSpan]::FromMilliseconds(250)
$JobTimer.Add_Tick({
        $job = $script:Job
        if (-not $job) { $JobTimer.Stop(); return }
        if (-not $job.Handle.IsCompleted) {
            $seconds = [int]((Get-Date) - $job.Started).TotalSeconds
            $ui.txtStatus.Text = "Waiting for $($job.Target)... $seconds s (a node that is restarting can take a minute to answer)"
            return
        }
        $JobTimer.Stop()
        $script:Job = $null
        $result = $null
        try { $result = @($job.Shell.EndInvoke($job.Handle)) | Select-Object -Last 1 }
        catch { $result = [pscustomobject]@{ Ok = $false; Data = $null; Error = $_.Exception.Message } }
        finally { $job.Shell.Dispose() }
        Set-TsBusy $false
        Complete-TsJob $job $result
    })
$AutoTimer = New-Object Windows.Threading.DispatcherTimer
$AutoTimer.Interval = [TimeSpan]::FromSeconds(60)
$AutoTimer.Add_Tick({ if (-not $script:Job -and $script:AutoReady) { Start-TsSnapshot } })

$ui.btnConnect.Add_Click({ Start-TsSnapshot })
$ui.btnRefresh.Add_Click({ Start-TsSnapshot })
$ui.pwd.Add_KeyDown({ param($sender, $e) if ($e.Key -eq 'Return') { Start-TsSnapshot } })
$ui.btnTrust.Add_Click({ Set-TsTrustedHosts })
$ui.chkAuto.Add_Checked({
        $AutoTimer.Start()
        if ($script:AutoReady) { Set-TsStatus 'Checking every 60 seconds while this window is open.' }
        else { Set-TsStatus 'Checks every 60 seconds start after you click "Connect and check".' }
    })
$ui.chkAuto.Add_Unchecked({ $AutoTimer.Stop(); Set-TsStatus 'Automatic checks are off.' })
# The XAML turns the box on before these handlers exist, so start its timer here.
if ($ui.chkAuto.IsChecked) { $AutoTimer.Start() }
$ui.btnShowFile.Add_Click({
        $file = $ui.lstFiles.SelectedItem
        if (-not $file -or -not $script:LastSnapshot) { Show-TsMessage 'Check a node first, then select a file in the list.' 'No file selected'; return }
        $root = if ($script:LastSnapshot.LogRoot) { "$($script:LastSnapshot.LogRoot)" } else { 'C:\CloudDeployment\Logs' }
        Start-TsJob 'Tail' $script:LastTarget $TailScript @("$root\$($file.Name)", 200) "$($file.Name)"
    })
$ui.btnOpenLogs.Add_Click({
        $target = if ($script:LastTarget) { $script:LastTarget } else { Get-TsTarget }
        if (-not $target) { Show-TsMessage 'Pick a node first.' 'Open log folder'; return }
        $share = "\\$target\C`$\CloudDeployment\Logs"
        $name = Get-TsNodeName $target
        if (-not $name) { $name = 'NODE' }
        $account = if ($LocalAdmin) { $LocalAdmin } else { 'localadmin' }
        try {
            Start-Process explorer.exe -ArgumentList "`"$share`"" -ErrorAction Stop
            Set-TsStatus "Opened $share. If Windows asks you to sign in, use $name\$account."
        }
        catch { Show-TsMessage "Could not open ${share}: $($_.Exception.Message)" 'Open log folder' 'Warning' }
    })
$ui.btnSaveReport.Add_Click({
        if (-not $script:LastSnapshot) { Show-TsMessage 'Check a node first.' 'Nothing to save'; return }
        $safe = $script:LastTarget -replace '[^A-Za-z0-9.-]', '_'
        $path = Join-Path $Here ('DeploymentReport-{0}-{1}.txt' -f $safe, (Get-Date -Format 'yyyyMMdd-HHmmss'))
        try {
            [IO.File]::WriteAllText($path, (Format-ALFSnapshotReport $script:LastSnapshot $script:LastVerdict $script:LastTarget))
            Set-TsStatus "Saved $path"
            Start-Process notepad.exe -ArgumentList "`"$path`""
        }
        catch { Show-TsMessage "The report was not saved: $($_.Exception.Message)" 'Save report' 'Warning' }
    })
$ui.lstChecks.Add_SelectionChanged({
        $check = $ui.lstChecks.SelectedItem
        if (-not $check) { return }
        $start = if ($check.Core) { ' (a good place to start)' } else { '' }
        $ui.txtCheckInfo.Text = "$($check.Category): $($check.Name)$start`r`n`r`nWhy: $($check.Why)`r`n`r`nWhen: $($check.When)`r`n`r`nLook for: $($check.LookFor)`r`n`r`nCommand:`r`n$($check.Command)"
    })
$ui.btnRunCheck.Add_Click({
        $check = $ui.lstChecks.SelectedItem
        if (-not $check) { Show-TsMessage 'Select a check first.' 'Guided checks'; return }
        if (-not (Test-ALFReadOnlyCommand $check.Command)) { Show-TsMessage 'This check could change the node or wait for input, so it is not run from here. Use Copy command and run it on the node yourself.' 'Guided checks' 'Warning'; return }
        $ui.txtCheckOutput.Text = "Running '$($check.Name)'..."
        Start-TsJob 'Check' (Get-TsTarget) $CheckScript @($check.Command) "$($check.Name)"
    })
$ui.btnCopyCommand.Add_Click({
        $check = $ui.lstChecks.SelectedItem
        if (-not $check) { Show-TsMessage 'Select a check first.' 'Guided checks'; return }
        [Windows.Clipboard]::SetText("$($check.Command)")
        Set-TsStatus "Copied the command for '$($check.Name)'."
    })
$ui.btnOpenScript.Add_Click({
        if (Test-Path -LiteralPath $CatalogPath -PathType Leaf) { Start-Process notepad.exe -ArgumentList "`"$CatalogPath`"" }
        else { Show-TsMessage 'AzureLocal-DeploymentTroubleshooter.ps1 is not in this folder. Run step 8 (Copy scripts) again in the Host Console.' 'Open source script' 'Warning' }
    })
$window.Add_Closing({
        $AutoTimer.Stop()
        $JobTimer.Stop()
        if ($script:Job) { try { $script:Job.Shell.BeginStop($null, $null) | Out-Null } catch { } }
    })

$work = [Windows.SystemParameters]::WorkArea
$window.Width = [Math]::Min($window.Width, $work.Width)
$window.Height = [Math]::Min($window.Height, $work.Height)
Set-TsStatus 'Pick the seed node (usually node 1), enter the password and click "Connect and check"; after that it checks again every 60 seconds. First time on this admin station: click "Trust nodes..." once.'
$window.ShowDialog() | Out-Null
