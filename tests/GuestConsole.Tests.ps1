# Run in an approved STA PowerShell session. UI/state and mocked delivery only; no guest configuration is launched.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, UIAutomationProvider
$script:Passed = 0
function Assert($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
    $script:Passed++
}
function Assert-Throws([scriptblock]$Action, [string]$Message) {
    $threw = $false
    try { & $Action } catch { $threw = $true }
    Assert $threw $Message
}
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'ALFGuestStatus.ps1')
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'ALFGuestConsole.ps1'), [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw ($errors.Message -join '; ') }
$paint = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Set-GuestCardState' }, $true)[0]
. ([scriptblock]::Create($paint.Extent.Text))
$palette = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$Colors' }, $true)[0]
$Brush = New-Object Windows.Media.BrushConverter
$Colors = & ([scriptblock]::Create($palette.Right.Extent.Text))
$rowText = ($tokens | Where-Object { $_.Kind -eq 'HereStringLiteral' -and $_.Value.StartsWith('<Border ') } | Select-Object -First 1).Value
$row = [Windows.Markup.XamlReader]::Parse($rowText)
$card = @{}
foreach ($name in 'numBack','num','title','desc','script','run','open','status','statusDetail') { $card[$name] = $row.FindName($name) }
$StateText = @{ Done='Done'; Running='Running'; NotDone='Not started'; Failed='Failed'; Attention='Needs attention' }
foreach ($state in 'Done','Running','NotDone','Failed','Attention') {
    Set-GuestCardState $card (New-ALFGuestCheck $state 'Detected status')
    Assert ($card.status.Text -eq $StateText[$state] -and $card.status.Foreground.Color -eq $Colors[$state].Color) 'Use the matching Host Console status label/color.'
    $expected = if ($state -eq 'Done') { $Colors.Done } else { $Colors.Running }
    Assert ($card.numBack.Background.Color -eq $expected.Color) 'Only detected completion turns the numbered indicator green.'
}
foreach ($name in 'why','learn','check','confirm') { Assert (-not $row.FindName($name)) 'Remove verbose learning/check blocks and confirmation controls.' }
Set-GuestCardState $card (New-ALFGuestCheck 'NotDone' '')
Assert ([string]::IsNullOrEmpty($card.statusDetail.Text)) 'Clearing a script problem removes its stale detail.'
$card.num.Text = '2'
$card.title.Text = 'Configure Admin Station identity'
$card.desc.Text = "$([char]0x2022) Change the computer name`n$([char]0x2022) Join the domain: contosolab.local`n$([char]0x2022) Restart"
$card.script.Text = '08adm.Admin-Configure.ps1 -Part Identity'
$card.status.Text = 'Needs attention'
$card.statusDetail.Text = 'Restart required to finish the computer name change.'
$row.SetValue([Windows.Documents.TextElement]::FontFamilyProperty, [Windows.Media.FontFamily]::new('Segoe UI'))
$row.SetValue([Windows.Documents.TextElement]::FontSizeProperty, [double]15)
foreach ($width in 960, 1236) {
    $row.Measure([Windows.Size]::new($width, [double]::PositiveInfinity))
    $row.Arrange([Windows.Rect]::new(0, 0, $width, $row.DesiredSize.Height))
    $row.UpdateLayout()
    Assert ($row.DesiredSize.Height -le 170) 'Compact cards fit within 170 pixels at both supported widths.'
    foreach ($name in 'numBack','title','status','run','open') {
        $bounds = $card[$name].TransformToAncestor($row).TransformBounds([Windows.Rect]::new($card[$name].RenderSize))
        Assert ($bounds.Left -ge 0 -and $bounds.Right -le $width -and $bounds.Width -gt 0) 'Numbered cards, status and action buttons stay inside the available row width.'
    }
}
$tasksFn = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-GuestTasks' }, $true)[0]
#Running... button: the same helpers in the Host Console and guest consoles; checked on this card's real Run button
$hostConsoleAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'ALFHostConsole.ps1'), [ref]$null, [ref]$null)
foreach ($name in 'Set-ALFRunButtonRunning', 'Show-ALFStepWindow') {
    $guestFn = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)[0].Extent.Text
    $hostFn = $hostConsoleAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)[0].Extent.Text
    Assert ($guestFn -and $guestFn -ceq $hostFn) "$name is the same in the Host Console and the guest consoles."
    . ([scriptblock]::Create($guestFn))
}
$run = $card.run
$run.IsEnabled = $false
Set-ALFRunButtonRunning $run $true 'Running in its own PowerShell window since 10:15. Click to bring that window to the front.'
$runningContent = $run.Content
Assert ($run.IsEnabled -and $runningContent.Children[1].Text -ceq 'Running...' -and $run.Background.HasAnimatedProperties -and $runningContent.Children[0].RenderTransform.HasAnimatedProperties -and $run.Cursor -eq [Windows.Input.Cursors]::Hand -and $run.ToolTip -match 'bring that window to the front') 'A running step''s button says Running..., pulses blue, spins its ring and can be clicked.'
Set-ALFRunButtonRunning $run $true 'Later tooltip'
Assert ([object]::ReferenceEquals($run.Content, $runningContent) -and $run.ToolTip -eq 'Later tooltip') 'Refreshing a running button keeps its animation and updates the tooltip.'
$row.Measure([Windows.Size]::new(1236, [double]::PositiveInfinity)); $row.Arrange([Windows.Rect]::new(0, 0, 1236, $row.DesiredSize.Height)); $row.UpdateLayout()
Assert ($runningContent.DesiredSize.Width -gt 0 -and $runningContent.DesiredSize.Width -le $run.ActualWidth - 2) 'Running... and its ring fit inside the 100-pixel Run button.'
Set-ALFRunButtonRunning $run $false
Assert ($run.Content -ceq 'Run' -and $run.ReadLocalValue([Windows.Controls.Control]::TemplateProperty) -eq [Windows.DependencyProperty]::UnsetValue -and $run.ReadLocalValue([Windows.Controls.Control]::BackgroundProperty) -eq [Windows.DependencyProperty]::UnsetValue -and -not $run.ToolTip) 'When the step window closes, the button is a plain Run button again.'
$noWindow = [pscustomobject]@{ MainWindowHandle = [IntPtr]::Zero } | Add-Member -MemberType ScriptMethod -Name Refresh -Value { } -PassThru
Assert (-not (Show-ALFStepWindow $noWindow "ALF step - no such window $([guid]::NewGuid())")) 'Without a window handle or a window of that title, bringing it to the front reports false, so the console can say where to look.'
$runnerText = Get-Content -LiteralPath (Join-Path $root 'ALFGuestStepRunner.ps1') -Raw
Assert ($runnerText.Contains('$host.UI.RawUI.WindowTitle = "ALF step - $([IO.Path]::GetFileName($ScriptPath))"')) 'Guest step windows are titled ALF step - <script>, the title the Running... button looks for.'
. ([scriptblock]::Create($tasksFn.Extent.Text))
foreach ($case in @(@{Role='DC'; Count=4}, @{Role='Admin'; Count=4}, @{Role='Node'; Count=2})) {
    $tasks = @(Get-GuestTasks $case.Role)
    Assert ($tasks.Count -eq $case.Count -and -not @($tasks | Where-Object { -not $_.Script }).Count) 'Keep only runnable setup cards in each role.'
}
Assert ((Get-GuestTasks Node | Where-Object Id -eq 'Configure').Destructive) 'Retain the dedicated destructive node cleanup warning.'
$nodeConfigure = Get-GuestTasks Node | Where-Object Id -eq 'Configure'
Assert ($nodeConfigure.Title -ceq 'Configure this node' -and $nodeConfigure.Text -ceq "$([char]0x2022) Apply network settings`n$([char]0x2022) Create the 2nd local administrator account / set the password`n$([char]0x2022) Confirm data disks are initialized and ready for S2D pool. Caution!") 'Node step 1 shows its three bullets.'
$nameAssigns = @($ast.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -in '$DCName', '$AdminStationName', '$DomainName' })
$nameValues = @{}; foreach ($assign in $nameAssigns) { $nameValues[$assign.Left.Extent.Text] = $assign.Right.Extent.Text }
Assert ($nameValues['$DomainName'] -eq "'{{DomainFqdn}}'" -and $nameValues['$AdminStationName'] -eq "'{{AdminStationName}}'" -and $nameValues['$DCName'] -eq "'ContosoDC1'") 'The console takes the admin station name and domain from rollout and uses the lab DC name.'
$DCName = 'ContosoDC1'; $AdminStationName = 'ContosoADM1'; $DomainName = 'contosolab.local'
$adminTasks = @(Get-GuestTasks Admin)
$b = [char]0x2022
Assert ((($adminTasks | ForEach-Object Id) -join ',') -eq 'Tools,Network,Identity,AzureCli' -and (($adminTasks[0..2] | ForEach-Object Part) -join ',') -eq 'Tools,Network,Identity' -and @($adminTasks[0..2] | Where-Object Script -ne '08adm.Admin-Configure.ps1').Count -eq 0) 'The admin station has three setup steps, each one part of 08adm, then the Azure CLI step.'
Assert ($adminTasks[0].Title -ceq 'Configure Admin Station tools' -and $adminTasks[0].Text -ceq "$b Install management tools (Hyper-V, Failover Cluster, AD, DNS, Group Policy)" -and -not $adminTasks[0].NoteAfter) 'Step 1 installs the tools.'
Assert ($adminTasks[1].Title -ceq 'Configure Admin Station networking' -and $adminTasks[1].Text -ceq "$b Set static IP address, gateway, DNS" -and $adminTasks[1].NoteAfter -ceq 'Wait until ContosoDC1 has been configured with AD and DNS before continuing.' -and $adminTasks[1].NoteCheck -eq 'Domain') 'Step 2 sets the networking, then the domain note follows.'
Assert ($adminTasks[2].Title -ceq 'Configure Admin Station identity - ContosoADM1' -and $adminTasks[2].Text -ceq "$b Change the computer name`n$b Join the domain: contosolab.local`n$b Restart" -and ($adminTasks[2].Needs -join ',') -eq 'Network') 'Step 3 names the admin station, renames it, joins the planned domain and restarts.'
$cliTask = $adminTasks[3]
Assert ($cliTask.Title -ceq 'Azure CLI' -and $cliTask.Text -ceq 'Azure CLI can optionally be used on an Admin station for issuing commands to Azure portal.' -and $cliTask.Script -eq '08adm.Admin-InstallAzureCli.ps1' -and -not $cliTask.Part -and $cliTask.Optional -and $cliTask.CardBefore -eq 'Wac' -and ($cliTask.Needs -join ',') -eq 'Network' -and @($adminTasks[0..2] | Where-Object Optional).Count -eq 0) 'Azure CLI is an optional run step with its own script, shown after the Windows Admin Center card.'
Remove-Variable DCName, AdminStationName, DomainName
$startStepText = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Start-GuestStep' }, $true)[0].Extent.Text
Assert ($startStepText.Contains('if ($Role -eq ''Admin'' -and $task.Part) { $argList += " -Part $($task.Part)" }') -and $ast.Extent.Text.Contains('$card.script.Text = if ($task.Part) { "$($task.Script) -Part $($task.Part)" } else { $task.Script }')) 'Run passes each admin step''s part to the runner, and the card shows it.'
$refreshText = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Refresh-GuestStatus' }, $true)[0].Extent.Text
Assert ($refreshText.Contains("if (`$check.State -eq 'Done' -and -not `$task.Optional) { `$done++ }") -and $refreshText.Contains('$(@($Tasks | Where-Object { -not $_.Optional }).Count) steps done')) 'The header counts only the required setup steps; the optional Azure CLI step does not change it.'
$dialogFn = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'New-GuestDestructiveDialog' }, $true)[0]
. ([scriptblock]::Create($dialogFn.Extent.Text))
$dialog = New-GuestDestructiveDialog 'AzL2104Node1'
$cancel = $dialog.FindName('btnCancel'); $erase = $dialog.FindName('btnErase')
Assert ($dialog.FindName('txtTarget').Text -match 'THIS node: AzL2104Node1$') 'The red warning names the node whose disks will be erased.'
Assert ($dialog.FindName('txtHeading').Text -ceq 'DESTRUCTIVE DISK OPERATIONS!') 'The red warning heading reads DESTRUCTIVE DISK OPERATIONS!'
Assert ($cancel.IsDefault -and $cancel.IsCancel -and -not $erase.IsDefault -and -not $erase.IsCancel) 'Enter and Esc choose Cancel; only an explicit Erase click continues.'
Assert ($erase.Background.Color.R -ge 0xC0 -and $erase.Background.Color.G -lt 0x40 -and $erase.Foreground.Color -eq [Windows.Media.Colors]::White) 'The erase button is red with white text.'
$flash = $dialog.FindName('banner').Background
Assert ($flash.HasAnimatedProperties -and [object]::ReferenceEquals($flash, $dialog.FindName('frame').BorderBrush)) 'The red banner and frame flash together.'
$dialog.WindowStartupLocation = 'Manual'; $dialog.Left = -3000; $dialog.Top = 0; $dialog.ShowActivated = $false
$dialog.Show()
try {
    $dialog.UpdateLayout()
    Assert ($dialog.ActualWidth -le 1000 -and $dialog.ActualHeight -le 700) 'The red warning fits a 1024x768 screen.'
    foreach ($button in $cancel, $erase) {
        $bounds = $button.TransformToAncestor($dialog.Content).TransformBounds([Windows.Rect]::new($button.RenderSize))
        Assert ($bounds.Left -ge 0 -and $bounds.Right -le $dialog.Content.ActualWidth -and $bounds.Width -gt 0) 'Both warning buttons are fully visible.'
    }
}
finally { $dialog.Close() }
function Get-DestructiveChoice([string]$ButtonName) {
    $state = @{ Dialog = (New-GuestDestructiveDialog 'AzL2104Node1'); Button = $ButtonName; TimedOut = $false; Guard = (New-Object Windows.Threading.DispatcherTimer) }
    $state.Dialog.WindowStartupLocation = 'Manual'; $state.Dialog.Left = -3000; $state.Dialog.Top = 0
    $state.Guard.Interval = [TimeSpan]::FromSeconds(15)
    $state.Guard.Add_Tick({ $state.Guard.Stop(); $state.TimedOut = $true; $state.Dialog.Close() }.GetNewClosure())
    # Invoke through UI Automation so the real button click path (including IsCancel) runs.
    $state.Dialog.Add_ContentRendered({
        $peer = [Windows.Automation.Peers.UIElementAutomationPeer]::CreatePeerForElement($state.Dialog.FindName($state.Button))
        [Windows.Automation.Provider.IInvokeProvider].GetMethod('Invoke').Invoke($peer.GetPattern('Invoke'), $null) | Out-Null
    }.GetNewClosure())
    $state.Guard.Start()
    $result = $state.Dialog.ShowDialog()
    $state.Guard.Stop()
    if ($state.TimedOut) { throw "The red warning did not respond to $ButtonName." }
    [bool]$result
}
Assert ((Get-DestructiveChoice 'btnErase') -eq $true) 'Only Erase disks and configure lets the destructive step run.'
Assert ((Get-DestructiveChoice 'btnCancel') -eq $false) 'Cancel - keep my disks runs nothing.'
$startStep = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Start-GuestStep' }, $true)[0].Extent.Text
$confirmStep = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Confirm-GuestDestructiveStep' }, $true)[0].Extent.Text
Assert ($startStep.Contains('-not (Confirm-GuestDestructiveStep)') -and -not $startStep.Contains("'Destructive disk cleanup', 'YesNo', 'Warning'")) 'Configure this node asks with the red STOP window instead of the yellow warning.'
Assert ($confirmStep.Contains('$dialog.Owner = $window') -and $confirmStep.Contains("'YesNo', 'Stop', 'No')")) 'If the red window cannot open, the fallback warning uses the Stop icon with No as the default.'
Assert ($startStep.Contains("if (`$task.Destructive) { `$argList += ' -DiskEraseConfirmed' }") -and $startStep.IndexOf('-not (Confirm-GuestDestructiveStep)') -lt $startStep.IndexOf('-DiskEraseConfirmed')) 'Only after the red STOP window does the console tell script 12 the disk erase was confirmed, so it does not ask twice.'

$configureTokens = $null
$configureAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root '12.Node-Configure.ps1'), [ref]$configureTokens, [ref]$errors)
if ($errors.Count) { throw ($errors.Message -join '; ') }
Assert (@($configureAst.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'DiskEraseConfirmed' }).Count -eq 1) 'Script 12 accepts -DiskEraseConfirmed from the console.'
$configureText = $configureAst.EndBlock.Extent.Text
$firstChange = $configureText.IndexOf('Set-NetIPInterface')
Assert ($configureText.IndexOf('$DiskDecision = Confirm-ALFDiskErase') -gt 0 -and $configureText.IndexOf('$DiskDecision = Confirm-ALFDiskErase') -lt $firstChange -and $configureText.IndexOf("if (`$DiskDecision -eq 'Cancelled')") -lt $firstChange) 'Script 12 asks for disk-erase confirmation before it changes anything.'
Assert ($configureText.IndexOf('Remove-StoragePool') -gt $configureText.IndexOf('if (-not $EraseAllowed)') -and $configureText.IndexOf('Clear-Disk') -gt $configureText.LastIndexOf('elseif (-not $EraseAllowed)')) 'Script 12 removes pools and clears disks only when the erase was confirmed.'
& {
    foreach ($name in 'Get-ALFDataDisks','Get-ALFOldStoragePools','Confirm-ALFDiskErase') {
        . ([scriptblock]::Create($configureAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)[0].Extent.Text))
    }
    $mock = @{ Cluster=$false; Disks=@(); Pools=@(); Answer=''; Reads=0; Sounds=0 }
    function Test-Path { $mock.Cluster }
    function Get-Disk { $mock.Disks }
    function Get-StoragePool { $mock.Pools }
    function Read-Host { $mock.Reads++; $mock.Answer }
    function Invoke-ALFWarningSound { $mock.Sounds++ }
    function Write-Host { }
    function New-MockDisk($Number, $Style, [bool]$Boot=$false) { [pscustomobject]@{ Number=$Number; Size=40GB; PartitionStyle=$Style; BusType='SCSI'; IsBoot=$Boot; IsSystem=$Boot } }
    $mock.Disks = @((New-MockDisk 0 'GPT' $true), (New-MockDisk 1 'RAW'), (New-MockDisk 2 'RAW'))
    $mock.Pools = @([pscustomobject]@{ FriendlyName='Primordial'; IsPrimordial=$true })
    Assert ((Confirm-ALFDiskErase $false 'AzLNode1') -eq 'NothingToErase' -and $mock.Reads -eq 0) 'A fresh node with only RAW data disks continues without asking; nothing can be erased.'
    $mock.Disks += New-MockDisk 3 'GPT'
    $mock.Answer = 'yes'
    Assert ((Confirm-ALFDiskErase $false 'AzLNode1') -eq 'Cancelled' -and $mock.Reads -eq 1 -and $mock.Sounds -eq 1) 'Run by hand on a disk with data, anything other than ERASE cancels after the STOP warning.'
    $mock.Answer = ' erase '
    Assert ((Confirm-ALFDiskErase $false 'AzLNode1') -eq 'Confirmed') 'Typing ERASE (any case) confirms the disk cleanup.'
    $mock.Disks = @((New-MockDisk 1 'RAW')); $mock.Pools += [pscustomobject]@{ FriendlyName='OldPool'; IsPrimordial=$false }; $mock.Answer = ''
    Assert ((Confirm-ALFDiskErase $false 'AzLNode1') -eq 'Cancelled') 'An old storage pool alone also requires typing ERASE.'
    $mock.Reads = 0
    Assert ((Confirm-ALFDiskErase $true 'AzLNode1') -eq 'Confirmed' -and $mock.Reads -eq 0) 'The console STOP-window confirmation is not asked twice.'
    $mock.Cluster = $true
    Assert-Throws { Confirm-ALFDiskErase $true 'AzLNode1' } 'A node that already belongs to a cluster is refused, even with the console confirmation.'
    $mock.Cluster = $false
    function Get-Disk { throw 'Storage service unavailable' }
    Assert-Throws { Confirm-ALFDiskErase $true 'AzLNode1' } 'If the disks cannot be listed, script 12 stops before changing anything.'
    . ([scriptblock]::Create($configureAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-ALFRenameAction' }, $true)[0].Extent.Text))
    Assert ((Get-ALFRenameAction 'AzL2206Node1' 'AZL2206NODE1' 'AZL2206NODE1') -eq 'Done') 'Rerunning script 12 on a node that already has its name skips the rename (names compare without case).'
    Assert ((Get-ALFRenameAction 'AzL2206Node1' 'WIN-ABC123' 'AzL2206Node1') -eq 'Pending') 'A rename waiting for a restart is not repeated.'
    Assert ((Get-ALFRenameAction 'AzL2206Node1' 'WIN-ABC123' 'WIN-ABC123') -eq 'Rename') 'A node with another name is renamed.'
}
$renameAt = $configureText.IndexOf('Rename-Computer -NewName')
Assert ($renameAt -gt $configureText.IndexOf('$RenameAction = Get-ALFRenameAction') -and $configureText.LastIndexOf('default {', $renameAt) -gt $configureText.IndexOf("'Done' {")) 'Script 12 calls Rename-Computer only in the Rename branch.'
Assert ($configureText.Contains("if (`$RenameAction -ne 'Done') { `$joinParams.Options = `"JoinWithNewName`" }") -and $configureText.Contains('if ($RestartReasons.Count)')) 'The domain join uses the new name only when a rename is waiting, and the restart message follows what changed.'
$source = $ast.Extent.Text
Assert ($source -notmatch 'ConfirmedAt|Check and confirm|Confirm-GuestStep') 'No manual confirmation is used as completion proof.'
Assert ($source -match 'ProcessStarted' -and $source -match 'StartTime.ToUniversalTime') 'Restore running steps only with both PID and start-time identity.'
$nodeButtons = [regex]::Match($source, "(?m)^if \(\`$Role -eq 'Node'\) \{ (.+) \}\r?$").Groups[1].Value
foreach ($name in 'btnFolder', 'btnDisplay', 'btnDisplay1080', 'btnDisplayTimeout') {
    Assert ($nodeButtons.Contains("`$ui.$name.Visibility = 'Collapsed'")) "The Node console hides $name (Azure Local nodes have no desktop)."
}
Assert ($source -notmatch 'btnTroubleshooter|Start-GuestTroubleshooter|AzureLocal-DeploymentTroubleshooter') 'The Node console has no deployment troubleshooter button.'

$detailsText = ($tokens | Where-Object { $_.Kind -eq 'HereStringLiteral' -and $_.Value.StartsWith('<Grid ') } | Select-Object -First 1).Value
$details = [Windows.Markup.XamlReader]::Parse($detailsText)
$ui = @{ txtArcValues=$details.FindName('txtArcValues'); txtTimeStatus=$details.FindName('txtTimeStatus'); txtTargetVersionHelp=$details.FindName('txtTargetVersionHelp') }
Assert ($ui.txtArcValues.IsReadOnly -and $ui.txtTimeStatus.IsReadOnly) 'Arc values and time status are selectable but cannot edit the plan or time settings.'
$targetBox = $details.FindName('txtTargetVersion')
Assert ($targetBox.Parent.Children[0].Text -match '^Target version \(next Arc run\)') 'Name the node override as the target version for the next Arc run.'
foreach ($help in $ui.txtTargetVersionHelp.Text, $targetBox.ToolTip.Text) {
    Assert ($help -match '12\.YYMM|Major\.YYMM' -and $help -match '\b12\.2610\.1004\.59\b' -and $help -match 'Azure Local release information') 'Show the version naming convention with a real example and where to copy a newer release.'
    Assert ($help -notmatch '\b12\.260[0-4]\.' -and $help -notmatch '\b12\.2610\.1004\.5[05]\b' -and $help -match 'list') 'Point to the version list instead of out-of-support or replaced examples.'
    Assert ($help -match 'reject') 'Explain that Arc rejects replaced revisions.'
}
Assert ($targetBox -is [Windows.Controls.ComboBox] -and $targetBox.IsEditable) 'Target version is a drop-down that still accepts a typed version.'
Assert ($source.Contains('Get-ALFTargetSolutionVersionChoices $script:NodeTargetVersion') -and $source.Contains('TextBoxBase]::TextChangedEvent')) 'Fill the drop-down from the shared version list and react to typed text.'
$refresh = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Refresh-GuestNodeDetails' }, $true)[0]
. ([scriptblock]::Create($refresh.Extent.Text))
$script:DetailLogs = [Collections.Generic.List[string]]::new()
$script:ArcValuesError = ''; $script:TimeStatusError = ''
function Write-GuestLog([string]$Text) { $script:DetailLogs.Add($Text) }
function Get-ALFGuestArcSettingsText { param($Folder) return 'Prepared Arc values' }
function Get-ALFGuestTimeStatus {
    if ($script:TimeFails) { throw 'Windows Time is stopped' }
    return 'Source: DCFixture'
}
$script:TimeFails = $true
Refresh-GuestNodeDetails
Refresh-GuestNodeDetails
Assert ($ui.txtArcValues.Text -eq 'Prepared Arc values' -and $ui.txtTimeStatus.Text -match 'Windows Time is stopped') 'Time-query failure remains visible without hiding Arc settings.'
Assert ($script:DetailLogs.Count -eq 1 -and $ui.txtTimeStatus.Foreground.Color -eq $Colors.Attention.Color) 'Repeated refresh logs a persistent detail failure only once and highlights it.'
$script:TimeFails = $false
Refresh-GuestNodeDetails
Assert ($ui.txtTimeStatus.Text -eq 'Source: DCFixture' -and $script:TimeStatusError -eq '') 'A recovered query replaces its stale error on refresh.'
function Get-ALFGuestArcSettingsText { param($Folder) return "Target version:  12.2610.1004.55`r`nWARNING: 12.2610.1004.55 was replaced by 12.2610.1004.57." }
Refresh-GuestNodeDetails
Assert ($ui.txtArcValues.Foreground.Color -eq $Colors.Attention.Color) 'A replaced target version is highlighted in the Arc values panel.'
function Get-ALFGuestArcSettingsText { param($Folder) return 'Prepared Arc values' }
Refresh-GuestNodeDetails
Assert ($ui.txtArcValues.Foreground.Color -eq $Colors.NotDone.Color) 'Arc values without a warning use the normal color again.'
$startStep = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Start-GuestStep' }, $true)[0].Extent.Text
Assert ($startStep.Contains('Get-ALFGuestArcTargetWarning $Here $script:NodeTargetVersion') -and $startStep.Contains('Arc was not started')) 'Arc Run asks before using a replaced target version and logs when it is not started.'
Assert ($startStep.Contains('$script:NodeTargetVersionRemoved) { $argList += '' -NoTargetSolutionVersion''')) 'A removed node target runs Arc with no target version.'
$ui.txtArcValues.Text = "Machine:         NodeFixture`r`nTenant ID:       11111111-1111-1111-1111-111111111111`r`nSubscription ID: 22222222-2222-2222-2222-222222222222`r`nResource group:  LabFixtureRG`r`nRegion:          southcentralus`r`nCurrent version: Azure Stack HCI 24H2, OS build 26100.33822`r`n                 = 12.2611.1004.9/.10 or 12.2610.1004.54/.55/.57/.59`r`nTarget version:  (Choose when the script runs)"
$ui.txtTimeStatus.Text = "Leap Indicator: 0(no warning)`r`nStratum: 3`r`nPrecision: -23`r`nRoot Delay: 0.001s`r`nRoot Dispersion: 0.002s`r`nReferenceId: 0x0A2C000A`r`nLast Successful Sync Time: 11/21/2026 9:00:00 PM`r`nSource: DCFixture`r`nPoll Interval: 10 (1024s)"
foreach ($width in 960, 1236) {
    $details.Measure([Windows.Size]::new($width, [double]::PositiveInfinity))
    $details.Arrange([Windows.Rect]::new(0, 0, $width, $details.DesiredSize.Height))
    $details.UpdateLayout()
    Assert ($details.DesiredSize.Height -le 300) 'Side-by-side registration and time details (with the two Current version lines) fit the space below compact Node cards.'
    foreach ($box in $ui.Values) {
        $bounds = $box.TransformToAncestor($details).TransformBounds([Windows.Rect]::new($box.RenderSize))
        Assert ($bounds.Left -ge 0 -and $bounds.Right -le $width -and $bounds.Width -gt 0) 'Copyable values and time output remain inside the available width.'
    }
}
Assert ($source.Contains('Refresh-GuestNodeDetails') -and $source.Contains('Update-GuestTargetVersionEditor') -and $source.Contains('$ui.panelTasks.Children.Add($details)')) 'Refresh the Node values/editor with status and keep them below the runnable Node steps.'

$ui.txtTargetVersion = $details.FindName('txtTargetVersion')
$ui.btnApplyTargetVersion = $details.FindName('btnApplyTargetVersion')
$ui.btnRemoveTargetVersion = $details.FindName('btnRemoveTargetVersion')
$script:Processes = @{}
$script:Cards = @{ Arc=@{run=$row.FindName('run')} }
$script:Current = @{ Arc=(New-ALFGuestCheck 'Done' 'Connected') }
$script:NodeTargetVersion = ''
$script:NodeTargetVersionRemoved = $false
foreach ($name in 'Save-GuestState','Update-GuestTargetVersionEditor','Resolve-GuestReplacedTargetVersion','Apply-GuestTargetVersion','Remove-GuestTargetVersion') {
    $definition = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)[0]
    . ([scriptblock]::Create($definition.Extent.Text))
}
Assert ((Resolve-GuestReplacedTargetVersion '12.2602.1002.10') -eq '12.2602.1002.10' -and (Resolve-GuestReplacedTargetVersion '') -eq '') 'A version that was not replaced is applied as typed without a prompt.'
function Refresh-GuestStatus {}
$Role = 'Node'; $ALFVersion = '2.2.14'
$StateFile = Join-Path ([IO.Path]::GetTempPath()) ('ALF-TargetState-' + [guid]::NewGuid().ToString('N') + '.json')
$script:Records = @{ Arc=@{Started='start';ResultPath='receipt'} }
try {
    $Role = 'DC'
    $script:Records = @{ Network=@{ResultPath='network-receipt'}; Forest=@{Started='start'} }
    Save-GuestState
    $script:Records.Forest.ResultPath = 'forest-receipt'
    Save-GuestState
    $saved = Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json
    Assert ($saved.Steps.Network.ResultPath -eq 'network-receipt' -and $saved.Steps.Forest.ResultPath -eq 'forest-receipt') 'Saving DC step 2 must replace an existing state file without an empty-backup-path error or losing step 1 progress.'
    $Role = 'Node'
    $script:Records = @{ Arc=@{Started='start';ResultPath='receipt'} }
    $ui.txtTargetVersion.Text = ' 12.2602.1002.10 '
    Update-GuestTargetVersionEditor
    Assert ($ui.btnApplyTargetVersion.IsEnabled -and -not $script:Cards.Arc.run.IsEnabled) 'Unapplied target edits cannot silently run Arc with an older value.'
    Apply-GuestTargetVersion
    $saved = Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json
    Assert ($saved.TargetSolutionVersionOverride -eq '12.2602.1002.10' -and $saved.Steps.Arc.ResultPath -eq 'receipt') 'Save a trimmed node-only override alongside, not instead of, execution progress.'
    Assert ($ui.txtTargetVersion.Items.Contains('12.2602.1002.10') -and $ui.txtTargetVersion.Text -eq '12.2602.1002.10') 'An applied version missing from the list is added to the drop-down.'
    $script:NodeTargetVersion = ConvertTo-ALFGuestTargetVersion $saved.TargetSolutionVersionOverride
    function Resolve-GuestReplacedTargetVersion { param($Version) $script:ResolvedVersion = $Version; return Get-ALFTargetSolutionVersionReplacement $Version }
    $ui.txtTargetVersion.Text = ' 12.2610.1004.55 '
    Apply-GuestTargetVersion
    Assert ($script:ResolvedVersion -eq '12.2610.1004.55' -and (Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json).TargetSolutionVersionOverride -eq '12.2610.1004.59' -and $ui.txtTargetVersion.Text -eq '12.2610.1004.59') 'Accepting the offer for a replaced version saves and shows the newer revision.'
    $definition = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Resolve-GuestReplacedTargetVersion' }, $true)[0]
    . ([scriptblock]::Create($definition.Extent.Text))
    $ui.txtTargetVersion.Text = ''
    Apply-GuestTargetVersion
    Assert ((Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json).TargetSolutionVersionOverride -eq '') 'Applying blank removes the pin and preserves the delivered script default.'
    $ui.txtTargetVersion.Text = '12.2611.1004.13'
    Apply-GuestTargetVersion
    Update-GuestTargetVersionEditor
    Assert ($ui.btnRemoveTargetVersion.IsEnabled) 'Remove is offered while no step is running.'
    Remove-GuestTargetVersion
    $saved = Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json
    Assert ($saved.TargetSolutionVersionRemoved -eq $true -and $saved.TargetSolutionVersionOverride -eq '' -and $saved.Steps.Arc.ResultPath -eq 'receipt' -and $ui.txtTargetVersion.Text -eq '') 'Remove saves no target version for this node and keeps step progress.'
    Update-GuestTargetVersionEditor
    Assert ($ui.btnApplyTargetVersion.IsEnabled -and -not $ui.btnRemoveTargetVersion.IsEnabled -and $script:Cards.Arc.run.IsEnabled) 'While removed, Arc can run without a version and blank Apply can restore the planned version.'
    Apply-GuestTargetVersion
    $saved = Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json
    Assert ($saved.TargetSolutionVersionRemoved -eq $false -and -not $script:NodeTargetVersionRemoved -and $saved.TargetSolutionVersionOverride -eq '') 'Applying blank after Remove returns to the planned version.'
    $script:Processes = @{ Arc=[pscustomobject]@{HasExited=$false} }
    $ui.txtTargetVersion.Text = '12.2602.1002.11'
    Update-GuestTargetVersionEditor
    $before = (Get-FileHash -LiteralPath $StateFile).Hash
    Apply-GuestTargetVersion
    Remove-GuestTargetVersion
    Assert (-not $ui.txtTargetVersion.IsEnabled -and -not $ui.btnApplyTargetVersion.IsEnabled -and -not $ui.btnRemoveTargetVersion.IsEnabled -and -not $script:NodeTargetVersionRemoved -and (Get-FileHash -LiteralPath $StateFile).Hash -eq $before) 'A running step cannot change or remove the persisted or active target.'
    $script:Processes = @{}
    function Set-Content {
        param($LiteralPath,$Value,$Encoding,$ErrorAction)
        Microsoft.PowerShell.Management\Set-Content -LiteralPath $LiteralPath -Value 'partial' -Encoding UTF8
        throw 'Mock state write failed'
    }
    Assert-Throws { Save-GuestState } 'State-write failure must remain explicit.'
    Assert ((Get-FileHash -LiteralPath $StateFile).Hash -eq $before) 'A failed temporary write cannot truncate saved progress or the applied override.'
    Microsoft.PowerShell.Management\Remove-Item -LiteralPath 'function:Set-Content'
    $Role = 'Admin'
    Save-GuestState
    $savedAdmin = Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json
    Assert (-not $savedAdmin.PSObject.Properties['TargetSolutionVersionOverride'] -and -not $savedAdmin.PSObject.Properties['TargetSolutionVersionRemoved']) 'DC/Admin state never receives a node target-version setting.'
}
finally { Microsoft.PowerShell.Management\Remove-Item -LiteralPath $StateFile -Force }

$runner = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'ALFGuestStepRunner.ps1'), [ref]$tokens, [ref]$errors)
$runBlock = $runner.FindAll({ param($n) $n -is [Management.Automation.Language.TryStatementAst] }, $true)[0]
$ResultPath = Join-Path ([IO.Path]::GetTempPath()) ('ALF-TargetReceipt-' + [guid]::NewGuid().ToString('N') + '.json')
function 14.Node-ArcRegister.ps1 { param($TargetSolutionVersionOverride='ScriptDefault',[switch]$NoTargetSolutionVersion) $script:ReceivedTarget=$TargetSolutionVersionOverride; $script:ReceivedNoTarget=[bool]$NoTargetSolutionVersion }
function 12.Node-Configure.ps1 { param([switch]$DiskEraseConfirmed) $script:ConfigureCalls++; $script:ReceivedErase=[bool]$DiskEraseConfirmed }
function 08adm.Admin-Configure.ps1 { param([string]$Part = 'All') $script:ReceivedPart = $Part }
try {
    $NoTargetSolutionVersion = $false; $DiskEraseConfirmed = $false
    $ScriptPath = '14.Node-ArcRegister.ps1'; $TargetSolutionVersionOverride = '12.2602.1002.10'; $exitCode=0
    . ([scriptblock]::Create($runBlock.Extent.Text))
    Assert ($script:ReceivedTarget -eq $TargetSolutionVersionOverride -and -not $script:ReceivedNoTarget -and $exitCode -eq 0) 'Runner forwards exactly the applied target to Arc, not a rewritten delivered file.'
    $TargetSolutionVersionOverride = ''
    . ([scriptblock]::Create($runBlock.Extent.Text))
    Assert ($script:ReceivedTarget -eq 'ScriptDefault') 'Blank sends no override argument and leaves the script default intact.'
    $NoTargetSolutionVersion = $true
    . ([scriptblock]::Create($runBlock.Extent.Text))
    Assert ($script:ReceivedNoTarget -and $script:ReceivedTarget -eq 'ScriptDefault' -and $exitCode -eq 0) 'A removed node target reaches Arc as -NoTargetSolutionVersion.'
    $TargetSolutionVersionOverride = '12.2602.1002.10'; $script:ReceivedNoTarget = $false; $exitCode = 0
    . ([scriptblock]::Create($runBlock.Extent.Text))
    Assert ($exitCode -eq 1 -and -not $script:ReceivedNoTarget) 'An override and a removed target together are refused.'
    $ScriptPath = '12.Node-Configure.ps1'; $TargetSolutionVersionOverride = ''; $script:ConfigureCalls=0; $exitCode = 0
    . ([scriptblock]::Create($runBlock.Extent.Text))
    Assert ($script:ConfigureCalls -eq 0 -and $exitCode -eq 1) 'The no-target switch cannot reach another guest step.'
    $NoTargetSolutionVersion = $false
    $ScriptPath = '12.Node-Configure.ps1'; $TargetSolutionVersionOverride = '12.2602.1002.10'; $script:ConfigureCalls=0
    . ([scriptblock]::Create($runBlock.Extent.Text))
    Assert ($script:ConfigureCalls -eq 0 -and $exitCode -eq 1) 'Override arguments cannot reach destructive node configuration or another guest step.'
    $TargetSolutionVersionOverride = ''; $DiskEraseConfirmed = $true; $script:ConfigureCalls=0; $script:ReceivedErase=$false; $exitCode = 0
    . ([scriptblock]::Create($runBlock.Extent.Text))
    Assert ($script:ConfigureCalls -eq 1 -and $script:ReceivedErase -and $exitCode -eq 0) 'The console STOP-window confirmation reaches node configuration as -DiskEraseConfirmed.'
    $DiskEraseConfirmed = $false; $script:ConfigureCalls=0; $script:ReceivedErase=$true
    . ([scriptblock]::Create($runBlock.Extent.Text))
    Assert ($script:ConfigureCalls -eq 1 -and -not $script:ReceivedErase) 'Without the console confirmation, node configuration does not receive -DiskEraseConfirmed.'
    $ScriptPath = '14.Node-ArcRegister.ps1'; $DiskEraseConfirmed = $true; $script:ReceivedTarget=$null; $exitCode = 0
    . ([scriptblock]::Create($runBlock.Extent.Text))
    Assert ($exitCode -eq 1 -and $null -eq $script:ReceivedTarget) 'Disk-erase confirmation cannot reach any other guest step.'
    $DiskEraseConfirmed = $false
    foreach ($partName in 'Tools', 'Network', 'Identity') {
        $ScriptPath = '08adm.Admin-Configure.ps1'; $Part = $partName; $script:ReceivedPart = $null; $exitCode = 0
        . ([scriptblock]::Create($runBlock.Extent.Text))
        Assert ($script:ReceivedPart -eq $partName -and $exitCode -eq 0) "The admin $partName step reaches 08adm as -Part $partName."
    }
    $Part = ''; $script:ReceivedPart = $null
    . ([scriptblock]::Create($runBlock.Extent.Text))
    Assert ($script:ReceivedPart -eq 'All' -and $exitCode -eq 0) 'Without a part, 08adm runs all three parts.'
    $ScriptPath = '12.Node-Configure.ps1'; $Part = 'Network'; $script:ConfigureCalls = 0; $exitCode = 0
    . ([scriptblock]::Create($runBlock.Extent.Text))
    Assert ($script:ConfigureCalls -eq 0 -and $exitCode -eq 1) 'A part cannot reach any other guest step.'
    $Part = ''
}
finally {
    Microsoft.PowerShell.Management\Remove-Item -LiteralPath $ResultPath -Force
    foreach ($name in '14.Node-ArcRegister.ps1','12.Node-Configure.ps1','08adm.Admin-Configure.ps1') { Microsoft.PowerShell.Management\Remove-Item -LiteralPath "function:$name" }
}

foreach ($name in 'AdminWacXaml','AdminDeployXaml','AdminWaitXaml','AdminIsoXaml','AdminVhdXaml','AdminPreviousXaml','AdminLinks') {
    $assign = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq "`$$name" }, $true)[0]
    Set-Variable -Name $name -Value (& ([scriptblock]::Create($assign.Right.Extent.Text)))
}
Assert ($AdminLinks.WacDownload -eq 'https://aka.ms/DownloadWAC' -and $AdminLinks.WacWhatsNew -match '^https://techcommunity\.microsoft\.com/blog/windows-admin-center-blog/.+/4573651$') 'Admin links open the WAC download and the WAC 2611 virtualization mode announcement.'
$prepDiskAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root '01.Host-PrepareDataDisk.ps1'), [ref]$null, [ref]$null)
$vhdPage = & ([scriptblock]::Create($prepDiskAst.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$ServerVhdPage' }, $true)[0].Right.Extent.Text))
Assert ($AdminLinks.ServerIso -eq 'https://go.microsoft.com/fwlink/?linkid=2345730&clcid=0x409&culture=en-us&country=us' -and $AdminLinks.ServerIsoPage -eq $vhdPage) 'Step 7 downloads the Evaluation Center''s en-US Server 2025 ISO, from the same page as Host Console step 2''s VHDX.'
$vhdUrl = & ([scriptblock]::Create($prepDiskAst.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$ServerVhdUrl' }, $true)[0].Right.Extent.Text))
Assert ($AdminLinks.ServerVhd -eq $vhdUrl) 'Step 8 downloads the VHDX from the same link as Host Console step 2.'
Assert ($AdminLinks.Server2022Iso -match 'LinkID=2195280&' -and $AdminLinks.Server2022Vhd -match 'linkid=2195166&' -and $AdminLinks.Server2019Iso -match 'LinkID=2195167&' -and $AdminLinks.Server2019Vhd -match 'linkid=2195334&' -and $AdminLinks.Server2016Iso -match 'LinkID=2195174&' -and @($AdminLinks.Keys | Where-Object { $_ -like 'Server20*' }).Count -eq 5 -and (@($AdminLinks.Keys | Where-Object { $_ -like 'Server20*' } | ForEach-Object { $AdminLinks[$_] }) -notmatch 'en-us').Count -eq 0) 'Step 9 uses the Evaluation Center''s en-US links: ISO and VHD for 2022 and 2019, ISO only for 2016.'
#Build the Admin console's cards with the console's own code and check what lands on the panel
$buildStart = $source.IndexOf('function Add-GuestInfoCard')
$buildEnd = $source.IndexOf('$ui.btnRefresh.Add_Click', $buildStart)
& {
    $Role = 'Admin'; $Here = 'C:\ISO'; $RowXaml = $rowText
    $DCName = 'ContosoDC1'; $AdminStationName = 'ContosoADM1'; $DomainName = 'contosolab.local'
    $Tasks = @(Get-GuestTasks Admin)
    $script:Cards = @{}
    $GuestImages = [ordered]@{ Iso = @{}; Vhd = @{} }
    $PreviousImages = [ordered]@{ Iso2022 = @{}; Vhd2022 = @{}; Iso2019 = @{}; Vhd2019 = @{}; Iso2016 = @{} }
    $ui = @{ panelTasks = [Windows.Controls.StackPanel]::new() }
    . ([scriptblock]::Create($source.Substring($buildStart, $buildEnd - $buildStart)))
    $script:AdminImageCards = $GuestImages
    $script:AdminPreviousImages = $PreviousImages; $script:AdminPreviousCard = $script:PreviousCard
    $script:AdminPanelItems = @($ui.panelTasks.Children | ForEach-Object {
        $num = $_.FindName('num'); $title = $_.FindName('title'); $text = $_.FindName('text')
        $heading = if ($title) { $title.Text } elseif ($text) { 'NOTE' } else { @($_.Child.Children[1].Children)[0].Text }
        "$(if ($num) { $num.Text + ' ' })$heading"
    })
    $script:AdminRunCards = @($script:Cards.Keys | Sort-Object)
    $script:AdminCliRow = $script:Cards['AzureCli']
    $script:AdminDomainNote = $script:DomainNote
    $script:AdminNoteIndex = $ui.panelTasks.Children.IndexOf($script:DomainNote)
}
Assert (($script:AdminPanelItems -join '|') -ceq '1 Configure Admin Station tools|2 Configure Admin Station networking|NOTE|3 Configure Admin Station identity - ContosoADM1|4 Windows Admin Center|5 Azure CLI|6 Monitor the Azure Local deployment|7 Download the Windows Server 2025 evaluation .ISO file|8 Download/verify the Windows Server 2025 evaluation .VHDX file|9 Download previous versions of Windows Server evaluation images' -and $script:AdminNoteIndex -eq 2) 'Admin console order: steps 1-2, the domain note, step 3, the Windows Admin Center card 4, the Azure CLI step 5, the troubleshooter card 6, the Server 2025 ISO card 7, the VHDX card 8, the older versions card 9.'
$prevWired = @($script:AdminPreviousImages.Keys | Where-Object { $c = $script:AdminPreviousImages[$_].Controls; $c.download.Name -eq "btnPrev$_" -and $c.progress.Name -eq "prog$_" -and $c.bar.Name -eq "bar$_" -and $c.progText.Name -eq "progText$_" })
Assert ($prevWired.Count -eq 5 -and $script:AdminPreviousCard.statusDetail -and $script:AdminPreviousCard.numBack) 'Card 9 wires each image to its own button, progress bar and line, with one status column for the card.'
$vhdCard = $script:AdminImageCards.Vhd.Card; $isoCard = $script:AdminImageCards.Iso.Card
Assert ($vhdCard.download.Name -eq 'btnVhdDownload' -and $vhdCard.fileName.Name -eq 'vhdFileName' -and $vhdCard.progress.Name -eq 'vhdProgress' -and $vhdCard.bar.Name -eq 'vhdBar' -and $vhdCard.progText.Name -eq 'vhdProgText' -and $vhdCard.statusDetail -and $isoCard.download.Name -eq 'btnIsoDownload' -and $isoCard.fileName.Name -eq 'isoFileName' -and $isoCard.bar.Name -eq 'isoBar' -and $script:AdminImageCards.Vhd.Timer.Interval.TotalSeconds -eq 1) 'Cards 7 and 8 are wired the same way: their own download button, file name in the text, progress bar and one-second timer.'
#The domain note: yellow until the domain is detected, then grey; it only changes colour and text, never a step's Run button
foreach ($name in 'Set-GuestDomainNote', 'Update-GuestDomainNote') {
    . ([scriptblock]::Create($ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)[0].Extent.Text))
}
& {
    $Brush = New-Object Windows.Media.BrushConverter
    $Here = 'C:\ISO'; $DCName = 'ContosoDC1'
    $script:DomainNote = $script:AdminDomainNote
    function Get-ALFGuestScriptConfig { param($Folder, $File, $Names) if ($script:ConfigFails) { throw 'Setting missing' }; $script:ConfigFile = $File; @{ DNSServer = '10.44.0.10'; DomainName = 'contosolab.local' } }
    function Get-ALFGuestDomainReady { param($DCName, $DCIP, $Domain) $script:DomainAsked = "$DCName|$DCIP|$Domain"; [pscustomobject]@{ Ready = $script:DomainReady; Detail = "detail $script:DomainReady" } }
    $note = $script:DomainNote
    $color = { param($brush) $brush.Color.ToString() }
    Assert ((& $color $note.Background) -eq '#FFFFF6D5' -and $note.FindName('text').Text -ceq 'Wait until ContosoDC1 has been configured with AD and DNS before continuing.') 'The domain note starts yellow with its text.'
    $script:ConfigFails = $false; $script:DomainReady = $true
    Update-GuestDomainNote
    Assert ((& $color $note.Background) -eq '#FFEDEBE9' -and (& $color $note.BorderBrush) -eq '#FFC8C6C4' -and $note.FindName('detail').Text -eq 'detail True' -and $script:DomainAsked -eq 'ContosoDC1|10.44.0.10|contosolab.local' -and $script:ConfigFile -eq '08adm.Admin-Configure.ps1') 'A detected domain turns the note grey, using the DC IP and domain from 08adm.'
    $script:DomainReady = $false
    Update-GuestDomainNote
    Assert ((& $color $note.Background) -eq '#FFFFF6D5' -and (& $color $note.FindName('text').Foreground) -eq '#FF5C4100' -and $note.FindName('detail').Text -eq 'detail False') 'When the domain is not found the note is yellow again.'
    $script:ConfigFails = $true
    Update-GuestDomainNote
    Assert ((& $color $note.Background) -eq '#FFFFF6D5' -and $note.FindName('detail').Text -match '^Cannot check the domain yet: Setting missing') 'If 08adm cannot be read the note stays yellow and says why.'
    $script:DomainNote = $null
    Update-GuestDomainNote
    Assert $true 'Consoles without the note skip the domain check.'
}
$refreshBody = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Refresh-GuestStatus' }, $true)[0].Extent.Text
$noteFns = @('Set-GuestDomainNote', 'Update-GuestDomainNote' | ForEach-Object { $fnName = $_; $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fnName }, $true)[0].Extent.Text }) -join "`n"
Assert ($refreshBody.Contains('Update-GuestDomainNote') -and $noteFns -notmatch 'IsEnabled|RunAllowed|\.run\b') 'Each refresh rechecks the domain, and the note code never touches a Run button.'
Assert (($script:AdminRunCards -join ',') -eq 'AzureCli,Identity,Network,Tools' -and $script:AdminCliRow.script.Text -eq '08adm.Admin-InstallAzureCli.ps1' -and $script:AdminCliRow.run.Content -eq 'Run' -and $script:AdminCliRow.open.Content -eq 'Open script') 'Azure CLI is a normal step card: Run and Open script on the right, its script named below the text.'
#The text a TextBlock shows; .Text is empty when it is built from Runs (cards 7 and 8 put the file name in a Run)
function Get-TestPlainText($TextBlock) { return (@($TextBlock.Inlines) | ForEach-Object { $_.Text }) -join '' }
$adminCards = [ordered]@{
    Wac    = @{ Xaml = $AdminWacXaml; Title = 'Windows Admin Center'; Buttons = 'btnWacWhatsNew', 'btnWacDownload', 'btnWacFolder'; Text = @('Windows Admin Center v2611 brings WAC A-mode and WAC V-mode together in the same installer.', 'Only WAC A-mode is intended for use with Azure Local. WAC V-mode is exclusively designed for use with Hyper-V failover clusters running in Windows Server.', 'Download the installer and install WAC A-mode.') }
    Deploy = @{ Xaml = $AdminDeployXaml; Title = 'Monitor the Azure Local deployment'; Buttons = @('btnDeployTroubleshooter'); Text = @('Once a deployment is started, progress of actions on the candidate nodes can be monitored with the "Azure Local Deployment Troubleshooter", which is exclusive to this lab environment. By monitoring the progress of the logs, you can confirm that the deployment is proceeding and quickly identify any steps that might be encountering issues.', 'This read-only tool does not change any setup steps.') }
    Iso    = @{ Xaml = $AdminIsoXaml; Title = 'Download the Windows Server 2025 evaluation .ISO file'; Buttons = 'btnIsoDownload', 'btnIsoPage', 'btnIsoFolder'; Text = @('The Windows Server 2025 evaluation install image (ISO, about 7.6 GB). Saved to C:\ISOimages with the published file name: ') }
    Vhd    = @{ Xaml = $AdminVhdXaml; Title = 'Download/verify the Windows Server 2025 evaluation .VHDX file'; Buttons = 'btnVhdDownload', 'btnVhdPage', 'btnVhdFolder', 'btnVhdShare'; Text = @('The Windows Server 2025 evaluation install image (VHDX, about 10.8 GB). Saved to C:\VHDimages with the published file name: ') }
    Previous = @{ Xaml = $AdminPreviousXaml; Title = 'Download previous versions of Windows Server evaluation images'; Buttons = 'btnPrevIso2022', 'btnPrevVhd2022', 'btnPrevIso2019', 'btnPrevVhd2019', 'btnPrevIso2016'; Text = @() }
}
foreach ($key in $adminCards.Keys) {
    $spec = $adminCards[$key]
    $cardRoot = [Windows.Markup.XamlReader]::Parse($spec.Xaml)
    $content = $cardRoot.Child.Children[1].Children
    $texts = @($content | Where-Object { $_ -is [Windows.Controls.TextBlock] } | ForEach-Object { Get-TestPlainText $_ })
    $buttons = @($spec.Buttons | ForEach-Object { $cardRoot.FindName($_) })
    Assert ($cardRoot.FindName('num') -and $texts[0] -eq $spec.Title -and (($texts | Select-Object -Skip 1) -join '|') -eq ($spec.Text -join '|') -and @($buttons | Where-Object { -not $_ }).Count -eq 0) "Admin card '$($spec.Title)' has its number, title, text and buttons."
    if ($key -eq 'Wac') {
        $positions = @($content | ForEach-Object { if ($_ -is [Windows.Controls.Button] -or $_ -is [Windows.Controls.ProgressBar] -or $_ -is [Windows.Controls.StackPanel]) { $_.Name } else { 'text' } })
        $statusColumn = $cardRoot.Child.Children[2]
        $rowNames = @($cardRoot.FindName('wacButtons').Children | ForEach-Object Name) -join ','
        Assert (($positions -join ',') -eq 'text,text,btnWacWhatsNew,text,text,wacButtons,wacProgress' -and $rowNames -eq 'btnWacDownload,btnWacFolder' -and $buttons[0].Content -match '2611' -and $buttons[1].Content -eq 'Download Windows Admin Center' -and $cardRoot.FindName('wacProgress').Visibility -eq 'Collapsed') 'WAC: what''s new after the first sentence, download after the A-mode text, with a hidden progress bar under it.'
        Assert ($buttons[2].Content -eq 'Open Downloads Folder' -and $buttons[2].Visibility -eq 'Collapsed' -and "$($buttons[2].ToolTip)" -match 'installer selected') 'Open Downloads Folder sits right of the download button, hidden until the installer is downloaded.'
        $buttons[2].Visibility = 'Visible'
        Assert ([Windows.Controls.Grid]::GetColumn($statusColumn) -eq 2 -and $cardRoot.FindName('status') -and $cardRoot.FindName('statusDetail') -and $cardRoot.FindName('numBack')) 'WAC card has a status column on the right, like the step cards.'
    }
    if ($key -eq 'Cli') { Assert ($buttons[0].Content -match 'Azure CLI \(winget\)') 'Azure CLI card installs with winget.' }
    if ($key -eq 'Deploy') { Assert ($buttons[0].Content -eq 'Open deployment troubleshooter' -and "$($buttons[0].ToolTip)" -match 'remoting') 'The deployment card opens the remote deployment troubleshooter.' }
    if ($key -eq 'Iso') {
        Assert ((($buttons | ForEach-Object Content) -join '|') -eq 'Download|Open page|Open C:\ISOimages' -and "$($buttons[0].ToolTip)" -match 'BITS into C:\\ISOimages' -and $cardRoot.FindName('isoFileName') -is [Windows.Documents.Run] -and $cardRoot.FindName('isoProgress').Visibility -eq 'Collapsed' -and $cardRoot.FindName('isoBar') -and $cardRoot.FindName('isoProgText') -and $cardRoot.FindName('status') -and $cardRoot.FindName('numBack')) 'Card 7 has Download, Open page and Open C:\ISOimages, the file name at the end of its text, a hidden progress bar and line, and a status column.'
    }
    if ($key -eq 'Previous') {
        $rows = @('row2022', 'row2019', 'row2016' | ForEach-Object { $row = $cardRoot.FindName($_); "$($row.Children[0].Text)=" + ((@($row.Children | Select-Object -Skip 1) | ForEach-Object Content) -join '/') })
        Assert (($rows -join '|') -ceq 'Windows Server 2022=Download .ISO/Download .VHD|Windows Server 2019=Download .ISO/Download .VHD|Windows Server 2016=Download .ISO' -and "$($buttons[1].ToolTip)" -match '\.vhd \(the older format\), not a \.vhdx' -and "$($buttons[4].ToolTip)" -match 'no virtual disk for 2016' -and @('Iso2022', 'Vhd2022', 'Iso2019', 'Vhd2019', 'Iso2016' | Where-Object { $cardRoot.FindName("prog$_").Visibility -ne 'Collapsed' }).Count -eq 0 -and [Windows.Controls.Grid]::GetColumn($cardRoot.FindName('status').Parent) -eq 2) 'Card 9 rows: 2022 and 2019 with Download .ISO / Download .VHD, 2016 with Download .ISO only; the .VHD buttons say it is not a .VHDX; hidden progress bars; status column on the right.'
    }
            if ($key -eq 'Vhd') {
        Assert ((($buttons | ForEach-Object Content) -join '|') -eq 'Download|Open page|Open C:\VHDimages|Create C:\VHDimages share' -and "$($buttons[3].ToolTip)" -match 'Authenticated Users can read it, Administrators have full control' -and $cardRoot.FindName('vhdFileName') -is [Windows.Documents.Run] -and $cardRoot.FindName('vhdProgress').Visibility -eq 'Collapsed' -and [Windows.Controls.Grid]::GetColumn($cardRoot.FindName('status').Parent) -eq 2) 'Card 8 looks like card 7 plus Create C:\VHDimages share: the same buttons, file name in the text, hidden progress bar and status column on the right.'
    }
    $cardRoot.SetValue([Windows.Documents.TextElement]::FontFamilyProperty, [Windows.Media.FontFamily]::new('Segoe UI'))
    $cardRoot.SetValue([Windows.Documents.TextElement]::FontSizeProperty, [double]15)
    foreach ($width in 960, 1236) {
        $cardRoot.Measure([Windows.Size]::new($width, [double]::PositiveInfinity))
        $cardRoot.Arrange([Windows.Rect]::new(0, 0, $width, $cardRoot.DesiredSize.Height))
        $cardRoot.UpdateLayout()
        Assert ($cardRoot.DesiredSize.Height -le 260) "Admin card '$($spec.Title)' stays compact."
        foreach ($control in $buttons) {
            $bounds = $control.TransformToAncestor($cardRoot).TransformBounds([Windows.Rect]::new($control.RenderSize))
            Assert ($bounds.Left -ge 0 -and $bounds.Right -le $width -and $bounds.Width -gt 0) 'Admin card buttons stay inside the available width.'
        }
    }
}
$adminWait = [Windows.Markup.XamlReader]::Parse($AdminWaitXaml)
Assert ($adminWait.FindName('text') -is [Windows.Controls.TextBlock] -and $source.Contains('if ($task.NoteAfter)')) 'A note can follow a setup card.'
#Step 4 installer download: BITS is mocked; the card's status, progress bar and button follow the job
$wacStart = $source.IndexOf('$WacJobName  =')
$wacEnd = $source.IndexOf('function Update-GuestDisplayButtons', $wacStart)
& {
    . ([scriptblock]::Create($source.Substring($wacStart, $wacEnd - $wacStart)))
    $WacMinBytes = 1KB
    $AdminLinks = @{ WacDownload = 'https://aka.ms/DownloadWAC' }
    $downloads = Join-Path ([IO.Path]::GetTempPath()) ('alf-wacdl-' + [guid]::NewGuid().ToString('N'))
    [void](New-Item -ItemType Directory -Path $downloads)
    $wacRoot = [Windows.Markup.XamlReader]::Parse($AdminWacXaml)
    $script:WacCard = @{ numBack = $wacRoot.FindName('numBack'); status = $wacRoot.FindName('status'); statusDetail = $wacRoot.FindName('statusDetail'); download = $wacRoot.FindName('btnWacDownload'); folder = $wacRoot.FindName('btnWacFolder'); progress = $wacRoot.FindName('wacProgress') }
    $script:WacTimer = $null
    $script:Job = $null; $script:WacLogs = @()
    function Write-GuestLog([string]$Text) { $script:WacLogs += $Text }
    function Get-ALFDownloadsFolder { $downloads }
    function Resolve-GuestDownloadName { param($Url, $Fallback) 'WindowsAdminCenter2611.exe' }
    function Start-BitsTransfer { param($Source, $Destination, [switch]$Asynchronous, $Priority, $DisplayName, $ErrorAction) $script:BitsArgs = "$Source|$Destination|$Priority|$DisplayName"; $script:Job = [pscustomobject]@{ JobId = [guid]::NewGuid(); JobState = 'Connecting'; BytesTransferred = 0; BytesTotal = [uint64]::MaxValue; ErrorDescription = ''; DisplayName = $DisplayName; CreationTime = Get-Date; FileList = @([pscustomobject]@{ LocalName = $Destination }) }; $script:Job }
    function Get-BitsTransfer { param($JobId, $ErrorAction) $script:Job }
    function Complete-BitsTransfer { param($BitsJob) [IO.File]::WriteAllBytes($script:WacDownload.Temp, [byte[]]::new($script:JobBytes)); $script:Job = $null }
    function Remove-BitsTransfer { param($BitsJob, $ErrorAction) $script:Job = $null }
    function Resume-BitsTransfer { param($BitsJob, [switch]$Asynchronous) }
    function Start-Process { param($FilePath, $ArgumentList, $ErrorAction) $script:Opened = "$FilePath $ArgumentList" }
    try {
        $color = { param($brush) $brush.Color.ToString() }
        Update-GuestWacCard
        Assert ($script:WacCard.status.Text -eq 'Not started' -and $script:WacCard.statusDetail.Text -eq 'Not downloaded (optional).' -and $script:WacCard.download.Content -eq 'Download Windows Admin Center' -and $script:WacCard.folder.Visibility -eq 'Collapsed') 'Before downloading, step 4 says the installer is not downloaded.'
        Invoke-GuestWacButton
        $dest = Join-Path $downloads 'WindowsAdminCenter2611.exe'
        Assert ($script:BitsArgs -eq "https://aka.ms/DownloadWAC|$dest.download|Foreground|ALF: Windows Admin Center installer" -and $script:WacCard.status.Text -eq 'Downloading' -and $script:WacCard.statusDetail.Text -eq 'Connecting...' -and $script:WacCard.download.Content -eq 'Stop download' -and $script:WacCard.progress.Visibility -eq 'Visible' -and $script:WacCard.progress.IsIndeterminate) 'Download starts a BITS job into Downloads under a temporary name, and the card shows it is connecting.'
        $script:Job.JobState = 'Transferring'; $script:Job.BytesTransferred = 50MB; $script:Job.BytesTotal = [uint64]200MB
        Update-GuestWacCard
        Assert ($script:WacCard.statusDetail.Text -eq '25 % (50 of 200 MB)' -and $script:WacCard.progress.Value -eq 25 -and -not $script:WacCard.progress.IsIndeterminate -and $script:WacCard.folder.Visibility -eq 'Collapsed') 'While downloading, the card shows the percentage and the progress bar moves.'
        $script:Job.JobState = 'Transferred'; $script:JobBytes = 2KB
        Update-GuestWacCard
        Assert ((Test-Path -LiteralPath $dest) -and -not (Test-Path -LiteralPath "$dest.download") -and $script:WacCard.status.Text -eq 'Done' -and $script:WacCard.statusDetail.Text -eq 'WindowsAdminCenter2611.exe (0 MB) in Downloads' -and (& $color $script:WacCard.numBack.Background) -eq '#FF107C10' -and $script:WacCard.download.Content -eq 'Download Windows Admin Center' -and $script:WacCard.progress.Visibility -eq 'Collapsed') 'A finished download gets its real name and step 4 turns Done (green number).'
                Assert ($script:WacCard.folder.Visibility -eq 'Visible') 'Open Downloads Folder appears once the installer is downloaded.'
                Open-GuestWacFolder
                Assert ($script:Opened -eq "explorer.exe /select,`"$dest`"") 'Open Downloads Folder opens File Explorer with the installer selected.'
        Remove-Item -LiteralPath $dest
                Open-GuestWacFolder
                Assert ($script:Opened -eq "explorer.exe `"$downloads`"") 'Without the installer it simply opens the Downloads folder.'
        Start-GuestWacDownload
        $script:Job.JobState = 'Error'; $script:Job.ErrorDescription = 'The server returned HTTP 404.'
        Update-GuestWacCard
        Assert ($script:WacCard.status.Text -eq 'Failed' -and $script:WacCard.statusDetail.Text -eq 'BITS stopped: The server returned HTTP 404.' -and -not $script:WacDownload -and $script:WacLogs[-1] -match 'download it in the browser: https://aka.ms/DownloadWAC') 'A BITS error marks step 4 Failed and logs the browser link.'
        Start-GuestWacDownload
        $script:Job.JobState = 'Transferred'; $script:JobBytes = 100
        Update-GuestWacCard
        Assert ($script:WacCard.status.Text -eq 'Failed' -and $script:WacCard.statusDetail.Text -match 'web page, not the installer' -and -not (Test-Path -LiteralPath $dest) -and -not (Test-Path -LiteralPath "$dest.download")) 'A tiny download is a web page: it is deleted and step 4 says so.'
        Start-GuestWacDownload
        $script:WacDownload = $null
        Resume-GuestWacDownload
        Assert ($script:WacDownload.Dest -eq $dest -and $script:WacLogs[-1] -match 'already running') 'A download still running in BITS is picked up when the console opens again.'
    }
    finally { Microsoft.PowerShell.Management\Remove-Item -LiteralPath $downloads -Recurse -Force }
}
#Steps 7 and 8, Server 2025 ISO and VHDX downloads: BITS is mocked; the cards follow the job like Host Console step 2
$imageStart = $source.IndexOf('#========== ADMIN STEPS 7, 8 AND 9')
$imageEnd = $source.IndexOf('function Update-GuestDisplayButtons', $imageStart)
& {
    $AdminLinks = @{ ServerIso = 'https://go.microsoft.com/fwlink/?linkid=2345730'; ServerIsoPage = 'https://www.microsoft.com/en-us/evalcenter/download-windows-server-2025'; ServerVhd = 'https://go.microsoft.com/fwlink/?linkid=2345826'
                     Server2022Iso = 'https://example.test/2022iso'; Server2022Vhd = 'https://example.test/2022vhd'; Server2019Iso = 'https://example.test/2019iso'; Server2019Vhd = 'https://example.test/2019vhd'; Server2016Iso = 'https://example.test/2016iso' }
    . ([scriptblock]::Create($source.Substring($imageStart, $imageEnd - $imageStart)))
    Assert ($GuestImages.Iso.Folder -eq 'C:\ISOimages' -and $GuestImages.Vhd.Folder -eq 'C:\VHDimages' -and $GuestImages.Vhd.Extension -eq 'vhdx' -and $GuestImages.Vhd.Url -eq $AdminLinks.ServerVhd -and $VhdShareName -eq 'VHDimages') 'Step 7 saves the ISO in C:\ISOimages; step 8 the VHDX in C:\VHDimages (where Host Console step 8 copies it), shared as VHDimages.'
    $prevSummary = @($PreviousImages.Keys | ForEach-Object { $p = $PreviousImages[$_]; "$_=$($p.Kind)|$($p.Extension)|$($p.Folder)|$($p.Url)|$([IO.Path]::GetExtension($p.Fallback))" }) -join ';'
    Assert ($prevSummary -ceq 'Iso2022=ISO|iso|C:\ISOimages|https://example.test/2022iso|.iso;Vhd2022=VHD|vhd|C:\VHDimages|https://example.test/2022vhd|.vhd;Iso2019=ISO|iso|C:\ISOimages|https://example.test/2019iso|.iso;Vhd2019=VHD|vhd|C:\VHDimages|https://example.test/2019vhd|.vhd;Iso2016=ISO|iso|C:\ISOimages|https://example.test/2016iso|.ISO') 'Step 9 saves ISOs in C:\ISOimages and the 2022 and 2019 virtual disks as .vhd (not .vhdx) in C:\VHDimages; 2016 has an ISO only.'
    $iso = $GuestImages.Iso
    $iso.MinBytes = 1KB; $iso.FreeBytes = 1KB
    $iso.Folder = Join-Path ([IO.Path]::GetTempPath()) ('alf-isodl-' + [guid]::NewGuid().ToString('N'))
    $isoRoot = [Windows.Markup.XamlReader]::Parse($AdminIsoXaml)
    $iso.Card = @{ numBack = $isoRoot.FindName('numBack'); status = $isoRoot.FindName('status'); statusDetail = $isoRoot.FindName('statusDetail'); download = $isoRoot.FindName('btnIsoDownload'); fileName = $isoRoot.FindName('isoFileName'); progress = $isoRoot.FindName('isoProgress'); bar = $isoRoot.FindName('isoBar'); progText = $isoRoot.FindName('isoProgText') }
    $script:Job = $null; $script:ImageLogs = @()
    $isoName = '26100.32230.260111-0550.lt_release_svc_refresh_SERVER_EVAL_x64FRE_en-us.iso'
    $script:DownloadName = $isoName
    function Write-GuestLog([string]$Text) { $script:ImageLogs += $Text }
    function Resolve-GuestDownloadName { param($Url, $Fallback, $Extensions) $script:NameArgs = "$Url|$($Extensions -join ',')"; $script:DownloadName }
    function Start-BitsTransfer { param($Source, $Destination, [switch]$Asynchronous, $Priority, $DisplayName, $ErrorAction) $script:BitsArgs = "$Source|$Destination|$Priority|$DisplayName"; $script:Job = [pscustomobject]@{ JobId = [guid]::NewGuid(); JobState = 'Connecting'; BytesTransferred = 0; BytesTotal = [uint64]::MaxValue; ErrorDescription = ''; DisplayName = $DisplayName; CreationTime = Get-Date; FileList = @([pscustomobject]@{ LocalName = $Destination }) }; $script:Job }
    function Get-BitsTransfer { param($JobId, $ErrorAction) $script:Job }
    function Complete-BitsTransfer { param($BitsJob) [IO.File]::WriteAllBytes($script:Job.FileList[0].LocalName, [byte[]]::new($script:JobBytes)); $script:Job = $null }
    function Remove-BitsTransfer { param($BitsJob, $ErrorAction) $script:Job = $null }
    function Resume-BitsTransfer { param($BitsJob, [switch]$Asynchronous) }
    function Start-Process { param($FilePath, $ArgumentList, $ErrorAction) $script:Opened = "$FilePath $ArgumentList" }
    $vhd = $GuestImages.Vhd
    try {
        $color = { param($brush) $brush.Color.ToString() }
        $isoText = $isoRoot.FindName('isoText')
        Update-GuestImageCard $iso
        Assert ($iso.Card.status.Text -eq 'Not started' -and $iso.Card.statusDetail.Text -ceq "Folder $($iso.Folder): missing`nServer 2025 ISO: missing" -and (Get-TestPlainText $isoText) -ceq "The Windows Server 2025 evaluation install image (ISO, about 7.6 GB). Saved to C:\ISOimages with the published file name: $isoName" -and $iso.Card.download.Content -eq 'Download' -and $iso.Card.progress.Visibility -eq 'Collapsed') 'Before downloading, step 7 shows the published file name in its text and Folder/ISO missing on the right.'
        $script:ImageLogs = @(); $script:Opened = $null
        Open-GuestImageFolder $iso
        Assert (-not $script:Opened -and $script:ImageLogs[-1] -match "doesn't exist yet - Download creates it\.$") 'Open C:\ISOimages explains when the folder does not exist yet.'
        Invoke-GuestImageButton $iso
        $dest = Join-Path $iso.Folder $isoName
        Assert ((Test-Path -LiteralPath $iso.Folder) -and $script:BitsArgs -eq "https://go.microsoft.com/fwlink/?linkid=2345730|$dest.download|Foreground|ALF: Windows Server 2025 evaluation ISO" -and $script:NameArgs -eq 'https://go.microsoft.com/fwlink/?linkid=2345730|iso' -and $iso.Card.status.Text -eq 'Downloading' -and $iso.Card.statusDetail.Text -ceq "Folder $($iso.Folder): created`nServer 2025 ISO: downloading" -and $iso.Card.download.Content -eq 'Cancel' -and $iso.Card.progress.Visibility -eq 'Visible' -and $iso.Card.bar.IsIndeterminate -and $iso.Card.progText.Text -eq 'Connecting...') 'Download creates C:\ISOimages, starts a BITS job under Microsoft''s ISO name (.download until complete) and the button becomes Cancel.'
        Open-GuestImageFolder $iso
        Assert ($script:Opened -eq "explorer.exe `"$($iso.Folder)`"") 'Open C:\ISOimages opens the folder in File Explorer.'
        $script:Job.JobState = 'Transferring'; $script:Job.BytesTransferred = 1GB; $script:Job.BytesTotal = [uint64]4GB
        Update-GuestImageCard $iso
        $iso.Download.LastTime = (Get-Date).AddSeconds(-10); $iso.Download.Speed = 0.0
        $script:Job.BytesTransferred = 1GB + 100MB
        Update-GuestImageCard $iso
        Assert ($iso.Card.statusDetail.Text -ceq "Folder $($iso.Folder): created`nServer 2025 ISO: downloading 27 %" -and [math]::Round($iso.Card.bar.Value) -eq 27 -and -not $iso.Card.bar.IsIndeterminate -and $iso.Card.progText.Text -match '^1\.10 GB of 4\.00 GB   -   about \d+ (s|min) left   -   \d+ MB/s$') 'While downloading, the card shows the percentage, size, time left and speed like Host Console step 2.'
        $script:Job.JobState = 'Transferred'; $script:JobBytes = 2KB
        Update-GuestImageCard $iso
        Assert ((Test-Path -LiteralPath $dest) -and -not (Test-Path -LiteralPath "$dest.download") -and $iso.Card.status.Text -eq 'Done' -and $iso.Card.statusDetail.Text -ceq "Folder $($iso.Folder): created`nServer 2025 ISO: created" -and $iso.Card.fileName.Text -eq $isoName -and (& $color $iso.Card.numBack.Background) -eq '#FF107C10' -and $iso.Card.download.Content -eq 'Download' -and $iso.Card.download.IsEnabled -and $iso.Card.progress.Visibility -eq 'Collapsed') 'A finished download gets its real name in C:\ISOimages and step 7 turns Done (green number); Download stays available.'
        Remove-Item -LiteralPath $dest
        Start-GuestImageDownload $iso
        $script:Job.JobState = 'Error'; $script:Job.ErrorDescription = 'The server returned HTTP 404.'
        Update-GuestImageCard $iso
        Assert ($iso.Card.status.Text -eq 'Failed' -and $iso.Card.statusDetail.Text -ceq "Folder $($iso.Folder): created`nServer 2025 ISO: failed - see the log" -and $iso.Error -eq 'BITS stopped: The server returned HTTP 404.' -and -not $iso.Download -and $script:ImageLogs[-1] -match "HTTP 404.*Open page") 'A BITS error marks step 7 Failed; the log has the reason and points to Open page.'
        Start-GuestImageDownload $iso
        $script:Job.JobState = 'Transferred'; $script:JobBytes = 100
        Update-GuestImageCard $iso
        Assert ($iso.Card.status.Text -eq 'Failed' -and $iso.Error -match 'web page, not the ISO' -and -not (Test-Path -LiteralPath $dest) -and -not (Test-Path -LiteralPath "$dest.download")) 'A tiny download is a web page: it is deleted and step 7 says so.'
        $iso.FreeBytes = [int64]::MaxValue
        $script:BitsArgs = ''
        Start-GuestImageDownload $iso
        Assert (-not $script:BitsArgs -and $iso.Error -match '^Only .* GB free on .*; the ISO needs about') 'Without enough free space the download does not start and step 7 says how much is needed.'
        $iso.FreeBytes = 1KB
        Start-GuestImageDownload $iso
        $iso.Download = $null
        Resume-GuestImageDownload $iso
        Assert ($iso.Download.Dest -eq $dest -and $script:ImageLogs[-1] -match 'already running') 'A download still running in BITS is picked up when the console opens again.'
        Stop-GuestImageDownload $iso 'test'
        [IO.File]::WriteAllBytes((Join-Path $iso.Folder 'older.iso'), [byte[]]::new(2KB))
        [IO.File]::WriteAllBytes((Join-Path $iso.Folder 'partial.iso.download'), [byte[]]::new(4KB))
        [IO.File]::WriteAllBytes((Join-Path $iso.Folder 'tiny.iso'), [byte[]]::new(10))
        [IO.File]::WriteAllBytes((Join-Path $iso.Folder 'other.vhdx'), [byte[]]::new(8KB))
        Assert ((Get-ALFGuestImageFile $iso.Folder 'iso' 1KB).Name -eq 'older.iso' -and (Get-ALFGuestImageFile $iso.Folder 'vhdx' 1KB).Name -eq 'other.vhdx' -and $null -eq (Get-ALFGuestImageFile (Join-Path $iso.Folder 'missing') 'iso' 1KB)) 'Only a complete image with the right extension and at least the minimum size counts; an unfinished .download or a tiny file does not.'

        #Step 8: the VHDX in C:\VHDimages and the VHDimages share. The SMB cmdlets are mocked.
        $vhd.MinBytes = 1KB; $vhd.FreeBytes = 1KB
        $vhd.Folder = Join-Path ([IO.Path]::GetTempPath()) ('alfv' + [guid]::NewGuid().ToString('N').Substring(0, 8))   #short: the VHDX name is 99 characters
        $vhdRoot = [Windows.Markup.XamlReader]::Parse($AdminVhdXaml)
        $vhd.Card = @{ numBack = $vhdRoot.FindName('numBack'); status = $vhdRoot.FindName('status'); statusDetail = $vhdRoot.FindName('statusDetail'); download = $vhdRoot.FindName('btnVhdDownload'); fileName = $vhdRoot.FindName('vhdFileName'); progress = $vhdRoot.FindName('vhdProgress'); bar = $vhdRoot.FindName('vhdBar'); progText = $vhdRoot.FindName('vhdProgText') }
        $vhdButtons = @('btnVhdDownload', 'btnVhdPage', 'btnVhdFolder', 'btnVhdShare' | ForEach-Object { $vhdRoot.FindName($_) })
        $readers = Get-GuestAccountName 'S-1-5-11'; $admins = Get-GuestAccountName 'S-1-5-32-544'
        $unc = "\\$env:COMPUTERNAME\VHDimages"
        $global:SmbShare = $null; $global:SmbAccess = @(); $global:SmbCalls = @()
        function Get-SmbShare { param($Name, $ErrorAction) $global:SmbShare }
        function Get-SmbShareAccess { param($Name, $ErrorAction) $global:SmbAccess }
        function New-SmbShare { param($Name, $Path, $ReadAccess, $FullAccess, $Description, $ErrorAction)
            $global:SmbCalls += "New|$Name|$Path|$ReadAccess|$FullAccess"
            $global:SmbShare = [pscustomobject]@{ Name = $Name; Path = $Path }
            $global:SmbAccess = @([pscustomobject]@{ AccountName = $ReadAccess; AccessControlType = 'Allow'; AccessRight = 'Read' }, [pscustomobject]@{ AccountName = $FullAccess; AccessControlType = 'Allow'; AccessRight = 'Full' }) }
        function Grant-SmbShareAccess { param($Name, $AccountName, $AccessRight, [switch]$Force, $ErrorAction)
            $global:SmbCalls += "Grant|$Name|$AccountName|$AccessRight"
            $global:SmbAccess += [pscustomobject]@{ AccountName = $AccountName; AccessControlType = 'Allow'; AccessRight = $AccessRight } }
        $vhdName = '26100.1742.amd64fre.ge_release_svc_refresh.240906-0331_server_serverdatacentereval_en-us.vhdx'
        $allEnabled = { @($vhdButtons | Where-Object { -not $_.IsEnabled }).Count -eq 0 }
        Update-GuestImageCard $vhd
        Assert ($vhd.Card.status.Text -eq 'Not started' -and $vhd.Card.statusDetail.Text -ceq "Folder $($vhd.Folder): missing`nServer 2025 VHDX: missing`nShare ${unc}: missing" -and (Get-TestPlainText $vhdRoot.FindName('vhdText')) -ceq "The Windows Server 2025 evaluation install image (VHDX, about 10.8 GB). Saved to C:\VHDimages with the published file name: $vhdName" -and (& $allEnabled)) 'Before anything, step 8 shows the published VHDX name in its text and Folder/VHDX/Share missing on the right, like step 7.'
        [void](New-Item -ItemType Directory -Path $vhd.Folder)
        [IO.File]::WriteAllBytes((Join-Path $vhd.Folder $vhdName), [byte[]]::new(2KB))
        Update-GuestImageCard $vhd
        Assert ($vhd.Card.status.Text -eq 'Not started' -and $vhd.Card.statusDetail.Text -ceq "Folder $($vhd.Folder): created`nServer 2025 VHDX: created`nShare ${unc}: missing" -and $vhd.Card.fileName.Text -eq $vhdName -and (& $allEnabled)) 'A VHDX already copied in by the Host Console shows as created; all buttons stay available.'
        New-GuestVhdShare
        Assert (($global:SmbCalls -join ';') -eq "New|VHDimages|$($vhd.Folder)|$readers|$admins" -and $vhd.Card.status.Text -eq 'Done' -and $vhd.Card.statusDetail.Text -ceq "Folder $($vhd.Folder): created`nServer 2025 VHDX: created`nShare ${unc}: created" -and (& $color $vhd.Card.numBack.Background) -eq '#FF107C10' -and (& $allEnabled) -and $script:ImageLogs[-1] -match "^Created the share .*$([regex]::Escape($readers)) can read, $([regex]::Escape($admins)) have full control") 'Create share shares C:\VHDimages as VHDimages (Authenticated Users read, Administrators full control); with the VHDX there step 8 is Done and the buttons stay available.'
        New-GuestVhdShare
        Assert ($global:SmbCalls.Count -eq 1 -and $script:ImageLogs[-1] -match 'already set up') 'Create share on a share that is already set up changes nothing and says so.'
        $global:SmbCalls = @()
        $global:SmbAccess = @($global:SmbAccess | Where-Object AccessRight -eq 'Full')
        Update-GuestImageCard $vhd
        Assert ($vhd.Card.status.Text -eq 'Needs attention' -and $vhd.Card.statusDetail.Text -match "`nShare $([regex]::Escape($unc)): created, access incomplete$") 'A share that Authenticated Users cannot read needs attention.'
        New-GuestVhdShare
        Assert (($global:SmbCalls -join ';') -eq "Grant|VHDimages|$readers|Read" -and $vhd.Card.status.Text -eq 'Done') 'Create share on an existing share only adds the missing access.'
        $global:SmbCalls = @()
        $global:SmbShare = [pscustomobject]@{ Name = 'VHDimages'; Path = 'D:\Other' }
        Update-GuestImageCard $vhd
        Assert ($vhd.Card.status.Text -eq 'Needs attention' -and $vhd.Card.statusDetail.Text -match 'Share .*: used for D:\\Other$') 'A VHDimages share of another folder needs attention.'
        New-GuestVhdShare
        Assert ($global:SmbCalls.Count -eq 0 -and $vhd.Card.status.Text -eq 'Failed' -and $vhd.Card.statusDetail.Text -match 'Share .*: failed - see the log$' -and $script:ImageLogs[-1] -match 'Could not create the share: .*\(D:\\Other\).*Remove-SmbShare -Name VHDimages') 'Create share does not take over another folder''s share; it fails and the log says how to remove it.'
        $script:VhdShareError = ''
        $global:SmbShare = $null
        Remove-Item -LiteralPath (Join-Path $vhd.Folder $vhdName)
        $script:DownloadName = $vhdName
        Invoke-GuestImageButton $vhd
        $vhdDest = Join-Path $vhd.Folder $vhdName
        Assert ($script:BitsArgs -eq "https://go.microsoft.com/fwlink/?linkid=2345826|$vhdDest.download|Foreground|ALF: Windows Server 2025 evaluation VHDX" -and $script:NameArgs -eq 'https://go.microsoft.com/fwlink/?linkid=2345826|vhdx' -and $vhd.Card.status.Text -eq 'Downloading' -and $vhd.Card.statusDetail.Text -ceq "Folder $($vhd.Folder): created`nServer 2025 VHDX: downloading`nShare ${unc}: missing" -and $vhd.Card.download.Content -eq 'Cancel' -and $vhd.Card.progress.Visibility -eq 'Visible') 'Without the VHDX, Download starts a BITS job for Microsoft''s VHDX into C:\VHDimages, and the button becomes Cancel.'
        $script:Job.JobState = 'Transferred'; $script:JobBytes = 2KB
        Update-GuestImageCard $vhd
        Assert ((Test-Path -LiteralPath $vhdDest) -and $vhd.Card.status.Text -eq 'Not started' -and $vhd.Card.statusDetail.Text -match 'Server 2025 VHDX: created' -and $vhd.Card.download.Content -eq 'Download' -and (& $allEnabled) -and $vhd.Card.progress.Visibility -eq 'Collapsed') 'Once downloaded, the VHDX shows as created and Download stays available.'
        Open-GuestImageFolder $vhd
        Assert ($script:Opened -eq "explorer.exe `"$($vhd.Folder)`"") 'Open C:\VHDimages opens the folder in File Explorer.'

        #Step 9: older versions share the two folders, so each card must count only its own version's files
        $prevRoot = [Windows.Markup.XamlReader]::Parse($AdminPreviousXaml)
        $script:PreviousCard = @{ numBack = $prevRoot.FindName('numBack'); status = $prevRoot.FindName('status'); statusDetail = $prevRoot.FindName('statusDetail') }
        foreach ($key in $PreviousImages.Keys) {
            $p = $PreviousImages[$key]
            $p.Folder = if ($p.Kind -eq 'ISO') { $iso.Folder } else { $vhd.Folder }
            $p.MinBytes = 1KB; $p.FreeBytes = 1KB
            $p.Controls = @{ download = $prevRoot.FindName("btnPrev$key"); progress = $prevRoot.FindName("prog$key"); bar = $prevRoot.FindName("bar$key"); progText = $prevRoot.FindName("progText$key") }
        }
        foreach ($name in 'older.iso', 'tiny.iso', 'other.vhdx') { Remove-Item -LiteralPath (Join-Path $iso.Folder $name) -ErrorAction SilentlyContinue }
        Update-GuestPreviousCard
        Assert ($script:PreviousCard.status.Text -eq 'Not started' -and $script:PreviousCard.statusDetail.Text -ceq "Server 2022 ISO: missing`nServer 2022 VHD: missing`nServer 2019 ISO: missing`nServer 2019 VHD: missing`nServer 2016 ISO: missing" -and $PreviousImages.Vhd2022.Controls.download.Content -eq 'Download .VHD' -and $PreviousImages.Iso2016.Controls.download.Content -eq 'Download .ISO') 'Card 9 starts with one missing line per image and Download .ISO / Download .VHD buttons.'
        $vhd2022Name = '20348.169.amd64fre.fe_release_svc_refresh.210806-2348_server_serverdatacentereval_en-us.vhd'
        $script:DownloadName = $vhd2022Name
        Invoke-GuestImageButton $PreviousImages.Vhd2022
        $vhd2022Dest = Join-Path $vhd.Folder $vhd2022Name
        Assert ($script:BitsArgs -eq "https://example.test/2022vhd|$vhd2022Dest.download|Foreground|ALF: Windows Server 2022 evaluation VHD" -and $script:NameArgs -eq 'https://example.test/2022vhd|vhd' -and $script:PreviousCard.status.Text -eq 'Downloading' -and $script:PreviousCard.statusDetail.Text -match "`nServer 2022 VHD: downloading`n" -and $PreviousImages.Vhd2022.Controls.download.Content -eq 'Cancel' -and $PreviousImages.Vhd2022.Controls.progress.Visibility -eq 'Visible' -and $PreviousImages.Vhd2022.Controls.progText.Text -eq 'VHD: Connecting...' -and $PreviousImages.Iso2022.Controls.progress.Visibility -eq 'Collapsed') 'Download .VHD starts a BITS job for the 2022 .vhd into C:\VHDimages; only that image''s button becomes Cancel and only its progress bar shows.'
        $script:Job.JobState = 'Transferred'; $script:JobBytes = 2KB
        Update-GuestPreviousCard
        Assert ((Test-Path -LiteralPath $vhd2022Dest) -and $script:PreviousCard.status.Text -eq '1 of 5 downloaded' -and $script:PreviousCard.statusDetail.Text -match "`nServer 2022 VHD: created`n" -and $PreviousImages.Vhd2022.Controls.download.Content -eq 'Download .VHD' -and $PreviousImages.Vhd2022.Controls.progress.Visibility -eq 'Collapsed') 'A finished download shows as created, and the card counts how many of the five are there.'
        [IO.File]::WriteAllBytes((Join-Path $iso.Folder 'SERVER_EVAL_x64FRE_en-us.iso'), [byte[]]::new(2KB))
        [IO.File]::WriteAllBytes((Join-Path $iso.Folder '17763.3650.221105-1748.rs5_release_svc_refresh_SERVER_EVAL_x64FRE_en-us.iso'), [byte[]]::new(2KB))
        [IO.File]::WriteAllBytes((Join-Path $iso.Folder 'Windows_Server_2016_Datacenter_EVAL_en-us_14393_refresh.ISO'), [byte[]]::new(2KB))
        Remove-Item -LiteralPath $vhdDest
        Update-GuestPreviousCard
        $isoState = Get-GuestImageFileState $iso; $vhdState = Get-GuestImageFileState $vhd
        Assert ($script:PreviousCard.statusDetail.Text -ceq "Server 2022 ISO: created`nServer 2022 VHD: created`nServer 2019 ISO: created`nServer 2019 VHD: missing`nServer 2016 ISO: created" -and $script:PreviousCard.status.Text -eq '4 of 5 downloaded' -and $isoState.Word -eq 'missing' -and $vhdState.Word -eq 'missing') 'Each version counts only its own file: older ISOs and the 2022 .vhd are not taken for the 2025 ISO or VHDX, and the 2019 ISO is not taken for 2022.'
        [IO.File]::WriteAllBytes((Join-Path $vhd.Folder '17763.737.amd64fre.rs5_release_svc_refresh.190906-2324_server_serverdatacentereval_en-us_1.vhd'), [byte[]]::new(2KB))
        Update-GuestPreviousCard
        Assert ($script:PreviousCard.status.Text -eq 'Done' -and (& $color $script:PreviousCard.numBack.Background) -eq '#FF107C10') 'With all five older images there, card 9 is Done (green number).'
    }
    finally {
        foreach ($folder in $iso.Folder, $vhd.Folder) { if ($folder -and (Test-Path -LiteralPath $folder)) { Microsoft.PowerShell.Management\Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue } }
        Remove-Variable -Name SmbShare, SmbAccess, SmbCalls -Scope Global -ErrorAction SilentlyContinue
    }
}
foreach ($name in 'Open-GuestLink','Start-GuestDeploymentTroubleshooter') {
    $definition = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)[0]
    . ([scriptblock]::Create($definition.Extent.Text))
}
$Here = 'C:\ISO'
function Start-Process {
    param($FilePath, $ArgumentList, $WorkingDirectory, $ErrorAction)
    if ($script:FailStart) { throw 'Mock start failed' }
    $script:Started = @{ FilePath=$FilePath; ArgumentList=$ArgumentList; WorkingDirectory=$WorkingDirectory }
}
function Get-Command { param($Name, $ErrorAction) if ($global:CliHasWinget) { [pscustomobject]@{ Name=$Name; Source='Invoke-FakeWinget' } } }
try {
    $script:FailStart = $false; $script:Started = $null
    Open-GuestLink 'the Windows Admin Center download' $AdminLinks.WacDownload
    Assert ($script:Started.FilePath -eq 'https://aka.ms/DownloadWAC' -and @($script:DetailLogs)[-1].Contains('https://aka.ms/DownloadWAC')) 'The WAC download link opens in the default browser and is logged.'
    $script:FailStart = $true
    Open-GuestLink 'the Windows Admin Center 2611 announcement' $AdminLinks.WacWhatsNew
    Assert (@($script:DetailLogs)[-1] -match 'Copy this link' -and @($script:DetailLogs)[-1].Contains($AdminLinks.WacWhatsNew)) 'A browser failure leaves the full link in the log to copy.'
    #Step 5 script: the install check is stubbed (same function name the script loads from ALFGuestStatus.ps1) and winget is a mock
    $cliFolder = Join-Path ([IO.Path]::GetTempPath()) ('alf-azcli-' + [guid]::NewGuid().ToString('N'))
    [void](New-Item -ItemType Directory -Path $cliFolder)
    try {
        Copy-Item -LiteralPath (Join-Path $root '08adm.Admin-InstallAzureCli.ps1') -Destination $cliFolder
        [IO.File]::WriteAllText((Join-Path $cliFolder 'ALFGuestStatus.ps1'), 'function Get-ALFAzureCliInstall { $global:CliChecks++; $global:CliStates[[Math]::Min($global:CliChecks, $global:CliStates.Count) - 1] }')
        $cliScript = Join-Path $cliFolder '08adm.Admin-InstallAzureCli.ps1'
        $installed = [pscustomobject]@{ Path = 'C:\Program Files\Microsoft SDKs\Azure\CLI2\wbin\az.cmd'; Version = '2.94.1'; Registered = $true }
        $missing = [pscustomobject]@{ Path = $null; Version = ''; Registered = $false }
        function Invoke-FakeWinget { $global:WingetCalls++; $global:WingetArgsSeen = $args -join ' '; $global:LASTEXITCODE = $global:WingetExit }
        function Invoke-CliScript($States, [bool]$Winget, [int]$Exit = 0) {
            $global:CliStates = @($States); $global:CliChecks = 0; $global:WingetCalls = 0; $global:WingetArgsSeen = ''; $global:WingetExit = $Exit
            $global:CliHasWinget = $Winget; $global:LASTEXITCODE = 0
            function Write-Host { param($Object, $ForegroundColor) }
            try { & $cliScript; return '' } catch { return $_.Exception.Message }
        }
        $result = Invoke-CliScript @($installed) $true
        Assert ($result -eq '' -and $global:WingetCalls -eq 0) 'An installed Azure CLI is reported and not installed again.'
        $result = Invoke-CliScript @($missing) $false
        Assert ($result -match 'winget was not found' -and $result.Contains('https://aka.ms/installazurecliwindowsx64') -and $global:WingetCalls -eq 0) 'Missing winget fails the step with the fix and the installer link.'
        $result = Invoke-CliScript @($missing, $installed) $true
        Assert ($result -eq '' -and $global:WingetCalls -eq 1 -and $global:WingetArgsSeen -ceq 'install --exact --id Microsoft.AzureCLI --source winget --accept-source-agreements --accept-package-agreements') 'Azure CLI installs by exact winget id without interactive agreement prompts, then is found.'
        $result = Invoke-CliScript @($missing) $true 1
        Assert ($result -match 'winget ended with exit code 1') 'A winget failure fails the step.'
        $result = Invoke-CliScript @($missing, $missing) $true
        Assert ($result -match 'az\.cmd was not found') 'An install that leaves no az.cmd fails the step.'
    }
    finally {
        Microsoft.PowerShell.Management\Remove-Item -LiteralPath $cliFolder -Recurse -Force
        foreach ($name in 'CliStates', 'CliChecks', 'WingetCalls', 'WingetArgsSeen', 'WingetExit', 'CliHasWinget') { Microsoft.PowerShell.Management\Remove-Item -LiteralPath "variable:global:$name" -ErrorAction SilentlyContinue }
    }
    $deployFolder = Join-Path ([IO.Path]::GetTempPath()) ('alf-deploy-' + [guid]::NewGuid().ToString('N'))
    [void](New-Item -ItemType Directory -Path $deployFolder)
    try {
        $Here = $deployFolder
        $script:FailStart = $false; $script:Started = $null
        Start-GuestDeploymentTroubleshooter
        Assert ($null -eq $script:Started -and @($script:DetailLogs)[-1] -match 'ALFDeploymentTroubleshooter\.ps1 is not in this folder' -and @($script:DetailLogs)[-1] -match 'step 8') 'A missing deployment troubleshooter starts nothing and points to Host Console step 8.'
        [IO.File]::WriteAllText((Join-Path $deployFolder 'ALFDeploymentTroubleshooter.ps1'), '#')
        Start-GuestDeploymentTroubleshooter
        Assert ($script:Started.FilePath -eq 'powershell.exe' -and $script:Started.ArgumentList -match '-STA' -and $script:Started.ArgumentList -match '-ExecutionPolicy Bypass' -and $script:Started.ArgumentList.Contains((Join-Path $deployFolder 'ALFDeploymentTroubleshooter.ps1')) -and $script:Started.WorkingDirectory -eq $deployFolder) 'The deployment troubleshooter opens in its own STA PowerShell window from the scripts folder.'
        $script:FailStart = $true
        Start-GuestDeploymentTroubleshooter
        Assert (@($script:DetailLogs)[-1] -match 'Could not open the deployment troubleshooter') 'A failed troubleshooter launch is logged.'
    }
    finally { $Here = 'C:\ISO'; Microsoft.PowerShell.Management\Remove-Item -LiteralPath $deployFolder -Recurse -Force }
}
finally { foreach ($name in 'Start-Process','Get-Command') { Microsoft.PowerShell.Management\Remove-Item -LiteralPath "function:$name" } }

$deliveryAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root '05.Host-CopyScriptsToVM.ps1'), [ref]$tokens, [ref]$errors)
$fn = $deliveryAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Copy-ALFGuestConsoleShortcut' }, $true)[0]
. ([scriptblock]::Create($fn.Extent.Text))
$call = $deliveryAst.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Copy-ALFGuestConsoleShortcut' }, $true)[0]
Assert ($call.Parent.Parent.Parent -is [Management.Automation.Language.ForEachStatementAst] -and $call.Extent.Text -match 'GuestLaunchers\[\$VMName\]') 'Shortcut delivery applies to every prepared DC/admin VM using its own delivered launcher, not only the DC.'
foreach ($name in 'ConsoleFiles','GuestLaunchers','GuestExtraFiles') {
    $assign = $deliveryAst.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq "`$$name" }, $true)[0]
    Set-Variable -Name $name -Value (& ([scriptblock]::Create($assign.Right.Extent.Text)))
}
$requiredAssign = $deliveryAst.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$Required' }, $true)[0]
$VMName = '{{AdminStationName}}'
$adminRequired = @(& ([scriptblock]::Create($requiredAssign.Right.Extent.Text)))
$VMName = 'ContosoDC1'
$dcRequired = @(& ([scriptblock]::Create($requiredAssign.Right.Extent.Text)))
Assert (@($GuestExtraFiles.Keys).Count -eq 1 -and $adminRequired -contains 'ALFDeploymentTroubleshooter.ps1' -and $adminRequired -contains 'AzureLocal-DeploymentTroubleshooter.ps1' -and $adminRequired -contains 'Launch-ALFAdminConsole.cmd') 'Script 05 delivers and requires both deployment troubleshooter files on the admin station.'
Assert ($dcRequired.Count -eq ($ConsoleFiles.Count + 1) -and $dcRequired -notcontains 'ALFDeploymentTroubleshooter.ps1' -and $dcRequired -notcontains 'AzureLocal-DeploymentTroubleshooter.ps1' -and $dcRequired -notcontains '') 'The DC gets only its console files, without the deployment troubleshooter or empty entries.'
$script:ShortcutMock = [pscustomobject]@{ TargetPath=''; WorkingDirectory=''; Description=''; IconLocation=''; Saved=$false }
$script:ShortcutMock | Add-Member -MemberType ScriptMethod -Name Save -Value { $this.Saved = $true }
$script:ShellMock = [pscustomobject]@{}
$script:ShellMock | Add-Member -MemberType ScriptMethod -Name CreateShortcut -Value { param($path) $script:TempPath=$path; return $script:ShortcutMock }
function New-Object { param($ComObject) return $script:ShellMock }
function Set-Content { param($LiteralPath, $Stream, $Value, $ErrorAction) $script:MarkedPath=$LiteralPath }
function Test-Path { param($LiteralPath) return ($LiteralPath -eq $script:TempPath) }
function Remove-Item { param($LiteralPath, [switch]$Force) $script:CleanedPath=$LiteralPath }
function Copy-VMFile {
    param($Name, $SourcePath, $DestinationPath, [switch]$CreateFullPath, $FileSource, [switch]$Force, $ErrorAction)
    if ($script:FailCopy) { throw 'Mock copy failed' }
    $script:CopyArgs = @{ Name=$Name; Source=$SourcePath; Destination=$DestinationPath; Force=[bool]$Force; CreateFullPath=[bool]$CreateFullPath; FileSource=$FileSource }
}
try {
    foreach ($case in @(
        @{ VM='ContosoDC1'; Launcher='Launch-ALFDCConsole.cmd'; Shortcut='ALF DC Console.lnk' },
        @{ VM='ContosoADM1'; Launcher='Launch-ALFAdminConsole.cmd'; Shortcut='ALF Admin Console.lnk' }
    )) {
        $script:FailCopy = $false; $script:CleanedPath = ''; $script:MarkedPath = ''; $script:ShortcutMock.Saved = $false
        Copy-ALFGuestConsoleShortcut $case.VM 'C:\ISO' $case.Launcher
        Assert (-not $script:MarkedPath) 'Do not tag the lab-made shortcut as downloaded from the Internet (Zone.Identifier ZoneId=3).'
        Assert ($script:ShortcutMock.Saved -and $script:ShortcutMock.TargetPath -eq "C:\ISO\$($case.Launcher)" -and $script:ShortcutMock.WorkingDirectory -eq 'C:\ISO') 'Each shortcut opens its own guest launcher from the guest scripts folder.'
        Assert ($script:CopyArgs.Name -eq $case.VM -and $script:CopyArgs.Destination -eq "C:\Users\Public\Desktop\$($case.Shortcut)" -and $script:CopyArgs.Source -eq $script:TempPath) 'Deliver each launcher to its VM Public Desktop so local and domain profiles share it, not to the host.'
        Assert ($script:CopyArgs.Force -and $script:CopyArgs.CreateFullPath -and $script:CopyArgs.FileSource -eq 'Host') 'Repeat delivery refreshes the fixed guest shortcut and can create the desktop path.'
        Assert ($script:CleanedPath -eq $script:TempPath) 'Remove the temporary host shortcut after delivery.'
        $script:FailCopy = $true; $script:CleanedPath = ''
        $warning = @(Copy-ALFGuestConsoleShortcut $case.VM 'C:\ISO' $case.Launcher 3>&1)
        Assert ($warning -match 'Mock copy failed' -and $warning -match [regex]::Escape($case.Launcher) -and $script:CleanedPath -eq $script:TempPath) 'Shortcut delivery failure names the fallback launcher, warns without interrupting script delivery and cleans its temporary file.'
    }
} finally {
    foreach ($name in 'New-Object','Set-Content','Test-Path','Remove-Item','Copy-VMFile') { Microsoft.PowerShell.Management\Remove-Item -LiteralPath "function:$name" }
}

#Step 8 also copies the Windows Server 2025 evaluation VHDX into the admin station's C:\ISO, once
$imageAssigns = @($deliveryAst.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -in '$ServerVhd', '$GuestImageFiles' }, $true))
foreach ($assign in $imageAssigns) { Set-Variable -Name $assign.Left.VariablePath.UserPath -Value (& ([scriptblock]::Create($assign.Right.Extent.Text))) }
function Get-ALFTestScriptSetting([string]$File, [string]$Name) {
    $settingAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root $File), [ref]$null, [ref]$null)
    $assign = $settingAst.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq "`$$Name" }, $true)[0]
    & ([scriptblock]::Create($assign.Right.Extent.Text))
}
Assert (@($GuestImageFiles.Keys).Count -eq 1 -and $GuestImageFiles.Contains('{{AdminStationName}}') -and (@($GuestImageFiles['{{AdminStationName}}']) -join ',') -eq $ServerVhd) 'Only the admin station gets the evaluation VHDX.'
Assert ($ServerVhd -eq (Get-ALFTestScriptSetting '01.Host-PrepareDataDisk.ps1' 'ServerVhd') -and $ServerVhd -eq (Get-ALFTestScriptSetting '04adm.Host-CreateAdminStationVM.ps1' 'SourceVhd') -and $ServerVhd -eq (Get-ALFTestScriptSetting '04dc.Host-CreateDCVM.ps1' 'SourceVhd')) 'Script 05 copies the same VHDX that step 2 downloads and scripts 04dc/04adm use.'
$imageLoop = $deliveryAst.FindAll({ param($n) $n -is [Management.Automation.Language.ForEachStatementAst] -and $n.Condition.Extent.Text -eq '$Images' }, $true) | Select-Object -First 1
$ancestors = @(); $node = $imageLoop; while ($node) { $ancestors += $node; $node = $node.Parent }
$gate = $ancestors | Where-Object { $_ -is [Management.Automation.Language.IfStatementAst] } | Select-Object -First 1
$outerLoop = $ancestors | Where-Object { $_ -is [Management.Automation.Language.ForEachStatementAst] -and $_.Condition.Extent.Text -eq '$CopyPlan.Keys' } | Select-Object -First 1
$imagesAssign = $deliveryAst.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$Images' }, $true) | Select-Object -First 1
Assert ($imageLoop -and $imageLoop.Body.Extent.Text -match 'Copy-ALFGuestImage \$VMName \$Image \$GuestImageFolder' -and $gate -and $gate.Clauses[0].Item1.Extent.Text -eq '$CopyServerVhd' -and $outerLoop -and $imagesAssign.Right.Extent.Text -match 'GuestImageFiles\[\$VMName\]') 'Each running DC/admin VM gets its own images after its scripts and shortcut, only with -CopyServerVhd.'
Assert ((Get-ALFTestScriptSetting '05.Host-CopyScriptsToVM.ps1' 'GuestImageFolder') -eq 'C:\VHDimages' -and (Get-ALFTestScriptSetting '05.Host-CopyScriptsToVM.ps1' 'GuestFolder') -eq 'C:\ISO') 'The evaluation VHDX goes into C:\VHDimages in the admin station; the scripts stay in C:\ISO.'
$copyParam = @($deliveryAst.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'CopyServerVhd' })
Assert ($copyParam.Count -eq 1 -and $copyParam[0].StaticType -eq [switch] -and -not $copyParam[0].DefaultValue -and $gate.Clauses.Count -eq 2 -and $gate.Clauses[1].Item2.Extent.Text -match 'tick the box on Host Console step 8') 'The VHDX is optional: script 05 copies it only with -CopyServerVhd (off by default) and says how to ask for it.'
$fn = $deliveryAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Copy-ALFGuestImage' }, $true)[0]
. ([scriptblock]::Create($fn.Extent.Text))
$imageFile = Join-Path ([IO.Path]::GetTempPath()) ('ALF-ServerEval-' + [guid]::NewGuid().ToString('N') + '.vhdx')
[IO.File]::WriteAllBytes($imageFile, [byte[]]::new(1024))
$script:HostMessages = [Collections.Generic.List[string]]::new()
$script:ImageCopies = [Collections.Generic.List[object]]::new()
function Write-Host { param($Object, $ForegroundColor) $script:HostMessages.Add([string]$Object) }
function Copy-VMFile {
    param($Name, $SourcePath, $DestinationPath, [switch]$CreateFullPath, $FileSource, [switch]$Force, $ErrorAction)
    $script:ImageCopies.Add(@{ Name = $Name; Source = $SourcePath; Destination = $DestinationPath; CreateFullPath = [bool]$CreateFullPath; FileSource = $FileSource; Force = [bool]$Force })
    if ($script:ImageCopyError) { throw $script:ImageCopyError }
}
try {
    $script:ImageCopyError = $null
    $warning = @(Copy-ALFGuestImage 'ContosoADM1' $imageFile 'C:\VHDimages' 3>&1)
    $copy = $script:ImageCopies[0]
    Assert ($script:ImageCopies.Count -eq 1 -and $copy.Name -eq 'ContosoADM1' -and $copy.Source -eq $imageFile -and $copy.Destination -eq ('C:\VHDimages\' + (Split-Path $imageFile -Leaf)) -and $copy.CreateFullPath -and $copy.FileSource -eq 'Host' -and -not $copy.Force -and $warning.Count -eq 0 -and @($script:HostMessages | Where-Object { $_ -match 'Copied to' }).Count -eq 1) 'The VHDX is copied into the VM''s C:\VHDimages (created if needed) without -Force, so an existing copy is never overwritten.'
    $script:ImageCopyError = 'Failed to initiate copying files to the guest: The file exists. (0x80070050)'
    $script:HostMessages.Clear()
    $warning = @(Copy-ALFGuestImage 'ContosoADM1' $imageFile 'C:\VHDimages' 3>&1)
    Assert ($warning.Count -eq 0 -and @($script:HostMessages | Where-Object { $_ -match 'Already in C:\\VHDimages\\.* - skipped.*interrupted' }).Count -eq 1) 'A VHDX already in the VM is skipped, with a hint for an interrupted copy.'
    $script:ImageCopyError = 'There is not enough space on the disk. (0x80070070)'
    $warning = @(Copy-ALFGuestImage 'ContosoADM1' $imageFile 'C:\VHDimages' 3>&1)
    Assert ($warning.Count -eq 1 -and "$($warning[0])" -match 'not enough space' -and "$($warning[0])" -match 'free space') 'Other copy failures warn and step 8 carries on.'
    $script:ImageCopies.Clear()
    $warning = @(Copy-ALFGuestImage 'ContosoADM1' ($imageFile + '.missing') 'C:\VHDimages' 3>&1)
    Assert ($script:ImageCopies.Count -eq 0 -and "$($warning[0])" -match 'Host Console step 2') 'A VHDX that is not on the host is not copied and points to step 2.'
} finally {
    foreach ($name in 'Write-Host','Copy-VMFile') { Microsoft.PowerShell.Management\Remove-Item -LiteralPath "function:$name" }
    Microsoft.PowerShell.Management\Remove-Item -LiteralPath $imageFile -Force -ErrorAction SilentlyContinue
}
Write-Output "PASS: $script:Passed guest theme/state/shortcut checks; no configuration run."
