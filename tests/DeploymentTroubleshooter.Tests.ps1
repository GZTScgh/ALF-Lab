# Run in an approved STA PowerShell session. Pure functions, the real check catalog, a local read-only snapshot and the window layout; nothing connects to a node.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
$script:Passed = 0
function Assert($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
    $script:Passed++
}
$root = Split-Path $PSScriptRoot -Parent
$path = Join-Path $root 'ALFDeploymentTroubleshooter.ps1'
$tokens = $null; $parseErrors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count) { throw ($parseErrors.Message -join '; ') }
$source = [IO.File]::ReadAllText($path)
foreach ($definition in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -like '*-ALF*' }, $false)) {
    . ([scriptblock]::Create($definition.Extent.Text))
}
function Get-Assigned([string]$Name) {
    $assign = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq $Name }, $false)[0]
    return $assign.Right.Expression.Value
}
$ALFVersion = Get-Assigned '$ALFVersion'
$SnapshotScript = Get-Assigned '$SnapshotScript'
$TailScript = Get-Assigned '$TailScript'
$CheckScript = Get-Assigned '$CheckScript'

# Version stamp, encoding and plan placeholders
$guestVersion = [regex]::Match([IO.File]::ReadAllText((Join-Path $root 'ALFGuestConsole.ps1')), "\`$ALFVersion = '([^']+)'").Groups[1].Value
Assert ($guestVersion -and $ALFVersion -eq $guestVersion -and $source.StartsWith("# Version: ALF Lab Builder $guestVersion`r`n")) 'The troubleshooter carries the same version stamp as the guest consoles.'
$bytes = [IO.File]::ReadAllBytes($path)
Assert (-not ($bytes | Where-Object { $_ -gt 127 }) -and $bytes[0] -ne 0xEF) 'The troubleshooter is plain ASCII without a BOM so Windows PowerShell 5.1 reads it the same everywhere.'
Assert (-not [regex]::IsMatch($source, '(?<!\r)\n') -and -not $source.Contains("`r`r`n")) 'The troubleshooter uses CRLF line endings only.'
$placeholders = @([regex]::Matches($source, '\{\{([^}]*)\}\}') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
$planKeys = @((Get-Content -Raw -LiteralPath (Join-Path $root 'LabValues.example.json') | ConvertFrom-Json).Values | ForEach-Object { $_.Key })
Assert ((Compare-Object $placeholders @('DomainNetbios', 'LocalAdminName', 'NodeCount', 'NodeIPEnd', 'NodeIPStart', 'NodeName1', 'NodeName2')) -eq $null) 'Roll out fills exactly the node names, count, IP range, local admin and domain.'
Assert (@($placeholders | Where-Object { $planKeys -notcontains $_ }).Count -eq 0) 'Every placeholder is a Planning Console key, so Roll out replaces it.'
foreach ($word in 'Restart-Service', 'Set-Service', 'Stop-Service', 'Start-ScheduledTask', 'Restart-Computer', 'Stop-Computer') {
    Assert (-not $source.Contains($word)) "The troubleshooter never contains $word."
}
Assert ([regex]::Matches($source, 'Set-Item ').Count -eq 1 -and $source.Contains("Set-Item -Path 'WSMan:\localhost\Client\TrustedHosts'") -and $source.IndexOf("'YesNo'") -lt $source.IndexOf("Set-Item -Path 'WSMan:")) 'The only local change is TrustedHosts, after a Yes/No question.'
Assert (-not $source.Contains('Start-Service') -and -not $source.Contains('Enable-PSRemoting')) 'WinRM is never started or configured by the troubleshooter.'

# Nodes and IP addresses from the plan
$nodes = @(Get-ALFTroubleshooterNodes @('AzL2103Node1', 'AzL2103Node2') '2' '192.168.44.51' '192.168.44.59')
Assert ($nodes.Count -eq 2 -and $nodes[0].Label -eq 'AzL2103Node1 - 192.168.44.51' -and $nodes[1].IP -eq '192.168.44.52') 'Planned nodes get the IP addresses script 11 gives them, in order.'
$three = @(Get-ALFTroubleshooterNodes @('AzL2103Node1', 'AzL2103Node2') '3' '192.168.44.51' '192.168.44.59')
Assert ($three.Count -eq 3 -and $three[2].Name -eq 'AzL2103Node3' -and $three[2].IP -eq '192.168.44.53') 'A third node is named and addressed like the Host Console does.'
$short = @(Get-ALFTroubleshooterNodes @('AzL2103Node1', 'AzL2103Node2') '3' '192.168.44.51' '192.168.44.52')
Assert ($short[2].IP -eq '' -and $short[2].Label -eq 'AzL2103Node3') 'A node outside the planned IP range has no address instead of a wrong one.'
$badStart = @(Get-ALFTroubleshooterNodes @('AzL2103Node1', 'AzL2103Node2') 'x' 'not-an-ip' '')
Assert ($badStart.Count -eq 2 -and -not ($badStart | Where-Object { $_.IP })) 'An unreadable count or start address falls back to the planned names without addresses.'
Assert (@(Get-ALFTroubleshooterNodes @('{{NodeName1}}', '{{NodeName2}}') '{{NodeCount}}' '{{NodeIPStart}}' '{{NodeIPEnd}}').Count -eq 0) 'A file that was not rolled out offers no made-up nodes.'

# Target, user name and TrustedHosts
Assert ((Get-ALFTroubleshooterTarget 'AzL2103Node1 - 192.168.44.51' $nodes) -eq 'AzL2103Node1' -and (Get-ALFTroubleshooterTarget 'AzL2103Node1 - 192.168.44.51' $nodes 'IP') -eq '192.168.44.51') 'A picked node connects by name by default, or by IP address.'
Assert ((Get-ALFTroubleshooterTarget 'azl2103node2' $nodes 'IP') -eq '192.168.44.52' -and (Get-ALFTroubleshooterTarget '192.168.44.52' $nodes 'Name') -eq 'AzL2103Node2') 'A typed planned name or IP is matched without regard to case.'
Assert ((Get-ALFTroubleshooterTarget 'Other - 10.0.0.5' $nodes 'IP') -eq '10.0.0.5' -and (Get-ALFTroubleshooterTarget 'Other - 10.0.0.5' $nodes) -eq 'Other' -and (Get-ALFTroubleshooterTarget ' server9 ' $nodes 'IP') -eq 'server9' -and (Get-ALFTroubleshooterTarget '  ' $nodes) -eq '') 'Unplanned and empty node text is used as typed.'
Assert ((Get-ALFRemoteUserName 'Loc2admin' 'AzL2103Node1') -eq 'AzL2103Node1\Loc2admin' -and (Get-ALFRemoteUserName '.\Loc2admin' 'AzL2103Node1') -eq 'AzL2103Node1\Loc2admin') 'A local admin name is sent as NODE\user, which remoting accepts.'
Assert ((Get-ALFRemoteUserName 'CONTOSOLAB\Loc2admin' 'AzL2103Node1') -eq 'CONTOSOLAB\Loc2admin' -and (Get-ALFRemoteUserName 'admin@contoso.com' 'AzL2103Node1') -eq 'admin@contoso.com' -and (Get-ALFRemoteUserName 'Loc2admin' '') -eq 'Loc2admin' -and (Get-ALFRemoteUserName '' 'AzL2103Node1') -eq '') 'Domain and UPN names are kept as typed.'
Assert ((Get-ALFTrustedHostsValue '' @('AzL2103Node1', '192.168.44.51')) -eq 'AzL2103Node1,192.168.44.51') 'An empty TrustedHosts list gets the nodes.'
Assert ((Get-ALFTrustedHostsValue 'server1, 192.168.44.51' @('192.168.44.51', 'azl2103node1', 'AZL2103NODE1')) -eq 'server1,192.168.44.51,azl2103node1') 'Existing entries are kept and nothing is added twice.'
Assert ((Get-ALFTrustedHostsValue '*' @('192.168.44.51')) -eq '*' -and (Get-ALFTrustedHostsValue 'server1' @('*')) -eq '*') 'A "*" list stays "*".'

# Remoting hints
Assert ((Get-ALFRemotingHint 'The WinRM client cannot process the request... add the destination computer to the TrustedHosts configuration setting' 'Loc2admin' 'CONTOSOLAB') -match 'Trust nodes') 'A TrustedHosts error points to the Trust nodes button.'
$denied = Get-ALFRemotingHint 'Access is denied.' 'Loc2admin' 'CONTOSOLAB'
Assert ($denied.Contains('NODE\Loc2admin') -and $denied.Contains('CONTOSOLAB\Loc2admin') -and $denied -match 'LocalAccountTokenFilterPolicy') 'Access denied names the accounts to use.'
Assert ((Get-ALFRemotingHint 'The user name or password is incorrect.' 'Loc2admin' 'CONTOSOLAB') -match 'Planning Console') 'A wrong password points to the planned local admin password.'
Assert ((Get-ALFRemotingHint 'WinRM cannot complete the operation.' 'Loc2admin' 'CONTOSOLAB') -match '5985') 'An unreachable node explains restarts and the WinRM port.'
Assert ((Get-ALFRemotingHint 'Kerberos authentication failed' 'Loc2admin' 'CONTOSOLAB') -match 'IP address') 'A name-based sign-in failure suggests connecting by IP.'
Assert ((Get-ALFRemotingHint 'Something else' 'Loc2admin' 'CONTOSOLAB') -match 'Test-WSMan') 'Any other error suggests Test-WSMan.'

# Progressing or stalled
function New-Snap([double]$Age, [string]$Task = 'Ready', [string]$Computer = 'AZL2103NODE1', [long]$Ticks = 100, [long]$Length = 1000, $Uptime = 600) {
    [pscustomobject]@{ Computer = $Computer; LogsFound = $true; AgeMinutes = $Age; TaskState = $Task; LatestWriteTicks = $Ticks; TotalLength = $Length; UptimeMinutes = $Uptime }
}
$v = Get-ALFDeploymentVerdict $null $null
Assert ($v.State -eq 'Unknown' -and $v.Advice -match 'Connect and check') 'Without information the verdict is Unknown and says how to start.'
$v = Get-ALFDeploymentVerdict ([pscustomobject]@{ Computer = 'AZL2103NODE2'; LogsFound = $false; UptimeMinutes = 600 }) $null
Assert ($v.State -eq 'Not started on this node' -and $v.Reason.Contains('AZL2103NODE2') -and $v.Advice -match 'seed node') 'A node without deployment logs points to the seed node.'
$v = Get-ALFDeploymentVerdict (New-Snap 5) $null
Assert ($v.State -eq 'Progressing' -and $v.Color -eq '#90EE90' -and $v.TextColor -eq '#0B3D0B' -and $v.AgeMinutes -eq 5) 'Logs written in the last 10 minutes mean Progressing (light green with dark text).'
$v = Get-ALFDeploymentVerdict (New-Snap 45 -Ticks 200) (New-Snap 50 -Ticks 100)
Assert ($v.State -eq 'Progressing' -and $v.Reason -match 'changed since the last check') 'Logs that changed since the last check mean Progressing.'
$v = Get-ALFDeploymentVerdict (New-Snap 45 -Length 2000) (New-Snap 45)
Assert ($v.State -eq 'Progressing') 'Logs that grew since the last check mean Progressing.'
$v = Get-ALFDeploymentVerdict (New-Snap 45 -Ticks 200) (New-Snap 45 -Computer 'AZL2103NODE2')
Assert ($v.State -eq 'Possibly stalled') 'A check of another node is not compared.'
$v = Get-ALFDeploymentVerdict (New-Snap 20) $null
Assert ($v.State -eq 'Quiet - keep watching' -and $v.Color -eq '#8A6100' -and $v.TextColor -eq '#FFFFFF') 'Up to 30 quiet minutes means keep watching (amber with white text).'
$v = Get-ALFDeploymentVerdict (New-Snap 80 'Running') $null
Assert ($v.State -eq 'Quiet - keep watching') 'Up to 90 quiet minutes is still Quiet while the deployment task runs.'
$v = Get-ALFDeploymentVerdict (New-Snap 95 'Running') $null
Assert ($v.State -eq 'Possibly stalled' -and $v.Color -eq '#A4262C' -and $v.Advice -match 'Azure portal') 'Over 90 quiet minutes means Possibly stalled (red), checked in the portal first.'
$v = Get-ALFDeploymentVerdict (New-Snap 45) (New-Snap 45)
Assert ($v.State -eq 'Possibly stalled') 'Unchanged logs after 30 minutes without the task running mean Possibly stalled.'
$v = Get-ALFDeploymentVerdict (New-Snap 45 -Uptime 5) $null
Assert ($v.Reason -match 'restarted 5 minutes ago') 'A recent node restart is mentioned.'
$v = Get-ALFDeploymentVerdict (New-Snap 5 -Uptime $null) $null
Assert ($v.Reason -notmatch 'restarted') 'An unknown uptime adds no restart note.'
Assert ((Get-ALFWindowColors $v).Window -eq '#F3F3F3' -and -not (Get-ALFWindowColors $v).Tabs -and (Get-ALFWindowColors $null).Window -eq '#F3F3F3') 'The window keeps its normal colors until the deployment has completed.'

# A finished deployment: the end of the newest CloudDeployment log reports Success
$doneLines = @(
    "Action: Status of 'FullCloudDeployment' is 'Success'.",
    "Task: Status of action 'CustomAction' of role 'Cloud' is 'Success'.",
    "Step: Status of step '0 - Deploy Azure Stack HCI' is 'Success'.",
    "Action plan execution completed for action plan 'CloudDeployment'.",
    "Action: Action plan 'CloudDeployment' completed.")
function New-DoneSnap([double]$Age, [string[]]$Markers, [string]$Tail = '', $Uptime = 600) {
    $snap = New-Snap $Age -Uptime $Uptime
    $snap | Add-Member -NotePropertyName Markers -NotePropertyValue $Markers
    $snap | Add-Member -NotePropertyName Tail -NotePropertyValue $Tail
    $snap
}
$done = New-DoneSnap 300 $doneLines -Uptime 5
$v = Get-ALFDeploymentVerdict $done $done
Assert ($v.State -eq 'Deployment completed' -and $v.Color -eq '#107C10' -and $v.TextColor -eq '#FFFFFF' -and $v.Completed -and $v.Advice -match 'Azure portal' -and $v.Reason -notmatch 'restarted') 'A log that ends with the deployment reporting Success means Deployment completed (dark green with white text), however long the logs have been quiet.'
$colors = Get-ALFWindowColors $v
Assert ($colors.Window -eq '#6BBF59' -and $colors.Tabs -eq '#DFF6DD') 'A completed deployment turns the window green.'
Assert ((Get-ALFDeploymentVerdict (New-DoneSnap 300 @() ("Starting`r`n" + ($doneLines -join "`r`n"))) $null).State -eq 'Deployment completed') 'Without markers the end of the log is read instead.'
Assert ((Get-ALFDeploymentVerdict (New-DoneSnap 2 $doneLines) $null).State -eq 'Deployment completed') 'Success wins over Progressing while the last lines are still fresh.'
Assert ((Format-ALFSnapshotSummary $done).Contains("Deployment result in the log: Succeeded (Action: Action plan 'CloudDeployment' completed.)") -and -not (Format-ALFSnapshotSummary (New-Snap 95)).Contains('Deployment result')) 'The summary and the report quote the success line.'
$notDone = @(
    @("Action: Action plan 'CloudDeployment' completed."),
    @("Action: Status of 'FullCloudDeployment' is 'Error'.", "Action: Action plan 'CloudDeployment' completed."),
    @("Action: Status of 'FullCloudDeployment' is 'Success'.", "Action: Status of 'FullCloudDeployment' is 'Error'.", "Action: Action plan 'CloudDeployment' completed."),
    @("Action: Status of 'FullCloudDeployment' is 'Success'.", "Action plan execution completed for action plan 'CloudDeployment'."),
    @("Action: Status of 'FullCloudDeployment' is 'Success'.", "Action: Action plan 'CloudDeployment' completed with errors."),
    @("Action: Status of 'FullCloudDeployment' is 'Success'.", "Action: Action plan 'CloudDeploymentValidation' completed."),
    ($doneLines + "Step: Status of step '1 - Update' is 'InProgress'."),
    ($doneLines + "Action: Action plan 'AddNode' started."))
foreach ($markers in $notDone) {
    $v = Get-ALFDeploymentVerdict (New-DoneSnap 95 $markers) $null
    Assert ($v.State -eq 'Possibly stalled' -and -not $v.Completed -and -not (Get-ALFDeploymentOutcome (New-DoneSnap 95 $markers)).Succeeded) "Not a completed deployment: $($markers -join ' | ')"
}
$noLogs = [pscustomobject]@{ Computer = 'AZL2103NODE2'; LogsFound = $false; Markers = $doneLines }
Assert (-not (Get-ALFDeploymentOutcome $noLogs).Succeeded -and -not (Get-ALFDeploymentOutcome $null).Succeeded) 'Without deployment logs there is no result.'

# Guided checks from the real script and the read-only guard
$checks = @(Get-ALFTroubleshooterCatalog (Join-Path $root 'AzureLocal-DeploymentTroubleshooter.ps1'))
Assert ($checks.Count -eq 18 -and -not ($checks | Where-Object { -not $_.Name -or -not $_.Command -or -not $_.Category })) 'All 18 checks of AzureLocal-DeploymentTroubleshooter.ps1 are read with a name, category and command.'
Assert (@($checks | Where-Object Core).Count -eq 10 -and -not ($checks | Where-Object { $_.Core -ne $_.Label.EndsWith(' *') })) 'Core checks are marked with a star.'
Assert (-not ($checks | Where-Object { -not (Test-ALFReadOnlyCommand $_.Command) })) 'Every bundled check only reads, so all of them can run on a node.'
$time = @($checks | Where-Object Name -eq 'Time synchronization (w32tm)')
Assert ($time.Count -eq 1 -and $time[0].Category -eq 'Node context' -and -not $time[0].Core) 'The w32tm time check is an optional Node context check.'
foreach ($w32tm in 'w32tm /query /source', 'w32tm /query /status /verbose', 'w32tm /query /peers', 'w32tm /monitor', 'w32tm /monitor /computers:', 'w32tm /stripchart') {
    Assert ($time[0].Command.Contains($w32tm)) "The time check runs $w32tm."
}
Assert ($time[0].Command -notmatch '(?i)w32tm\s+/(resync|config|register|unregister)' -and $time[0].LookFor.Contains('w32tm /resync')) 'The time check never changes the clock; it only tells the user how to resync.'
foreach ($command in 'Restart-Service LCMController', "Set-Item WSMan:\localhost\Client\TrustedHosts -Value '*'", 'Start-Service WinRM', 'Start-ScheduledTask -TaskName LCMAzureStackDeploy', 'Get-Content C:\x.log -Tail 5 -Wait', 'Read-Host "Continue"', 'Get-Process | Out-GridView', 'Invoke-WebRequest https://contoso.com', 'remove-item C:\x', '', '   ') {
    Assert (-not (Test-ALFReadOnlyCommand $command)) "The guard refuses: $command"
}
foreach ($command in 'Get-Service LCMController', 'Get-ChildItem C:\CloudDeployment\Logs -Recurse -File', 'Get-ScheduledTask -TaskName LCMAzureStackDeploy', 'Start-Sleep -Seconds 30; Get-Item C:\MASLogs') {
    Assert (Test-ALFReadOnlyCommand $command) "The guard allows: $command"
}
foreach ($payload in $SnapshotScript, $TailScript, $CheckScript) {
    Assert ((Test-ALFReadOnlyCommand $payload) -and $payload -notmatch '(?i)\bStart-Process\b') 'Everything sent to a node passes the read-only guard.'
}

# The snapshot runs locally, read-only, and its JSON feeds the verdict and the report
$json = & ([scriptblock]::Create($SnapshotScript))
$snapshot = "$json" | ConvertFrom-Json
Assert ($snapshot.Computer -eq $env:COMPUTERNAME -and $snapshot.LogRoot -eq 'C:\CloudDeployment\Logs' -and $snapshot.NodeTime -match '^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d$' -and $null -ne $snapshot.LogsFound) 'The node snapshot returns one JSON object with the node clock and the log folder.'
$verdict = Get-ALFDeploymentVerdict $snapshot $null
Assert ($verdict.State -in 'Not started on this node', 'Progressing', 'Quiet - keep watching', 'Possibly stalled', 'Deployment completed') 'A real snapshot gives a verdict.'
$fakeRoot = Join-Path ([IO.Path]::GetTempPath()) ("ALFTsLogs-" + [guid]::NewGuid().ToString('N'))
try {
    New-Item -ItemType Directory -Path $fakeRoot | Out-Null
    $logLines = @(1..150 | ForEach-Object { "Task: Status of step '$_' is 'InProgress'." }) + $doneLines + @(1..80 | ForEach-Object { "Writing summary line $_" })
    [IO.File]::WriteAllLines((Join-Path $fakeRoot 'CloudDeployment.2026-12-03.12-25-13.0.log'), [string[]]$logLines)
    $fakeJson = & ([scriptblock]::Create($SnapshotScript.Replace("'C:\CloudDeployment\Logs'", "'$fakeRoot'")))
    $fake = "$fakeJson" | ConvertFrom-Json
    Assert ($fake.LogsFound -and @($fake.Tail -split "`r`n").Count -eq 60 -and $fake.Tail -notmatch 'FullCloudDeployment' -and @($fake.Markers).Count -eq 30 -and @($fake.Markers)[-1] -eq $doneLines[-1]) 'The node snapshot keeps the last 60 lines and the last 30 status lines of the newest CloudDeployment log.'
    Assert ((Get-ALFDeploymentVerdict $fake $null).State -eq 'Deployment completed') 'A success that already scrolled out of the last 60 lines is still recognized.'
}
finally { Remove-Item -LiteralPath $fakeRoot -Recurse -Force -ErrorAction SilentlyContinue }
$summary = Format-ALFSnapshotSummary $snapshot
Assert ($summary.Contains("Node: $env:COMPUTERNAME") -and $summary -match 'LCMController service:' -and (Format-ALFSnapshotSummary $null) -eq 'No information yet.') 'The summary describes the node, its logs and the orchestrator.'
$report = Format-ALFSnapshotReport ([pscustomobject]@{ Computer = 'AZL2103NODE1'; LogsFound = $true; FileCount = 3; TotalLength = 2MB; LatestWrite = '2025-01-01 10:00:00'; AgeMinutes = 2; PartOfDomain = $false; LcmService = 'Running'; TaskState = 'Running'; Files = @([pscustomobject]@{ When = '2025-01-01 10:00:00'; SizeKB = 12.5; Name = 'CloudDeployment_1.log' }); TailFile = 'C:\CloudDeployment\Logs\CloudDeployment_1.log'; Tail = 'Step 5 started'; StampInfo = @('DeploymentId = 1') }) (New-Snap 2 | ForEach-Object { Get-ALFDeploymentVerdict $_ $null }) '192.168.44.51'
Assert ($report.StartsWith("ALF Lab Builder $ALFVersion - Azure Local deployment report") -and $report.Contains('Target: 192.168.44.51') -and $report.Contains('Verdict: Progressing') -and $report.Contains('not joined yet (workgroup)') -and $report.Contains('CloudDeployment_1.log') -and $report.Contains('Step 5 started') -and $report.Contains('DeploymentId = 1')) 'The saved report holds the verdict, summary, newest files, stamp information and the end of the log.'

# Where are the logs?
$guide = Get-ALFLogGuide $nodes 'Loc2admin'
Assert ($guide.Contains('AzL2103Node1 - 192.168.44.51') -and $guide.Contains('as Loc2admin') -and $guide -notmatch '\[SEED\]|\[ADMIN\]') 'The log guide names the seed node and the local admin from the plan.'
foreach ($location in 'C:\CloudDeployment\Logs', 'C:\MASLogs', 'C:\ProgramData\GuestConfig\extension_logs', 'C:\ProgramData\AzureConnectedMachineAgent\Log', 'C:\Windows\Cluster\Reports', 'Deployments page', 'w32tm /monitor', 'Time synchronization (w32tm)', 'HOW A FINISHED DEPLOYMENT LOOKS', "Action plan 'CloudDeployment' completed.", 'Deployment completed') {
    Assert ($guide.Contains($location)) "The log guide explains $location."
}
$blank = Get-ALFLogGuide @() '{{LocalAdminName}}'
Assert ($blank.Contains('(in this lab: node 1)') -and $blank.Contains('as the local administrator')) 'Without plan values the guide stays generic.'

# Window: every control the code uses exists and the connection bar fits
$xamlAssign = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '[xml]$Xaml' }, $false)[0]
[xml]$xaml = $xamlAssign.Right.Expression.Value
$window = [Windows.Markup.XamlReader]::Load([Xml.XmlNodeReader]::new($xaml))
$named = @($xaml.SelectNodes('//*[@Name]') | ForEach-Object { $_.Name })
$used = @([regex]::Matches($source, '\$ui\.([A-Za-z0-9]+)') | ForEach-Object { $_.Groups[1].Value }) + @('btnConnect', 'btnRefresh', 'btnShowFile', 'btnRunCheck', 'btnTrust') | Sort-Object -Unique
$missing = @($used | Where-Object { $named -notcontains $_ -or -not $window.FindName($_) })
Assert ($missing.Count -eq 0) "Every control the code uses is in the window. Missing: $($missing -join ', ')"
Assert ($window.FindName('cmbNode').Width -ge 280 -and $window.Width -ge 1080) 'The node box is wide enough for a planned name and IP address.'
Assert ($window.FindName('cmbConnectBy').SelectedItem.Content -eq 'Name' -and $window.FindName('chkAuto').IsChecked -eq $true) 'The window connects by name and checks every 60 seconds by default.'
Assert ($source.Contains('$AutoTimer.Add_Tick({ if (-not $script:Job -and $script:AutoReady) { Start-TsSnapshot } })') -and $source.Contains('if ($ui.chkAuto.IsChecked) { $AutoTimer.Start() }')) 'Automatic checks start with the window but wait for a first Connect and check, so they never ask for a password on their own.'
$window.Left = -3000; $window.Top = 0; $window.ShowActivated = $false; $window.ShowInTaskbar = $false
$window.Show()
try {
    foreach ($width in 1080, 1000, 700) {
        $window.Width = $width
        $window.UpdateLayout()
        $panel = $window.FindName('panelConnection')
        Assert ($panel.ActualWidth -gt 0 -and $panel.ActualWidth -le $width - 40) "The connection bar fits the window at width $width."
        $rowTops = @()
        foreach ($child in $panel.Children) {
            $bounds = $child.TransformToAncestor($panel).TransformBounds([Windows.Rect]::new($child.RenderSize))
            $rowTops += [Math]::Round($bounds.Bottom)
            Assert ($bounds.Left -ge 0 -and $bounds.Right -le $panel.ActualWidth + 0.5) "Connection bar controls wrap inside the window at width $width."
        }
        if ($width -eq 1080) { Assert (@($rowTops | Sort-Object -Unique).Count -eq 1) 'At the default width the whole connection bar is one row.' }
    }
    $window.Width = 1080
    $ui = @{}
    foreach ($name in 'borderVerdict', 'scrollVerdict', 'txtVerdict', 'txtReason', 'txtAdvice', 'txtSummary') { $ui[$name] = $window.FindName($name) }
    Assert ($ui.borderVerdict.Height -ge 190 -and $ui.txtSummary.Height -eq $ui.borderVerdict.Height) 'The status box is taller than before and the summary next to it matches its height.'
    . ([scriptblock]::Create($ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Set-TsVerdictText' }, $false)[0].Extent.Text))
    $fits = @(
        (Get-ALFDeploymentVerdict (New-DoneSnap 99999.9 $doneLines) $null),
        (Get-ALFDeploymentVerdict (New-Snap 99999.9 'Running') $null),
        (Get-ALFDeploymentVerdict ([pscustomobject]@{ Computer = 'AZL2103NODE1234'; LogsFound = $false; UptimeMinutes = 600 }) $null),
        (Get-ALFDeploymentVerdict (New-Snap 25.5 -Uptime 12.5) $null))
    foreach ($verdict in $fits) {
        Set-TsVerdictText $verdict.State $verdict.Reason $verdict.Advice
        $window.UpdateLayout()
        Assert ($ui.scrollVerdict.ExtentHeight -le $ui.scrollVerdict.ViewportHeight + 0.5) "'$($verdict.State)' fits in the status box without scrolling."
    }
    $long = Get-ALFDeploymentVerdict (New-Snap 99999.9 'Running' -Uptime 12.5) $null
    Set-TsVerdictText $long.State ($long.Reason + ' ' + $long.Reason) $long.Advice
    $window.UpdateLayout()
    $ui.scrollVerdict.ScrollToBottom()
    $window.UpdateLayout()
    $scrolled = $ui.scrollVerdict.VerticalOffset
    Set-TsVerdictText $long.State $long.Reason $long.Advice
    $window.UpdateLayout()
    Assert ($scrolled -gt 0 -and $ui.scrollVerdict.VerticalOffset -eq 0) 'A new verdict always shows its heading, even after a long one was scrolled down.'
}
finally { $window.Close() }
Write-Output "PASS: $script:Passed deployment troubleshooter checks; nothing connected to a node."
