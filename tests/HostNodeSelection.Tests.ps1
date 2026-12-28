# Run in an approved Windows PowerShell STA session. No Hyper-V/Azure operations are executed.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
$root = Split-Path $PSScriptRoot -Parent
$before = @(Get-ChildItem -LiteralPath $PSScriptRoot -Force)
$fixtureRoot = Join-Path $PSScriptRoot ('.node-tests-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -Path $fixtureRoot -ItemType Directory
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
function Read-Ast([string]$Path) {
    $tokens = $null; $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    if ($errors.Count) { throw "Syntax errors in $Path" }
    return $ast
}
try {
    foreach ($file in 'ALFNodeSettings.ps1', 'ALFHostConsole.ps1') {
        $ast = Read-Ast (Join-Path $root $file)
        foreach ($fn in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
            . ([scriptblock]::Create($fn.Extent.Text))
        }
    }
    $NodeSettingsFile = Join-Path $fixtureRoot 'ALFHostConsole-Nodes.json'
    $planned = @('AzL2001Node1', 'AzL2001Node2')
    $selected = @('AzL2001Node3', 'AzL2001Node4')
    Assert ((@(Get-ALFNodeNames $NodeSettingsFile $planned) -join '|') -eq ($planned -join '|')) 'Missing settings must preserve the plan.'
    Save-ALFNodeNames $NodeSettingsFile $selected
    Assert ((@(Get-ALFNodeNames $NodeSettingsFile $planned) -join '|') -eq ($selected -join '|')) 'Saved selection must survive reload.'
    $seventeen = @(1..17 | ForEach-Object { "Node$_" })
    foreach ($invalid in @(@('', 'Node4'), @('Node3', 'node3'), @('123', 'Node4'), @('Node_3', 'Node4'), @('-Node3', 'Node4'), @('ABCDEFGHIJKLMNOP', 'Node4'), @('Node3'), $seventeen, @('Node3', 'Node4', 'NODE3'))) {
        Assert-Throws { Save-ALFNodeNames $NodeSettingsFile $invalid } 'Reject invalid node names.'
    }
    Assert ((@(Get-ALFNodeNames $NodeSettingsFile $planned) -join '|') -eq ($selected -join '|')) 'Invalid saves must preserve previous selection.'
    foreach ($valid in @(@('Node3', 'Node4', 'Node5'), @($seventeen[0..15]))) {
        Save-ALFNodeNames $NodeSettingsFile $valid
        Assert ((@(Get-ALFNodeNames $NodeSettingsFile $planned) -join '|') -eq ($valid -join '|')) "A $($valid.Count)-node selection must save and reload."
    }
    Assert ((Get-ALFNextNodeName @('AzL2001Node1', 'AzL2001Node2')) -eq 'AzL2001Node3') 'Added nodes continue the numbering.'
    Assert ((Get-ALFNextNodeName @('Node3', 'Node4', 'Node5')) -eq 'Node6' -and (Get-ALFNextNodeName @('Node5', 'Node6', 'Node3')) -eq 'Node4') 'Next name skips names already used.'
    Assert ((Get-ALFNextNodeName @('Node09')) -eq 'Node10') 'Next name keeps zero padding.'
    $longNext = Get-ALFNextNodeName @('ABCDEFGHIJKLMN9')
    Assert ($longNext.Length -le 15 -and $longNext -eq 'ABCDEFGHIJKLM10') 'Next name stays within 15 characters.'
    Assert ((Join-ALFNodeNames @('A', 'B')) -eq 'A and B' -and (Join-ALFNodeNames @('A', 'B', 'C')) -eq 'A, B and C') 'Node lists read naturally.'
    $plannedThree = @(Get-ALFPlannedNodeNames $planned '3')
    Assert ($plannedThree.Count -eq 3 -and $plannedThree[2] -eq 'AzL2001Node3' -and (@(Get-ALFPlannedNodeNames $planned '2') -join '|') -eq ($planned -join '|')) 'The planned node count adds suggested names after NodeName2.'
    $plannedSixteen = @(Get-ALFPlannedNodeNames $planned '16')
    Assert ($plannedSixteen.Count -eq 16 -and $plannedSixteen[15] -eq 'AzL2001Node16') 'Sixteen planned nodes get valid names.'
    foreach ($badCount in '1', '17', 'x', '') {
        Assert-Throws { Get-ALFPlannedNodeNames $planned $badCount } "A planned node count of '$badCount' must be rejected."
    }
    Assert ((@(Get-ALFPlannedNodeNames @('{{NodeName1}}', '{{NodeName2}}') '{{NodeCount}}') -join '|') -eq '{{NodeName1}}|{{NodeName2}}') 'Unrolled templates keep their placeholders.'
    Save-ALFNodeNames $NodeSettingsFile $planned
    Assert ((@(Get-ALFNodeNames $NodeSettingsFile $selected) -join '|') -eq ($planned -join '|')) 'Replacing settings must persist the new selection.'
    Set-Content -LiteralPath $NodeSettingsFile -Value '{broken'
    Assert-Throws { Get-ALFNodeNames $NodeSettingsFile $planned } 'Corrupt selection must fail closed.'
    Save-ALFNodeNames $NodeSettingsFile $selected

    $consoleText = Get-Content -LiteralPath (Join-Path $root 'ALFHostConsole.ps1') -Raw
    $tokens = $null; $errors = $null
    $consoleAst = [Management.Automation.Language.Parser]::ParseInput($consoleText, [ref]$tokens, [ref]$errors)
    $RowXaml = ($tokens | Where-Object { $_.Kind -eq 'HereStringLiteral' -and $_.Value.StartsWith('<Border ') } | Select-Object -First 1).Value
    $NoteXaml = ($tokens | Where-Object { $_.Kind -eq 'HereStringLiteral' -and $_.Value.StartsWith('<Border ') -and $_.Value.Contains('#FFF6D5') } | Select-Object -First 1).Value
    $DCName = 'ContosoDC1'; $AdminStationName = 'AdminBox'
    $NodeNames = @($planned); $Here = $fixtureRoot; $StateFile = Join-Path $fixtureRoot 'run-state.json'
    $tasksCode = $consoleAst.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq '$Tasks' } | Select-Object -First 1
    . ([scriptblock]::Create($tasksCode.Extent.Text))
    $Tasks = @($Tasks | Where-Object Id -in 'Copy', 'Nodes', 'Prepare')
    $script:Rows = @{}; $script:RunState = @{ Nodes = @{ Result = 'OK' }; Prepare = @{ Result = 'OK' }; Disk = @{ Result = 'OK' } }
    $script:Running = $null; $script:Downloads = @{}
    $ui = @{ panelTasks = [Windows.Controls.StackPanel]::new() }
    $cardStart = $consoleText.IndexOf('$step = 0')
    $cardEnd = $consoleText.IndexOf('function Invoke-RunButton', $cardStart)
    . ([scriptblock]::Create($consoleText.Substring($cardStart, $cardEnd - $cardStart)))
    function Write-Log([string]$Text) { $script:LastLog = $Text }
    function Update-AllStatus { $script:Refreshes++ }
    $script:Refreshes = 0
    Update-Buttons
    Assert ($script:Rows.Nodes.nodeOptions.Visibility -eq 'Visible' -and $script:Rows.Prepare.nodeOptions.Visibility -eq 'Collapsed') 'Only step 9 exposes node fields.'
    $panel = @($ui.panelTasks.Children)
    $banner = $panel[2].FindName('text')
    Assert ($panel.Count -eq 4 -and $panel[1].FindName('title').Text -eq 'Create the Azure Local node VMs' -and $panel[3].FindName('title').Text -eq 'Prepare the nodes' -and $banner -and -not $panel[2].FindName('run')) 'A guidance banner (no Run button) sits between step 9 and step 10.'
    Assert ($banner.Text -ceq "Once the node VMs are created, open the console of each node with VM connect and complete the Azure Stack HCI OS installation steps.`nSet the `"Administrator`" account password - minimum 14 characters with complexity.`nThen proceed to next step.") 'The step 9 banner has the exact guidance text, on three lines.'
    $banner.Measure([Windows.Size]::new(5000, [double]::PositiveInfinity)); $threeLines = $banner.DesiredSize.Height
    $saved = $banner.Text; $banner.Text = 'one line'; $banner.Measure([Windows.Size]::new(5000, [double]::PositiveInfinity)); $oneLine = $banner.DesiredSize.Height; $banner.Text = $saved
    Assert ($oneLine -gt 0 -and $threeLines -ge 2.5 * $oneLine) 'The banner shows its three lines as separate lines.'
    Assert ($panel[0].FindName('num').Text -eq '1' -and $panel[1].FindName('num').Text -eq '2' -and $panel[3].FindName('num').Text -eq '3') 'The banner does not take a step number.'
    $nodeRow = $script:Rows.Nodes
    Assert ($nodeRow.nodeCount.Items.Count -eq 15 -and [int]$nodeRow.nodeCount.SelectedItem -eq 2 -and $nodeRow.nodeBoxes.Count -eq 2 -and $nodeRow.nodeNamePanel.Children.Count -eq 2) 'Step 9 offers 2-16 nodes and starts with the applied pair.'
    Assert ($nodeRow.nodeBoxes[0].Text -eq $planned[0] -and $nodeRow.nodeBoxes[1].Text -eq $planned[1] -and $nodeRow.run.IsEnabled) 'Applied names fill the boxes without pending edits.'
    $nodeRow.nodeBoxes[0].Text = $selected[0]
    $nodeRow.nodeBoxes[1].Text = $selected[1]
    Assert (-not $script:Rows.Nodes.run.IsEnabled -and -not $script:Rows.Prepare.run.IsEnabled) 'Unapplied edits block both node steps.'
    Start-LabScript (Get-Task 'Prepare')
    Assert ($script:LastLog -match 'Apply node names') 'Direct Run path must also guard unapplied edits.'
    $script:Rows.Nodes.applyNodes.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    Assert (($NodeNames -join '|') -eq ($selected -join '|')) 'Apply button must update the active pair.'
    Assert ($script:Rows.Nodes.run.IsEnabled -and $script:Rows.Prepare.run.IsEnabled) 'Apply enables both node steps.'
    Assert ($script:Rows.Nodes.desc.Text -match 'AzL2001Node3 and AzL2001Node4') 'Description must show applied names.'
    Assert ($script:Rows.Prepare.desc.Text -match 'AzL2001Node3 and AzL2001Node4' -and $script:Rows.Prepare.desc.Text -match 'Launch-ALFNodeConsole.cmd') 'Prepare must show the updated destinations and launcher.'
    $bullet = [char]0x2022
    Assert ($script:Rows.Prepare.desc.Text -ceq "$bullet Targets the VM names applied in step 9: AzL2001Node3 and AzL2001Node4`n$bullet Confirm Hyper-V Time Synchronization is disabled`n$bullet Copy configuration script files into C:\ISO of each VM`n$bullet Use `"C:\ISO\Launch-ALFNodeConsole.cmd`" in each node VM (SConfig option 15 to get PowerShell prompt)" -and (Get-Task 'Prepare').Text -ceq $script:Rows.Prepare.desc.Text) 'Step 10 shows its four bullets with the applied names.'
    Assert (-not $script:RunState.ContainsKey('Nodes') -and -not $script:RunState.ContainsKey('Prepare') -and $script:RunState.ContainsKey('Disk')) 'Apply clears only node run history.'
    foreach ($reserved in @($DCName, $AdminStationName, $env:COMPUTERNAME)) {
        Assert-Throws { Set-HostNodeNames @($reserved, 'Node4') } 'Reserved VM/host names must be rejected.'
    }
    $clickApply = { $nodeRow.applyNodes.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent)) }
    $nodeRow.nodeCount.SelectedIndex = 1
    Assert ($nodeRow.nodeBoxes.Count -eq 3 -and $nodeRow.nodeNamePanel.Children.Count -eq 3 -and $nodeRow.nodeBoxes[2].Text -eq 'AzL2001Node5') 'A third box is added with the next node name.'
    Assert (-not $nodeRow.run.IsEnabled -and -not $script:Rows.Prepare.run.IsEnabled -and $nodeRow.nodeSelection.Text -match 'Pending') 'A changed node count blocks both node steps until applied.'
    $NodeIPStart = '192.168.44.51'; $NodeIPEnd = '192.168.44.52'
    & $clickApply
    Assert ($script:LastLog -match 'not applied' -and $script:LastLog -match 'holds only 2' -and $NodeNames.Count -eq 2) 'Apply refuses more nodes than the planned IP range holds.'
    $NodeIPEnd = '192.168.44.59'
    & $clickApply
    $three = @('AzL2001Node3', 'AzL2001Node4', 'AzL2001Node5')
    Assert (($NodeNames -join '|') -eq ($three -join '|') -and ((@(Get-ALFNodeNames $NodeSettingsFile $planned)) -join '|') -eq ($three -join '|')) 'Apply saves a three-node selection.'
    Assert ($nodeRow.run.IsEnabled -and $nodeRow.desc.Text -match 'AzL2001Node3, AzL2001Node4 and AzL2001Node5' -and $script:Rows.Prepare.desc.Text -match 'AzL2001Node3, AzL2001Node4 and AzL2001Node5') 'Descriptions list all applied nodes.'
    Assert ($nodeRow.nodeSelection.Text -match '\(3 nodes\)' -and $script:LastLog -match 'Applied 3 node names') 'Status and log show the node count.'
    Remove-Variable NodeIPStart, NodeIPEnd
    $nodeRow.nodeCount.SelectedIndex = 14
    $sixteen = @($nodeRow.nodeBoxes | ForEach-Object { $_.Text })
    Assert ($sixteen.Count -eq 16 -and @($sixteen | Select-Object -Unique).Count -eq 16 -and $sixteen[15] -eq 'AzL2001Node18') 'Sixteen boxes get distinct suggested names.'
    Test-ALFNodeNames $sixteen
    Assert $true 'Suggested names for sixteen nodes are valid.'
    $nodeRow.nodeCount.SelectedIndex = 0
    Assert ($nodeRow.nodeBoxes.Count -eq 2 -and $nodeRow.nodeNamePanel.Children.Count -eq 2 -and $nodeRow.nodeBoxes[1].Text -eq 'AzL2001Node4' -and -not $nodeRow.run.IsEnabled) 'Lowering the count removes boxes and leaves a pending edit.'
    & $clickApply
    Assert (($NodeNames -join '|') -eq ($selected -join '|') -and $nodeRow.run.IsEnabled -and $nodeRow.desc.Text -match 'AzL2001Node3 and AzL2001Node4') 'Apply returns to a two-node selection.'
    $script:Running = @{ Task = (Get-Task 'Nodes') }
    Update-Buttons
    Assert (-not $nodeRow.applyNodes.IsEnabled -and -not $nodeRow.nodeBoxes[0].IsEnabled -and -not $nodeRow.nodeCount.IsEnabled) 'Running steps lock node selection.'
    Assert-Throws { Set-HostNodeNames $planned } 'Apply must reject changes during a running step.'
    $script:Running = $null

    # Step 8: the optional evaluation VHDX checkbox (unticked by default) adds -CopyServerVhd to script 05.
    $copyRow = $script:Rows.Copy
    Update-Buttons
    Assert ($copyRow.copyServerVhd.Visibility -eq 'Visible' -and $script:Rows.Nodes.copyServerVhd.Visibility -eq 'Collapsed' -and -not $copyRow.copyServerVhd.IsChecked -and $copyRow.copyServerVhd.IsEnabled -and $copyRow.copyServerVhdText.Text -eq 'Copy the Windows Server 2025 evaluation VHDX (from step 2) into C:\VHDimages in AdminBox') 'Only step 8 has the evaluation VHDX checkbox; it starts unticked and names the admin station.'
    Assert ((Get-TaskArgs (Get-Task 'Copy')) -eq '' -and $copyRow.script.Text -eq '05.Host-CopyScriptsToVM.ps1' -and $copyRow.desc.Text -notmatch 'VHDX' -and $copyRow.title.Text -eq 'Copy files into ContosoDC1 and AdminBox virtual machine folders') 'Unticked, step 8 runs script 05 without the VHDX.'
    $copyRow.copyServerVhd.IsChecked = $true
    Assert ((Get-TaskArgs (Get-Task 'Copy')) -eq '-CopyServerVhd' -and $copyRow.script.Text -eq '05.Host-CopyScriptsToVM.ps1 -CopyServerVhd' -and $script:LastLog -match 'will also copy') 'Ticking the box adds -CopyServerVhd and shows it on the card.'
    Set-Content -LiteralPath (Join-Path $fixtureRoot '05.Host-CopyScriptsToVM.ps1') -Value '#fixture'
    $script:Current = @{ DC = 'Done'; Admin = 'Done' }
    $script:Logs = [Collections.Generic.List[string]]::new()
    function Write-Log([string]$Text) { $script:LastLog = $Text; $script:Logs.Add($Text) }
    & {
        function Start-Process { param($FilePath, $ArgumentList, $WorkingDirectory, [switch]$PassThru) $script:Launched = "$ArgumentList"; [pscustomobject]@{ Handle = 1; HasExited = $false } }
        function Set-RowState { param($Id, $State, $Detail) $script:RowState = "$Id=$State" }
        Start-LabScript (Get-Task 'Copy')
    }
    $wrapper = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String([regex]::Match($script:Launched, '-EncodedCommand (\S+)').Groups[1].Value))
    Assert ($wrapper -match "& '\.\\05\.Host-CopyScriptsToVM\.ps1' -CopyServerVhd" -and @($script:Logs | Where-Object { $_ -match '^Started 05\.Host-CopyScriptsToVM\.ps1 -CopyServerVhd in a new window' }).Count -eq 1) 'Run passes -CopyServerVhd to script 05 and logs it.'
    Assert (-not $copyRow.copyServerVhd.IsEnabled) 'The checkbox is locked while a step runs.'
    Assert ($copyRow.run.IsEnabled -and $copyRow.run.Content.Children[1].Text -ceq 'Running...' -and $copyRow.run.Background.HasAnimatedProperties -and $script:Rows.Prepare.run.Content -ceq 'Run' -and -not $script:Rows.Prepare.run.IsEnabled) 'The running step''s button turns into a pulsing Running... button; the other Run buttons wait.'
    $script:Shown = ''
    & {
        function Show-ALFStepWindow { param($Process, $Title) $script:Shown = $Title; $false }
        function Start-LabScript { $script:Shown += ' (started again!)' }
        Invoke-RunButton 'Copy'
    }
    Assert ($script:Shown -ceq 'ALF step - 05.Host-CopyScriptsToVM.ps1' -and $script:LastLog -match "look for 'ALF step - 05\.Host-CopyScriptsToVM\.ps1' on the taskbar") 'Clicking Running... brings the step window to the front instead of starting it again, and says where to look if it can''t.'
    $script:Running = $null
    Update-Buttons
    Assert ($copyRow.run.Content -ceq 'Run' -and $copyRow.run.IsEnabled -and -not $copyRow.run.Background.HasAnimatedProperties) 'When the step finishes, its button is a plain Run button again.'
    $copyRow.copyServerVhd.IsChecked = $false
    Assert ($copyRow.copyServerVhd.IsEnabled -and (Get-TaskArgs (Get-Task 'Copy')) -eq '' -and $copyRow.script.Text -eq '05.Host-CopyScriptsToVM.ps1' -and $script:LastLog -match 'will not copy') 'Unticking removes the switch again.'

    # Fill the templates from the starter plan (Rollout\ is local-only), then run only their node-name/IP setup assignments.
    $planValues = @{}
    (Get-Content -LiteralPath (Join-Path $root 'LabValues.example.json') -Raw | ConvertFrom-Json).Values |
        Where-Object Key -in 'NodeName1', 'NodeName2', 'NodeIPStart', 'NodeIPEnd', 'NodeCount' | ForEach-Object { $planValues[$_.Key] = [string]$_.Value }
    Assert ($planValues.NodeCount -eq '2') 'The starter plan budgets two nodes.'
    # With a planned count of 3 and no saved step 9 selection, every entry point starts with three nodes.
    $threePlan = $planValues.Clone(); $threePlan.NodeCount = '3'
    $noSelection = Join-Path $fixtureRoot 'no-selection'
    $plannedSetup = @{ 'ALFHostConsole.ps1' = '$PlannedNodeNames', '$NodeSettingsFile', '$NodeNames'; '10.Host-CreateNodeVMs.ps1' = '$NodeNameList'; '11.Host-PrepareNodes.ps1' = '$NodeNames' }
    foreach ($file in $plannedSetup.Keys) {
        $content = Get-Content -LiteralPath (Join-Path $root $file) -Raw
        foreach ($key in $threePlan.Keys) { $content = $content.Replace('{{' + $key + '}}', $threePlan[$key]) }
        $fileTokens = $null; $fileErrors = $null
        $fileAst = [Management.Automation.Language.Parser]::ParseInput($content, [ref]$fileTokens, [ref]$fileErrors)
        $variables = $plannedSetup[$file]
        $code = (@($fileAst.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -in $variables }) | ForEach-Object { $_.Extent.Text }) -join "`n"
        $resultVariable = @($variables)[-1].TrimStart('$')
        $names = & { . ([scriptblock]::Create($code.Replace('$PSScriptRoot', '$noSelection'))); Get-Variable -Name $resultVariable -ValueOnly }
        Assert (@($names).Count -eq 3 -and @($names)[2] -eq ($planValues.NodeName2 -replace '2$', '3')) "$file must start with the planned Number of Azure Local nodes."
    }
    foreach ($file in '10.Host-CreateNodeVMs.ps1', '11.Host-PrepareNodes.ps1') {
        $content = Get-Content -LiteralPath (Join-Path $root $file) -Raw
        foreach ($key in $planValues.Keys) { $content = $content.Replace('{{' + $key + '}}', $planValues[$key]) }
        $fileTokens = $null; $fileErrors = $null
        $fileAst = [Management.Automation.Language.Parser]::ParseInput($content, [ref]$fileTokens, [ref]$fileErrors)
        $nameVariable = if ($file.StartsWith('10.')) { '$NodeNameList' } else { '$NodeNames' }
        $setup = @($fileAst.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -in $nameVariable, '$NodeIPStart', '$NodeIPEnd', '$startBytes', '$endLast' })
        Assert ($setup.Count -ge 2 -and $setup[1].Extent.Text -match 'Get-ALFNodeNames') "$file must reload the saved node selection after its planned names."
        $prefix = ($setup | ForEach-Object { $_.Extent.Text }) -join "`n"
        . ([scriptblock]::Create($prefix.Replace('$PSScriptRoot', '$fixtureRoot')))
        $actual = if ($file.StartsWith('10.')) { $NodeNameList } else { $NodeNames }
        Assert (($actual -join '|') -eq ($selected -join '|')) "Manual $file must use the same selected pair."
    }
    $prepare = Get-Content -LiteralPath (Join-Path $root '11.Host-PrepareNodes.ps1') -Raw
    $prepareAst = Read-Ast (Join-Path $root '11.Host-PrepareNodes.ps1')
    $nodesCode = $prepareAst.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq '$Nodes' } | Select-Object -First 1
    . ([scriptblock]::Create($nodesCode.Extent.Text))
    Assert ($Nodes[0].Name -eq $selected[0] -and $Nodes[1].Name -eq $selected[1] -and $Nodes[0].IP -eq $NodeIPStart) 'Preparation must retain first/second IP ordering.'
    $savedNodeNames = $NodeNames
    $NodeNames = @('Node3', 'Node4', 'Node5')
    . ([scriptblock]::Create($nodesCode.Extent.Text))
    $ipPrefix = $NodeIPStart.Substring(0, $NodeIPStart.LastIndexOf('.') + 1)
    $firstLast = [int]$NodeIPStart.Split('.')[3]
    Assert ($Nodes.Count -eq 3 -and $Nodes[2].Name -eq 'Node5' -and $Nodes[2].IP -eq ($ipPrefix + ($firstLast + 2))) 'A third node gets the next address in the range.'
    $NodeNames = $savedNodeNames
    . ([scriptblock]::Create($nodesCode.Extent.Text))
    $Template = Join-Path $fixtureRoot 'template.ps1'
    Set-Content -LiteralPath $Template -Value 'Name=__NODENAME__; IP=__NODEIP__'
    $generateCode = $prepareAst.FindAll({ param($n) $n -is [Management.Automation.Language.PipelineAst] -and $n.Extent.Text.StartsWith('(Get-Content $Template -Raw).Replace') }, $true) | Select-Object -First 1
    foreach ($Node in $Nodes) {
        $NodeName = $Node.Name; $Generated = Join-Path $fixtureRoot ($NodeName + '.ps1')
        . ([scriptblock]::Create($generateCode.Extent.Text))
        Assert ((Get-Content -LiteralPath $Generated -Raw).Contains("Name=$NodeName; IP=$($Node.IP)")) 'Delivered configuration must contain the selected name and original IP.'
    }
    $normalCopies = @(
        @{ Source = 'host-configure'; Dest = 'C:\ISO\12.Node-Configure.ps1' },
        @{ Source = 'host-arc'; Dest = 'C:\ISO\14.Node-ArcRegister.ps1' },
        @{ Source = 'host-console'; Dest = 'C:\ISO\ALFGuestConsole.ps1' },
        @{ Source = 'host-runner'; Dest = 'C:\ISO\ALFGuestStepRunner.ps1' },
        @{ Source = 'host-status'; Dest = 'C:\ISO\ALFGuestStatus.ps1' },
        @{ Source = 'host-display'; Dest = 'C:\ISO\ALFGuestDisplay.ps1' },
        @{ Source = 'host-launcher'; Dest = 'C:\ISO\Launch-ALFNodeConsole.cmd' }
    )
    Test-ALFNodeCopyList $normalCopies
    Assert $true 'The normal seven-file delivery must not fail when there are zero extras.'
    $fileListCode = @($prepareAst.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -in '$CommonFiles', '$RetiredFiles' })
    . ([scriptblock]::Create(($fileListCode | ForEach-Object { $_.Extent.Text }) -join "`n"))
    Assert ($fileListCode.Count -eq 2 -and $CommonFiles -notcontains 'AzureLocal-DeploymentTroubleshooter.ps1' -and $RetiredFiles -contains 'AzureLocal-DeploymentTroubleshooter.ps1') 'Step 10 no longer delivers the node troubleshooter and removes the copy older releases left.'
    Assert ($prepare.IndexOf('Remove-Item -LiteralPath $path') -gt 0 -and $prepare.IndexOf('Remove-Item -LiteralPath $path') -lt $prepare.IndexOf('Copy-VMFile -Name') -and $prepare.Contains('-notin $CopyList.Dest')) 'Retired files are removed before copying and never when a delivered file has the same path.'
    Test-ALFNodeCopyList @($normalCopies + @{ Source = 'extra-readme'; Dest = 'C:\ISO\notes.txt' })
    Assert $true 'An extra file with a unique destination must be allowed.'
    $collisionMessage = ''
    try { Test-ALFNodeCopyList @($normalCopies + @{ Source = 'extra-launcher'; Dest = 'c:\iso\launch-alfnodeconsole.cmd' }) }
    catch { $collisionMessage = $_.Exception.Message }
    Assert ($collisionMessage -match 'Launch-ALFNodeConsole.cmd' -and $collisionMessage -match 'host-launcher' -and $collisionMessage -match 'extra-launcher') 'A true case-insensitive collision must list its path and both source files.'

    $deliverySources = Join-Path $fixtureRoot 'delivery-sources'
    $deliveryNode = Join-Path $fixtureRoot 'delivery-node'
    $null = New-Item -Path $deliverySources, $deliveryNode -ItemType Directory
    foreach ($name in '11.Host-PrepareNodes.ps1', '12.Node-Configure.ps1', '14.Node-ArcRegister.ps1', 'ALFGuestConsole.ps1', 'ALFGuestStepRunner.ps1', 'ALFGuestStatus.ps1', 'ALFGuestDisplay.ps1', 'Launch-ALFNodeConsole.cmd') {
        Set-Content -LiteralPath (Join-Path $deliverySources $name) -Value 'fixture only'
    }
    Copy-Item -LiteralPath (Join-Path $deliverySources '12.Node-Configure.ps1') -Destination $deliveryNode
    $noReceipt = Get-ALFNodeDeliveryCheck 'Node3' $deliveryNode $deliverySources 'vm-3'
    Assert ($noReceipt.State -eq 'Attention' -and $noReceipt.Detail -ceq "Node3: Not Synchronized`nCopies last verified: never") 'A generated host script alone must not mark Prepare done.'
    $deliveryReceipt = @{
        NodeName = 'Node3'; VMId = 'vm-3'; VerifiedUtc = '2026-12-21T23:51:30.0000000Z'
        TemplateHash = (Get-FileHash -LiteralPath (Join-Path $deliverySources '12.Node-Configure.ps1')).Hash
        PrepareScriptHash = (Get-FileHash -LiteralPath (Join-Path $deliverySources '11.Host-PrepareNodes.ps1')).Hash
        Files = @(Get-ChildItem -LiteralPath $deliverySources -File | Where-Object Name -ne '11.Host-PrepareNodes.ps1' | ForEach-Object {
            @{ Name = $_.Name; Dest = (Join-Path 'C:\ISO' $_.Name); Hash = (Get-FileHash -LiteralPath $_.FullName).Hash }
        })
    }
    $deliveryReceiptPath = Join-Path $deliveryNode 'ALFNodeDelivery.json'
    $deliveryReceipt | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $deliveryReceiptPath
    $verifiedLocal = [DateTimeOffset]::Parse('2026-12-21T23:51:30Z', [Globalization.CultureInfo]::InvariantCulture).LocalDateTime.ToString("yyyy-MM-dd 'at' HH:mm", [Globalization.CultureInfo]::InvariantCulture)
    $synced = Get-ALFNodeDeliveryCheck 'Node3' $deliveryNode $deliverySources 'vm-3'
    Assert ($synced.State -eq 'Done' -and $synced.Detail -ceq "Node3: Synchronized`nCopies last verified: $verifiedLocal") 'A matching verified-delivery receipt must be accepted, with the verification shown in host local time.'
    $recreated = Get-ALFNodeDeliveryCheck 'Node3' $deliveryNode $deliverySources 'new-vm-id'
    Assert ($recreated.State -eq 'Attention' -and $recreated.Detail -ceq "Node3: Not Synchronized`nCopies last verified: never") 'Recreated VMs must not reuse old delivery receipts.'
    $absent = Get-ALFNodeDeliveryCheck 'Node3' $deliveryNode $deliverySources ''
    Assert ($absent.State -eq 'Attention' -and $absent.Detail -ceq 'Node3: Absent') 'A node VM that does not exist shows Absent, not Not Synchronized.'
    foreach ($name in 'ALFGuestStatus.ps1', 'ALFGuestDisplay.ps1') {
        $savedHash = ($deliveryReceipt.Files | Where-Object Name -eq $name).Hash
        ($deliveryReceipt.Files | Where-Object Name -eq $name).Hash = 'stale helper'
        $deliveryReceipt | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $deliveryReceiptPath
        $helperCheck = Get-ALFNodeDeliveryCheck 'Node3' $deliveryNode $deliverySources 'vm-3'
        Assert ($helperCheck.State -eq 'Attention' -and $helperCheck.Detail -ceq "Node3: Not Synchronized`nCopies last verified: $verifiedLocal`nChanged since: $name - run step 10") 'Both shared helpers are mandatory verified guest files, and the status names the one that differs.'
        ($deliveryReceipt.Files | Where-Object Name -eq $name).Hash = $savedHash
    }
    $deliveryReceipt | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $deliveryReceiptPath
    Set-Content -LiteralPath (Join-Path $deliverySources 'Launch-ALFNodeConsole.cmd') -Value 'changed fixture'
    $stale = Get-ALFNodeDeliveryCheck 'Node3' $deliveryNode $deliverySources 'vm-3'
    Assert ($stale.State -eq 'Attention' -and $stale.Detail -ceq "Node3: Not Synchronized`nCopies last verified: $verifiedLocal`nChanged since: Launch-ALFNodeConsole.cmd - run step 10") 'Updated console files must invalidate old delivery receipts; the status shows when the old copies were verified and which file changed.'
    foreach ($name in '11.Host-PrepareNodes.ps1', 'ALFGuestConsole.ps1') { Add-Content -LiteralPath (Join-Path $deliverySources $name) -Value 'newer build' }
    $stale = Get-ALFNodeDeliveryCheck 'Node3' $deliveryNode $deliverySources 'vm-3'
    Assert ($stale.Detail -ceq "Node3: Not Synchronized`nCopies last verified: $verifiedLocal`nChanged since: 3 files - run step 10") 'More than two changed files are counted instead of listed.'
    Set-Content -LiteralPath $deliveryReceiptPath -Value '{broken'
    Assert ((Get-ALFNodeDeliveryCheck 'Node3' $deliveryNode $deliverySources 'vm-3').State -eq 'Attention') 'Corrupt receipts must fail closed.'
    $isoName = 'AzureLocal24H2.26100.32230.LCM.12.2609.0.3009.x64.en-us.iso'
    $bing = 'https://www.bing.com/?ref=aka&shorturl=hcireleaseimage%2F2609'
    Assert ((Get-ALFAzureLocalIsoFileName $bing "attachment; filename=$isoName; filename*=UTF-8''$isoName" '2609') -eq $isoName) 'Read the ISO name from Content-Disposition.'
    Assert ((Get-ALFAzureLocalIsoFileName '' "attachment; filename*=UTF-8''$isoName" '2609') -eq $isoName) 'Read the encoded Content-Disposition name.'
    Assert ((Get-ALFAzureLocalIsoFileName "https://software-static.download.prss.microsoft.com/dbazure/x/$isoName" '' '2609') -eq $isoName) 'Read the ISO name from the final link.'
    Assert ($null -eq (Get-ALFAzureLocalIsoFileName $bing '' '2609')) 'An unpublished release page is not an ISO name.'
    Assert ($null -eq (Get-ALFAzureLocalIsoFileName '' "attachment; filename=$isoName" '2610')) 'Another release ISO name is not used.'
    Assert ($null -eq (Get-ALFAzureLocalIsoFileName '' 'attachment; filename="..\AzureLocal.LCM.12.2609.0.iso"' '2609')) 'A name with a path is rejected.'
    Assert ($null -eq (Get-ALFAzureLocalIsoFileName '' 'attachment; filename=AzureLocal.LCM.12.2609.0.zip' '2609')) 'Only ISO names are used.'
    Assert ($null -eq (Get-ALFAzureLocalIsoFileName '' "attachment; filename=$isoName" '{{AzureLocalImageRelease}}')) 'A placeholder release gives no name.'
    $defaultIso = Join-Path $fixtureRoot 'AzureLocal-2609.iso'
    & {
        #The server's answers are stood in for; Test-ALFAzureLocalIsoLink must decide from them alone
        $isoUri = "https://azurestackreleases.download.prss.microsoft.com/dbazure/AzureLocal/ComposedImage/12.2609.0.3009/$isoName"
        $global:LinkAnswers = @{}; $global:LinkCalls = @()
        function Get-ALFLinkHeaders([string]$Url, [string]$Method, [int]$TimeoutSeconds) {
            $global:LinkCalls += $Method
            $answer = $global:LinkAnswers[$Method]
            if ($answer -is [string]) { throw $answer }
            return $answer
        }
        function Start-Sleep { }
        $global:LinkAnswers = @{ HEAD = [pscustomobject]@{ Status = 200; Uri = $isoUri; ContentType = 'application/octet-stream'; ContentDisposition = ''; Bytes = [int64]7304046592 } }
        $link = Test-ALFAzureLocalIsoLink 'https://aka.ms/hcireleaseimage/2609' '2609'
        Assert ($link.State -eq 'Iso' -and $link.Name -eq $isoName -and $link.Bytes -eq 7304046592 -and $link.Message -eq "The Azure Local 2609 link leads to $isoName (6.80 GB).") 'A published release link gives Microsoft''s ISO name and size before downloading.'
        $global:LinkAnswers = @{ HEAD = [pscustomobject]@{ Status = 200; Uri = 'https://www.bing.com/?ref=aka&shorturl=hcireleaseimage%2F2611'; ContentType = 'text/html; charset=utf-8'; ContentDisposition = ''; Bytes = [int64]0 } }
        $link = Test-ALFAzureLocalIsoLink 'https://aka.ms/hcireleaseimage/2611' '2611'
        Assert ($link.State -eq 'NotIso' -and $link.Message -like "Microsoft hasn't published the Azure Local image for release 2611 yet: https://aka.ms/hcireleaseimage/2611 leads to a Bing page, not an ISO. Choose an earlier release in the Planning Console*") 'An unpublished release (aka.ms sends it to Bing) is caught before downloading, with what to do.'
        $global:LinkAnswers = @{ HEAD = [pscustomobject]@{ Status = 200; Uri = $isoUri; ContentType = 'application/octet-stream'; ContentDisposition = ''; Bytes = [int64]1 } }
        Assert ((Test-ALFAzureLocalIsoLink 'https://aka.ms/hcireleaseimage/2610' '2610').Message -like "*doesn't lead to that release's ISO*ends at $isoUri (application/octet-stream)*") 'A link that leads to another release''s ISO is not used.'
        $global:LinkCalls = @()
        $global:LinkAnswers = @{ HEAD = [pscustomobject]@{ Status = 405; Uri = $isoUri; ContentType = ''; ContentDisposition = ''; Bytes = [int64]-1 }
                                 GET  = [pscustomobject]@{ Status = 206; Uri = $isoUri; ContentType = 'application/octet-stream'; ContentDisposition = "attachment; filename=$isoName"; Bytes = [int64]7304046592 } }
        $link = Test-ALFAzureLocalIsoLink 'https://aka.ms/hcireleaseimage/2609' '2609'
        Assert ($link.State -eq 'Iso' -and $link.Name -eq $isoName -and ($global:LinkCalls -join ',') -eq 'HEAD,GET') 'A server that refuses HEAD is asked again with a one-byte GET.'
        $global:LinkAnswers = @{ HEAD = [pscustomobject]@{ Status = 404; Uri = $isoUri; ContentType = 'text/html'; ContentDisposition = ''; Bytes = [int64]0 }
                                 GET  = [pscustomobject]@{ Status = 404; Uri = $isoUri; ContentType = 'text/html'; ContentDisposition = ''; Bytes = [int64]0 } }
        Assert ((Test-ALFAzureLocalIsoLink 'https://aka.ms/hcireleaseimage/2609' '2609').Message -like '*(HTTP 404)*') 'A missing file (HTTP 404) is reported as not an ISO, with the status.'
        $global:LinkCalls = @()
        $global:LinkAnswers = @{ HEAD = 'The operation has timed out'; GET = 'The remote name could not be resolved' }
        $link = Test-ALFAzureLocalIsoLink 'https://aka.ms/hcireleaseimage/2609' '2609' 5 2
        Assert ($link.State -eq 'Unreachable' -and ($global:LinkCalls -join ',') -eq 'HEAD,GET,HEAD,GET' -and $link.Message -like "Could not check the Azure Local 2609 ISO link https://aka.ms/hcireleaseimage/2609 (The remote name could not be resolved).*") 'No answer is tried again and then reported with the reason, instead of downloading under a made-up name.'
        $global:LinkCalls = @()
        Assert ((Test-ALFAzureLocalIsoLink 'http://aka.ms/hcireleaseimage/2609' '2609').State -eq 'NotIso' -and $global:LinkCalls.Count -eq 0) 'Only https links are checked.'
        Remove-Variable -Name LinkAnswers, LinkCalls -Scope Global
    }
    $hostSource = Get-Content -LiteralPath (Join-Path $root 'ALFHostConsole.ps1') -Raw
    $startDownload = [regex]::Match($hostSource, '(?s)function Start-ImageDownload.*?\n}').Value
    Assert ($startDownload -match 'Test-ALFAzureLocalIsoLink \$img\.Url \$img\.Release' -and $startDownload -match "(?s)if \(\`$link\.State -ne 'Iso'\) \{.{0,300}?Set-RowState \`$Task\.Id `"Failed`".{0,80}?return" -and $startDownload.IndexOf('Test-ALFAzureLocalIsoLink') -lt $startDownload.IndexOf('Start-BitsTransfer') -and $startDownload -match 'Join-Path \(Split-Path \$img\.Dest\) \$link\.Name') 'Host Console step 3 checks the link before BITS starts, stops as Failed when it is not the ISO, and downloads under Microsoft''s name.'
    foreach ($imageScript in '01.Host-PrepareDataDisk.ps1', '10.Host-CreateNodeVMs.ps1') {
        $imageSource = Get-Content -LiteralPath (Join-Path $root $imageScript) -Raw
        Assert ($imageSource -match "\`$IsoLink = Test-ALFAzureLocalIsoLink \S+ \`$AzureLocalImageRelease\s+if \(\`$IsoLink\.State -ne 'Iso'\) \{ throw \`$IsoLink\.Message \}" -and $imageSource -notmatch 'Get-ALFAzureLocalIsoPath') "$imageScript stops before downloading when the release link is not its ISO."
    }
    $ImageScript = '01.Host-PrepareDataDisk.ps1'
    Set-Content -LiteralPath (Join-Path $fixtureRoot $ImageScript) -Value "`$AzureLocalImageRelease = `"2609`"`r`n`$AzureLocalIso = `"$defaultIso`""
    $isoTask = [pscustomobject]@{ Id = 'AzureLocalIso' }
    Assert ((Get-ImageLabel (Get-ImageInfo 'AzureLocalIso')) -eq "(Microsoft's file name for release 2609)") 'A new ISO card shows that Microsoft names the file.'
    Assert ((Get-ImageSaveHint (Get-ImageInfo 'AzureLocalIso')) -like "*$fixtureRoot*keep Microsoft's file name*.LCM.12.2609.*") 'A browser download keeps Microsoft''s name.'
    Assert ((Get-ImageSaveHint @{ Type = 'VHDX'; Dest = 'C:\ISO\Server.vhdx' }) -eq 'Save the file as C:\ISO\Server.vhdx') 'The VHDX keeps its planned name.'
    Assert ((Get-ImageSaveHint @{ Type = 'ISO'; Dest = $null }) -eq '') 'A missing image name gives no save hint.'
    $msIso = Join-Path $fixtureRoot $isoName
    Set-Content -LiteralPath "$msIso.download" -Value 'partial'
    Assert ((Get-TaskCheck $isoTask).State -eq 'Attention') 'An unfinished download under Microsoft''s name is reported.'
    Move-Item -LiteralPath "$msIso.download" -Destination $msIso
    Assert ((Get-ImageInfo 'AzureLocalIso').Dest -eq $msIso) 'A finished download under Microsoft''s name is used.'
    Assert ((Get-ImageLabel (Get-ImageInfo 'AzureLocalIso')) -eq $isoName) 'The ISO card shows Microsoft''s file name.'
    Assert ((Get-TaskCheck $isoTask).State -eq 'Done') 'A finished download under Microsoft''s name counts as done.'
    $cpu = { param($Vmx, $Slat, $Firmware) [pscustomobject]@{ VMMonitorModeExtensions = $Vmx; SecondLevelAddressTranslationExtensions = $Slat; VirtualizationFirmwareEnabled = $Firmware } }
    $virt = Test-ALFHyperVCapable -Processor (& $cpu $true $true $true) -HyperVInstalled $false -VbsStatus 0
    Assert ($virt.State -eq 'Capable' -and $virt.Details -eq 'Virtualization extensions: yes, SLAT: yes, enabled in firmware: yes') 'Nested virtualization reads as able to run Hyper-V.'
    $virt = Test-ALFHyperVCapable -Processor (& $cpu $false $false $false) -HyperVInstalled $false -VbsStatus 0
    Assert ($virt.State -eq 'NotCapable' -and $virt.Reason -match "can't run Hyper-V") 'A VM size without nested virtualization is not able to run Hyper-V.'
    $virt = Test-ALFHyperVCapable -Processor (& $cpu $false $false $false) -HyperVInstalled $false -VbsStatus 2
    Assert ($virt.State -eq 'Unknown' -and $virt.Reason -match 'Virtualization-based security') 'Virtualization-based security hides the CPU settings, so it is not a clear no.'
    Assert ((Test-ALFHyperVCapable -Processor (& $cpu $false $false $false) -HyperVInstalled $true -VbsStatus 0).State -eq 'Capable') 'Hyper-V already installed proves the VM can run it.'
    Assert ((Test-ALFHyperVCapable -Processor $null -HyperVInstalled $false -VbsStatus $null).State -eq 'Unknown') 'Unreadable CPU settings are not a clear no.'
    Assert ((Test-ALFHyperVCapable -Processor (& $cpu $true $false $true) -HyperVInstalled $false -VbsStatus 0).State -eq 'Unknown') 'Incomplete CPU settings are not a clear no.'
    Assert ((Test-ALFHyperVCapable -Processor (& $cpu $true $true $null) -HyperVInstalled $false -VbsStatus 0).State -eq 'Capable') 'An unreported firmware setting does not block a capable CPU.'
    $script:VirtCheck = @{ State = 'NotCapable'; Reason = "This VM size can't run Hyper-V."; Details = 'x' }
    $diskCheck = Get-TaskCheck ([pscustomobject]@{ Id = 'Disk' })
    Assert ($diskCheck.State -eq 'Attention' -and $diskCheck.Detail -match 'resize the Azure VM') 'The step 1 card flags a VM size that cannot run Hyper-V.'
    $hyperVTask = [pscustomobject]@{ Id = 'HyperV' }
    function Get-Service { param($Name, $ErrorAction) if ($script:VmmsStatus) { [pscustomobject]@{ Name = $Name; Status = $script:VmmsStatus } } }
    function Get-WindowsFeature { param($Name, $ErrorAction) $script:FeatureCalls += $ProgressPreference; $script:Feature }
    $progressBefore = $ProgressPreference
    try {
        $ProgressPreference = 'Continue'
        $script:FeatureCalls = @(); $script:VmmsStatus = 'Running'; $script:Feature = $null
        Assert ((Get-TaskCheck $hyperVTask).State -eq 'Done' -and $script:FeatureCalls.Count -eq 0) 'A running Hyper-V service is done without the slow feature lookup.'
        $script:VmmsStatus = $null; $script:Feature = [pscustomobject]@{ Installed = $false; InstallState = 'Available' }
        Assert ((Get-TaskCheck $hyperVTask).State -eq 'NotDone' -and ($script:FeatureCalls -join ',') -eq 'SilentlyContinue') 'Without Hyper-V the feature lookup runs with no progress bar.'
        $script:Feature = [pscustomobject]@{ Installed = $true; InstallState = 'InstallPending' }
        Assert ((Get-TaskCheck $hyperVTask).Detail -match 'Restart the host to finish installing') 'A pending Hyper-V install asks for a restart.'
        $script:VmmsStatus = 'Stopped'; $script:Feature = [pscustomobject]@{ Installed = $true; InstallState = 'Installed' }
        Assert ((Get-TaskCheck $hyperVTask).State -eq 'Attention') 'Installed Hyper-V with a stopped service needs attention.'
        Assert ($ProgressPreference -eq 'Continue') 'Hiding the bar does not change the console''s own progress setting.'
    }
    finally { Remove-Item function:Get-Service, function:Get-WindowsFeature; $ProgressPreference = $progressBefore }
    #Step 9 status: one line per planned node with its Hyper-V state, or Absent
    $savedNodeNames = $NodeNames
    function Get-VM { param($Name, $ErrorAction) if ($script:VmStates.ContainsKey($Name)) { [pscustomobject]@{ Name = $Name; State = $script:VmStates[$Name] } } }
    try {
        $NodeNames = @('AzL2001Node1', 'AzL2001Node2', 'AzL2001Node3')
        $nodesTask = [pscustomobject]@{ Id = 'Nodes' }
        $script:VmStates = @{ AzL2001Node1 = 'Running'; AzL2001Node2 = 'Off' }
        $nodesCheck = Get-TaskCheck $nodesTask
        Assert ($nodesCheck.State -eq 'Attention' -and $nodesCheck.Detail -ceq "AzL2001Node1: Running`nAzL2001Node2: Off`nAzL2001Node3: Absent") 'Step 9 lists every planned node with its state, and Absent for a VM not created yet.'
        $script:VmStates.AzL2001Node3 = 'Running'
        Assert ((Get-TaskCheck $nodesTask).State -eq 'Done') 'Step 9 is done when every planned node VM exists.'
        $script:VmStates = @{}
        $nodesCheck = Get-TaskCheck $nodesTask
        Assert ($nodesCheck.State -eq 'NotDone' -and $nodesCheck.Detail -ceq "AzL2001Node1: Absent`nAzL2001Node2: Absent`nAzL2001Node3: Absent") 'Before step 9 runs, every node shows Absent.'
    }
    finally { Remove-Item function:Get-VM; $NodeNames = $savedNodeNames }
    $consoleAst = Read-Ast (Join-Path $root 'ALFHostConsole.ps1')
    $windowXaml = $consoleAst.Find({ param($n) $n -is [Management.Automation.Language.StringConstantExpressionAst] -and $n.Value.StartsWith('<Window ') }, $true).Value
    $hostWindow = [Windows.Markup.XamlReader]::Parse($windowXaml)
    $hostLine = @($hostWindow.FindName('panelHost').Children | ForEach-Object Name)
    Assert (($hostLine -join '|') -eq 'txtHost|badgeHyperV|txtScripts') 'The Hyper-V badge sits on the host line before the scripts folder.'
    foreach ($name in 'badgeHyperV', 'txtHyperV') { $ui[$name] = $hostWindow.FindName($name) }
    foreach ($name in '$Brush', '$Colors') {
        $code = $consoleAst.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq $name } | Select-Object -First 1
        . ([scriptblock]::Create($code.Extent.Text))
    }
    $badge = {
        param($State)
        $script:VirtCheck = if ($State) { @{ State = $State; Reason = "Reason $State."; Details = 'CPU details' } } else { $null }
        Update-HyperVBadge
        @{ Text = $ui.txtHyperV.Text; Color = $ui.badgeHyperV.Background.ToString(); Tip = [string]$ui.badgeHyperV.ToolTip }
    }
    $shown = & $badge 'NotCapable'
    Assert ($shown.Text -eq 'Hyper-V capable: No' -and $shown.Color -eq '#FFA4262C' -and $shown.Tip -match 'Reason NotCapable\. CPU details' -and $shown.Tip -match 'Resize the Azure VM') 'A VM that cannot run Hyper-V shows a red No badge with the resize advice.'
    $shown = & $badge 'Capable'
    Assert ($shown.Text -eq 'Hyper-V capable: Yes' -and $shown.Color -eq '#FF107C10' -and $shown.Tip -eq 'Reason Capable. CPU details') 'A capable VM shows a green Yes badge.'
    $shown = & $badge 'Unknown'
    Assert ($shown.Text -eq 'Hyper-V capable: Unknown' -and $shown.Color -eq '#FF8A6100' -and $shown.Tip -match 'Step 1 checks again') 'An unclear check shows an amber Unknown badge.'
    $shown = & $badge $null
    Assert ($shown.Text -eq 'Hyper-V capable: Unknown' -and $shown.Color -eq '#FF8A6100' -and $shown.Tip -match "Couldn't run the Hyper-V check") 'A failed check shows Unknown, not Yes.'
    $script:VirtCheck = $null
    Assert (-not @(Get-ChildItem -LiteralPath $fixtureRoot -Filter '*.tmp').Count) 'No settings temporary files may remain.'
    Write-Output "PASS: $script:Passed focused node-selection checks; real WPF controls, no provisioning."
}
finally { Remove-Item -LiteralPath $fixtureRoot -Recurse -Force }
