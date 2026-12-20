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
. ([scriptblock]::Create($tasksFn.Extent.Text))
foreach ($case in @(@{Role='DC'; Count=4}, @{Role='Admin'; Count=3}, @{Role='Node'; Count=2})) {
    $tasks = @(Get-GuestTasks $case.Role)
    Assert ($tasks.Count -eq $case.Count -and -not @($tasks | Where-Object { -not $_.Script }).Count) 'Keep only runnable setup cards in each role.'
}
Assert ((Get-GuestTasks Node | Where-Object Id -eq 'Configure').Destructive) 'Retain the dedicated destructive node cleanup warning.'
$nameAssigns = @($ast.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -in '$DCName', '$DomainName' })
Assert (($nameAssigns | Where-Object { $_.Left.Extent.Text -eq '$DomainName' }).Right.Extent.Text -eq "'{{DomainFqdn}}'" -and ($nameAssigns | Where-Object { $_.Left.Extent.Text -eq '$DCName' }).Right.Extent.Text -eq "'ContosoDC1'") 'The console takes the domain from rollout and uses the lab DC name.'
$DCName = 'ContosoDC1'; $DomainName = 'contosolab.local'
$adminTasks = @(Get-GuestTasks Admin)
$b = [char]0x2022
Assert ((($adminTasks | ForEach-Object Id) -join ',') -eq 'Tools,Network,Identity' -and (($adminTasks | ForEach-Object Part) -join ',') -eq 'Tools,Network,Identity' -and @($adminTasks | Where-Object Script -ne '08adm.Admin-Configure.ps1').Count -eq 0) 'The admin station has three steps, each one part of 08adm.'
Assert ($adminTasks[0].Title -ceq 'Configure Admin Station tools' -and $adminTasks[0].Text -ceq "$b Install management tools (Hyper-V, Failover Cluster, AD, DNS, Group Policy)" -and $adminTasks[0].NoteAfter -ceq 'Wait until ContosoDC1 has been configured with AD and DNS before continuing.') 'Step 1 installs the tools, then says to wait for the DC.'
Assert ($adminTasks[1].Title -ceq 'Configure Admin Station networking' -and $adminTasks[1].Text -ceq "$b Set static IP address, gateway, DNS" -and -not $adminTasks[1].NoteAfter) 'Step 2 sets the networking.'
Assert ($adminTasks[2].Title -ceq 'Configure Admin Station identity' -and $adminTasks[2].Text -ceq "$b Change the computer name`n$b Join the domain: contosolab.local`n$b Restart" -and ($adminTasks[2].Needs -join ',') -eq 'Network') 'Step 3 renames, joins the planned domain and restarts.'
Remove-Variable DCName, DomainName
$startStepText = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Start-GuestStep' }, $true)[0].Extent.Text
Assert ($startStepText.Contains('if ($Role -eq ''Admin'' -and $task.Part) { $argList += " -Part $($task.Part)" }') -and $ast.Extent.Text.Contains('$card.script.Text = if ($task.Part) { "$($task.Script) -Part $($task.Part)" } else { $task.Script }')) 'Run passes each admin step''s part to the runner, and the card shows it.'
$dialogFn = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'New-GuestDestructiveDialog' }, $true)[0]
. ([scriptblock]::Create($dialogFn.Extent.Text))
$dialog = New-GuestDestructiveDialog 'AzL2104Node1'
$cancel = $dialog.FindName('btnCancel'); $erase = $dialog.FindName('btnErase')
Assert ($dialog.FindName('txtTarget').Text -match 'THIS node: AzL2104Node1$') 'The red warning names the node whose disks will be erased.'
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
}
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
    Assert ($help -match '12\.YYMM|Major\.YYMM' -and $help -match '\b12\.2610\.1004\.57\b' -and $help -match 'Azure Local release information') 'Show the version naming convention with a real example and where to copy a newer release.'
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
$ui.txtArcValues.Text = "Machine:         NodeFixture`r`nTenant ID:       11111111-1111-1111-1111-111111111111`r`nSubscription ID: 22222222-2222-2222-2222-222222222222`r`nResource group:  LabFixtureRG`r`nRegion:          southcentralus`r`nTarget version:  (Choose when the script runs)"
$ui.txtTimeStatus.Text = "Leap Indicator: 0(no warning)`r`nStratum: 3`r`nPrecision: -23`r`nRoot Delay: 0.001s`r`nRoot Dispersion: 0.002s`r`nReferenceId: 0x0A2C000A`r`nLast Successful Sync Time: 11/21/2026 9:00:00 PM`r`nSource: DCFixture`r`nPoll Interval: 10 (1024s)"
foreach ($width in 960, 1236) {
    $details.Measure([Windows.Size]::new($width, [double]::PositiveInfinity))
    $details.Arrange([Windows.Rect]::new(0, 0, $width, $details.DesiredSize.Height))
    $details.UpdateLayout()
    Assert ($details.DesiredSize.Height -le 250) 'Side-by-side registration and time details fit the space below compact Node cards.'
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
$Role = 'Node'; $ALFVersion = '2.2.03'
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
    Assert ($script:ResolvedVersion -eq '12.2610.1004.55' -and (Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json).TargetSolutionVersionOverride -eq '12.2610.1004.57' -and $ui.txtTargetVersion.Text -eq '12.2610.1004.57') 'Accepting the offer for a replaced version saves and shows the newer revision.'
    $definition = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Resolve-GuestReplacedTargetVersion' }, $true)[0]
    . ([scriptblock]::Create($definition.Extent.Text))
    $ui.txtTargetVersion.Text = ''
    Apply-GuestTargetVersion
    Assert ((Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json).TargetSolutionVersionOverride -eq '') 'Applying blank removes the pin and preserves the delivered script default.'
    $ui.txtTargetVersion.Text = '12.2611.1004.10'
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

foreach ($name in 'AdminWacXaml','AdminCliXaml','AdminDeployXaml','AdminWaitXaml','AdminLinks','AzureCliWinget') {
    $assign = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq "`$$name" }, $true)[0]
    Set-Variable -Name $name -Value (& ([scriptblock]::Create($assign.Right.Extent.Text)))
}
Assert ($AdminLinks.WacDownload -eq 'https://aka.ms/DownloadWAC' -and $AdminLinks.WacWhatsNew -match '^https://techcommunity\.microsoft\.com/blog/windows-admin-center-blog/.+/4573651$') 'Admin links open the WAC download and the WAC 2611 virtualization mode announcement.'
Assert ($AzureCliWinget -match '^winget install -e --id Microsoft\.AzureCLI ' -and $AzureCliWinget -match '--accept-source-agreements' -and $AzureCliWinget -match '--accept-package-agreements') 'Azure CLI installs by exact winget id without interactive agreement prompts.'
$adminIf = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.IfStatementAst] -and $n.Clauses[0].Item1.Extent.Text -eq "`$Role -eq 'Admin'" }, $true))
$adminBody = if ($adminIf.Count -eq 1) { $adminIf[0].Clauses[0].Item2.Extent.Text } else { '' }
$order = @('Children.Add($adminWac)', 'Children.Add($adminCli)', 'Children.Add($adminDeploy)' | ForEach-Object { $adminBody.IndexOf($_) })
Assert ($adminIf.Count -eq 1 -and @($order | Where-Object { $_ -lt 0 }).Count -eq 0 -and $order[0] -lt $order[1] -and $order[1] -lt $order[2] -and $adminBody.Contains('$count++') -and $adminBody.Contains('Start-GuestDeploymentTroubleshooter') -and @(Get-GuestTasks Admin).Count -eq 3) 'Only the Admin console adds the optional cards, after its three setup steps, in the order WAC, Azure CLI, deployment troubleshooter, numbered after the setup steps.'
$adminCards = [ordered]@{
    Wac    = @{ Xaml = $AdminWacXaml; Title = 'Windows Admin Center'; Buttons = 'btnWacWhatsNew', 'btnWacDownload'; Text = @('Windows Admin Center v2611 brings WAC A-mode and WAC V-mode together in the same installer.', 'Only WAC A-mode is intended for use with Azure Local. WAC V-mode is exclusively designed for use with Hyper-V failover clusters running in Windows Server.', 'Download the installer and install WAC A-mode.') }
    Cli    = @{ Xaml = $AdminCliXaml; Title = 'Azure CLI'; Buttons = @('btnAzureCli'); Text = @('Azure CLI can optionally be used on an Admin station for issuing commands to Azure portal.') }
    Deploy = @{ Xaml = $AdminDeployXaml; Title = 'Monitor the Azure Local deployment'; Buttons = @('btnDeployTroubleshooter'); Text = @('Once a deployment is started, progress of actions on the candidate nodes can be monitored with the "Azure Local Deployment Troubleshooter", which is exclusive to this lab environment. By monitoring the progress of the logs, you can confirm that the deployment is proceeding and quickly identify any steps that might be encountering issues.', 'This read-only tool does not change any setup steps.') }
}
foreach ($key in $adminCards.Keys) {
    $spec = $adminCards[$key]
    $cardRoot = [Windows.Markup.XamlReader]::Parse($spec.Xaml)
    $content = $cardRoot.Child.Children[1].Children
    $texts = @($content | Where-Object { $_ -is [Windows.Controls.TextBlock] } | ForEach-Object Text)
    $buttons = @($spec.Buttons | ForEach-Object { $cardRoot.FindName($_) })
    Assert ($cardRoot.FindName('num') -and $texts[0] -eq $spec.Title -and (($texts | Select-Object -Skip 1) -join '|') -eq ($spec.Text -join '|') -and @($buttons | Where-Object { -not $_ }).Count -eq 0) "Admin card '$($spec.Title)' has its number, title, text and buttons."
    if ($key -eq 'Wac') {
        $positions = @($content | ForEach-Object { if ($_ -is [Windows.Controls.Button]) { $_.Name } else { 'text' } })
        Assert (($positions -join ',') -eq 'text,text,btnWacWhatsNew,text,text,btnWacDownload' -and $buttons[0].Content -match '2611' -and $buttons[1].Content -eq 'Download Windows Admin Center') 'WAC: what''s new after the first sentence, download after the A-mode text.'
    }
    if ($key -eq 'Cli') { Assert ($buttons[0].Content -match 'Azure CLI \(winget\)') 'Azure CLI card installs with winget.' }
    if ($key -eq 'Deploy') { Assert ($buttons[0].Content -eq 'Open deployment troubleshooter' -and "$($buttons[0].ToolTip)" -match 'remoting') 'The deployment card opens the remote deployment troubleshooter.' }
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
foreach ($name in 'Open-GuestLink','Start-GuestAzureCliInstall','Start-GuestDeploymentTroubleshooter') {
    $definition = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)[0]
    . ([scriptblock]::Create($definition.Extent.Text))
}
$Here = 'C:\ISO'
function Start-Process {
    param($FilePath, $ArgumentList, $WorkingDirectory, $ErrorAction)
    if ($script:FailStart) { throw 'Mock start failed' }
    $script:Started = @{ FilePath=$FilePath; ArgumentList=$ArgumentList; WorkingDirectory=$WorkingDirectory }
}
function Get-Command { param($Name, $ErrorAction) if ($script:HasWinget) { [pscustomobject]@{ Name=$Name } } }
try {
    $script:FailStart = $false; $script:Started = $null
    Open-GuestLink 'the Windows Admin Center download' $AdminLinks.WacDownload
    Assert ($script:Started.FilePath -eq 'https://aka.ms/DownloadWAC' -and @($script:DetailLogs)[-1].Contains('https://aka.ms/DownloadWAC')) 'The WAC download link opens in the default browser and is logged.'
    $script:FailStart = $true
    Open-GuestLink 'the Windows Admin Center 2611 announcement' $AdminLinks.WacWhatsNew
    Assert (@($script:DetailLogs)[-1] -match 'Copy this link' -and @($script:DetailLogs)[-1].Contains($AdminLinks.WacWhatsNew)) 'A browser failure leaves the full link in the log to copy.'
    $script:FailStart = $false; $script:Started = $null; $script:HasWinget = $false
    Start-GuestAzureCliInstall
    Assert ($null -eq $script:Started -and @($script:DetailLogs)[-1] -match 'winget was not found' -and @($script:DetailLogs)[-1].Contains($AdminLinks.AzureCliMsi)) 'Missing winget explains the fix and offers the Azure CLI installer link instead of starting anything.'
    $script:HasWinget = $true
    Start-GuestAzureCliInstall
    Assert ($script:Started.FilePath -eq 'powershell.exe' -and $script:Started.ArgumentList -match '-NoExit' -and $script:Started.ArgumentList.Contains($AzureCliWinget) -and @($script:DetailLogs)[-1].Contains($AzureCliWinget)) 'Azure CLI installs with winget in its own visible PowerShell window.'
    $script:FailStart = $true
    Start-GuestAzureCliInstall
    Assert (@($script:DetailLogs)[-1] -match 'Could not start' -and @($script:DetailLogs)[-1].Contains($AzureCliWinget)) 'A failed launch shows the winget command to run manually.'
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
Assert ($imageLoop -and $imageLoop.Body.Extent.Text -match 'Copy-ALFGuestImage \$VMName \$Image \$GuestFolder' -and $gate -and $gate.Clauses[0].Item1.Extent.Text -eq '$CopyServerVhd' -and $outerLoop -and $imagesAssign.Right.Extent.Text -match 'GuestImageFiles\[\$VMName\]') 'Each running DC/admin VM gets its own images after its scripts and shortcut, only with -CopyServerVhd.'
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
    $warning = @(Copy-ALFGuestImage 'ContosoADM1' $imageFile 'C:\ISO' 3>&1)
    $copy = $script:ImageCopies[0]
    Assert ($script:ImageCopies.Count -eq 1 -and $copy.Name -eq 'ContosoADM1' -and $copy.Source -eq $imageFile -and $copy.Destination -eq ('C:\ISO\' + (Split-Path $imageFile -Leaf)) -and $copy.CreateFullPath -and $copy.FileSource -eq 'Host' -and -not $copy.Force -and $warning.Count -eq 0 -and @($script:HostMessages | Where-Object { $_ -match 'Copied to' }).Count -eq 1) 'The VHDX is copied into the VM''s C:\ISO without -Force, so an existing copy is never overwritten.'
    $script:ImageCopyError = 'Failed to initiate copying files to the guest: The file exists. (0x80070050)'
    $script:HostMessages.Clear()
    $warning = @(Copy-ALFGuestImage 'ContosoADM1' $imageFile 'C:\ISO' 3>&1)
    Assert ($warning.Count -eq 0 -and @($script:HostMessages | Where-Object { $_ -match 'Already in C:\\ISO\\.* - skipped.*interrupted' }).Count -eq 1) 'A VHDX already in the VM is skipped, with a hint for an interrupted copy.'
    $script:ImageCopyError = 'There is not enough space on the disk. (0x80070070)'
    $warning = @(Copy-ALFGuestImage 'ContosoADM1' $imageFile 'C:\ISO' 3>&1)
    Assert ($warning.Count -eq 1 -and "$($warning[0])" -match 'not enough space' -and "$($warning[0])" -match 'free space') 'Other copy failures warn and step 8 carries on.'
    $script:ImageCopies.Clear()
    $warning = @(Copy-ALFGuestImage 'ContosoADM1' ($imageFile + '.missing') 'C:\ISO' 3>&1)
    Assert ($script:ImageCopies.Count -eq 0 -and "$($warning[0])" -match 'Host Console step 2') 'A VHDX that is not on the host is not copied and points to step 2.'
} finally {
    foreach ($name in 'Write-Host','Copy-VMFile') { Microsoft.PowerShell.Management\Remove-Item -LiteralPath "function:$name" }
    Microsoft.PowerShell.Management\Remove-Item -LiteralPath $imageFile -Force -ErrorAction SilentlyContinue
}
Write-Output "PASS: $script:Passed guest theme/state/shortcut checks; no configuration run."
