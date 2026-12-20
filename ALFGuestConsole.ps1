# Version: ALF Lab Builder 2.2.03
# Shared DC/admin/node console. Completion is detected from this guest.
param([Parameter(Mandatory = $true)][ValidateSet('DC', 'Admin', 'Node')][string]$Role)

$ALFVersion = '2.2.03'
$Here = $PSScriptRoot
#Lab names shown on the cards - the domain is filled in by the Planning Console's "Roll out scripts"
$DCName = 'ContosoDC1'
$DomainName = '{{DomainFqdn}}'
try {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase -ErrorAction Stop
}
catch {
    Write-Host "The $Role console cannot load WPF: $($_.Exception.Message). No configuration was run." -ForegroundColor Red
    exit 1
}
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -STA -File `"$PSCommandPath`" -Role $Role"
    return
}
if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
    Start-Process powershell.exe -ArgumentList "-NoProfile -STA -File `"$PSCommandPath`" -Role $Role"
    return
}
try {
    foreach ($file in 'ALFGuestStatus.ps1', 'ALFGuestDisplay.ps1') {
        $path = Join-Path $Here $file
        $text = Get-Content -LiteralPath $path -Raw -ErrorAction Stop
        if ($text -notmatch ('(?m)^# Version: ALF Lab Builder ' + [regex]::Escape($ALFVersion) + '(?:\s|$)')) {
            throw "$file is not from this release; redeliver the complete guest console."
        }
        . $path
    }
}
catch { Write-Host "Console helpers could not load: $($_.Exception.Message). No configuration was run." -ForegroundColor Red; exit 1 }

function Get-GuestTasks([string]$GuestRole) {
    switch ($GuestRole) {
        'DC' {
            @(
                [pscustomobject]@{ Id='Network'; Script='06dc.DC-SetNameAndIP.ps1'; Needs=@(); Title='Set the DC name and network'; Text='Set the static IP and computer name. Restarts if renamed.' }
                [pscustomobject]@{ Id='Forest'; Script='07dc.DC-CreateForest.ps1'; Needs=@('Network'); Title='Create the domain'; Text='Install AD DS and DNS, then promote and restart the DC.' }
                [pscustomobject]@{ Id='DNS'; Script='08dc.DC-PostConfig.ps1'; Needs=@('Forest'); Title='Configure DNS and optional DHCP'; Text='Set DNS forwarders, reverse lookup and the planned DHCP scope.' }
                [pscustomobject]@{ Id='Artifacts'; Script='09dc.DC-PrepareADForAzureLocal.ps1'; Needs=@('DNS'); Title='Install Azure Local AD tools'; Text='Install the preparation module; optionally create the cluster OU/account.' }
            )
        }
        'Admin' {
            $bullet = [char]0x2022
            @(
                [pscustomobject]@{ Id='Tools'; Script='08adm.Admin-Configure.ps1'; Part='Tools'; Needs=@()
                    Title='Configure Admin Station tools'
                    Text="$bullet Install management tools (Hyper-V, Failover Cluster, AD, DNS, Group Policy)"
                    NoteAfter="Wait until $DCName has been configured with AD and DNS before continuing." }
                [pscustomobject]@{ Id='Network'; Script='08adm.Admin-Configure.ps1'; Part='Network'; Needs=@('Tools')
                    Title='Configure Admin Station networking'
                    Text="$bullet Set static IP address, gateway, DNS" }
                [pscustomobject]@{ Id='Identity'; Script='08adm.Admin-Configure.ps1'; Part='Identity'; Needs=@('Network')
                    Title='Configure Admin Station identity'
                    Text="$bullet Change the computer name`n$bullet Join the domain: $DomainName`n$bullet Restart" }
            )
        }
        'Node' {
            @(
                [pscustomobject]@{ Id='Configure'; Script='12.Node-Configure.ps1'; Needs=@(); Title='Configure this node'; Text='Set networking and the local admin. Includes destructive data-disk cleanup.'; Destructive=$true }
                [pscustomobject]@{ Id='Arc'; Script='14.Node-ArcRegister.ps1'; Needs=@('Configure'); Title='Register with Azure Arc'; Text='Register this node in Azure. May update and restart before finishing.' }
            )
        }
    }
}

function Write-GuestLog([string]$Text) {
    $ui.txtLog.AppendText("[$(Get-Date -Format 'HH:mm:ss')] $Text`r`n")
    $ui.txtLog.ScrollToEnd()
}
function Save-GuestState {
    $state = [ordered]@{ Role=$Role; Version=$ALFVersion; SchemaVersion=2; Steps=$script:Records }
    if ($Role -eq 'Node') {
        $state.TargetSolutionVersionOverride = $script:NodeTargetVersion
        $state.TargetSolutionVersionRemoved = [bool]$script:NodeTargetVersionRemoved
    }
    $temp = $StateFile + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        $state | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $temp -Encoding UTF8 -ErrorAction Stop
        # Ordinary $null binds to an empty backup path in Windows PowerShell.
        if (Test-Path -LiteralPath $StateFile) { [IO.File]::Replace($temp, $StateFile, [NullString]::Value) }
        else { [IO.File]::Move($temp, $StateFile) }
    }
    finally { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force } }
}
function Update-GuestTargetVersionEditor {
    $busy = @($script:Processes.Values | Where-Object { -not $_.HasExited }).Count -gt 0
    $dirty = $ui.txtTargetVersion.Text.Trim() -cne $script:NodeTargetVersion
    $ui.txtTargetVersion.IsEnabled = -not $busy
    #While removed, Apply with blank text restores the delivered script default.
    $ui.btnApplyTargetVersion.IsEnabled = -not $busy -and ($dirty -or $script:NodeTargetVersionRemoved)
    $ui.btnRemoveTargetVersion.IsEnabled = -not $busy -and -not $script:NodeTargetVersionRemoved
    $script:Cards.Arc.run.IsEnabled = -not $busy -and -not $dirty -and $script:Current.Arc.RunAllowed
    $script:Cards.Arc.run.ToolTip = if ($dirty) { 'Apply the target version change or restore the saved text before running Arc.' } elseif (-not $script:Current.Arc.RunAllowed) { $script:Current.Arc.Detail } elseif ($script:NodeTargetVersionRemoved) { 'Run Arc with no target version (removed on this node); pick one from the list when the script runs.' } else { 'Run Arc with the displayed target version.' }
}
function Resolve-GuestReplacedTargetVersion([string]$Version) {
    $newer = Get-ALFTargetSolutionVersionReplacement $Version
    if (-not $newer) { return $Version }
    $message = "$(Get-ALFTargetSolutionVersionWarning $Version)`n`nSave $newer instead?`n`nYes = save $newer (recommended)`nNo = save $Version anyway"
    if ([Windows.MessageBox]::Show($window, $message, 'Replaced target version', 'YesNo', 'Warning', 'Yes') -eq 'Yes') { return $newer }
    return $Version
}
function Apply-GuestTargetVersion {
    if (@($script:Processes.Values | Where-Object { -not $_.HasExited }).Count) { Write-GuestLog 'Wait for the current step window to close before changing the target version.'; return }
    $previous = $script:NodeTargetVersion
    $previousRemoved = $script:NodeTargetVersionRemoved
    try {
        $script:NodeTargetVersion = Resolve-GuestReplacedTargetVersion (ConvertTo-ALFGuestTargetVersion $ui.txtTargetVersion.Text)
        $script:NodeTargetVersionRemoved = $false
        Save-GuestState
        if ($script:NodeTargetVersion -and -not $ui.txtTargetVersion.Items.Contains($script:NodeTargetVersion)) { $ui.txtTargetVersion.Items.Add($script:NodeTargetVersion) | Out-Null }
        $ui.txtTargetVersion.Text = $script:NodeTargetVersion
        Write-GuestLog 'Target version saved on this node for the next Arc run. Blank uses the version planned in the Planning Console (if any); no registration or update was started.'
    }
    catch {
        $script:NodeTargetVersion = $previous
        $script:NodeTargetVersionRemoved = $previousRemoved
        $message = "Target version was not saved: $($_.Exception.Message)"
        Write-GuestLog $message
        [Windows.MessageBox]::Show($window, $message, 'Target version', 'OK', 'Warning') | Out-Null
    }
    Refresh-GuestStatus
}
function Remove-GuestTargetVersion {
    if (@($script:Processes.Values | Where-Object { -not $_.HasExited }).Count) { Write-GuestLog 'Wait for the current step window to close before changing the target version.'; return }
    $previous = $script:NodeTargetVersion
    $previousRemoved = $script:NodeTargetVersionRemoved
    try {
        $script:NodeTargetVersion = ''
        $script:NodeTargetVersionRemoved = $true
        Save-GuestState
        $ui.txtTargetVersion.Text = ''
        Write-GuestLog 'Target version removed on this node. The next Arc run sends no version and offers a list to pick from, even if one was planned. Apply a version (or blank) to undo; nothing was started.'
    }
    catch {
        $script:NodeTargetVersion = $previous
        $script:NodeTargetVersionRemoved = $previousRemoved
        $message = "Target version was not removed: $($_.Exception.Message)"
        Write-GuestLog $message
        [Windows.MessageBox]::Show($window, $message, 'Target version', 'OK', 'Warning') | Out-Null
    }
    Refresh-GuestStatus
}
function Start-GuestDeploymentTroubleshooter {
    $path = Join-Path $Here 'ALFDeploymentTroubleshooter.ps1'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        Write-GuestLog 'ALFDeploymentTroubleshooter.ps1 is not in this folder. Run step 8 (Copy files) again in the Host Console to deliver it.'
        return
    }
    try {
        Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$path`"" -WorkingDirectory $Here -ErrorAction Stop
        Write-GuestLog 'Opened the deployment troubleshooter in its own window. It connects to a node with PowerShell remoting and only reads.'
    }
    catch { Write-GuestLog "Could not open the deployment troubleshooter: $($_.Exception.Message)" }
}
$AdminLinks = [ordered]@{
    WacWhatsNew = 'https://techcommunity.microsoft.com/blog/windows-admin-center-blog/virtualization-mode-in-windows-admin-center-is-now-generally-available/4573651'
    WacDownload = 'https://aka.ms/DownloadWAC'
    AzureCliMsi = 'https://aka.ms/installazurecliwindowsx64'
}
$AzureCliWinget = 'winget install -e --id Microsoft.AzureCLI --source winget --accept-source-agreements --accept-package-agreements'
function Open-GuestLink([string]$Name, [string]$Url) {
    try {
        Start-Process $Url -ErrorAction Stop
        Write-GuestLog "Opened $Name in the browser: $Url"
    }
    catch { Write-GuestLog "Could not open $Name ($($_.Exception.Message)). Copy this link into a browser: $Url" }
}
function Start-GuestAzureCliInstall {
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
        Write-GuestLog "winget was not found for this user. Sign out and back in so App Installer finishes registering, then try again, or download the Azure CLI installer: $($AdminLinks.AzureCliMsi)"
        return
    }
    $command = "$AzureCliWinget; Write-Host ''; Write-Host 'When winget finishes, open a NEW PowerShell window and run: az version' -ForegroundColor Green"
    try {
        Start-Process powershell.exe -ArgumentList "-NoProfile -NoExit -Command `"$command`"" -WorkingDirectory $Here -ErrorAction Stop
        Write-GuestLog "Started the Azure CLI install in its own window: $AzureCliWinget"
    }
    catch { Write-GuestLog "Could not start the Azure CLI install: $($_.Exception.Message). Run this in PowerShell instead: $AzureCliWinget" }
}
function Update-GuestDisplayButtons {
    if ($Role -eq 'Node') { return }
    $size = @()
    try { $size = @(Get-ALFGuestDisplaySize) } catch { }
    $choices = @{ btnDisplay = @(1600, 900); btnDisplay1080 = @(1920, 1080) }
    foreach ($name in $choices.Keys) {
        $selected = $size.Count -eq 2 -and $size[0] -eq $choices[$name][0] -and $size[1] -eq $choices[$name][1]
        $ui[$name].Tag = if ($selected) { 'Selected' } else { $null }
    }
    $minutes = -1
    try { $minutes = Get-ALFGuestDisplayTimeoutMinutes } catch { }
    $ui.btnDisplayTimeout.Tag = if ($minutes -eq 120) { 'Selected' } else { $null }
}
function Set-GuestConsoleDisplay([int]$Width = 1600, [int]$Height = 900, [bool]$ShowWarning = $false) {
    try {
        Write-GuestLog (Set-ALFGuestDisplayResolution $Role $Width $Height)
        $work = [Windows.SystemParameters]::WorkArea
        $window.Width = [Math]::Min(1300, $work.Width)
        $window.Height = [Math]::Min(850, $work.Height)
    }
    catch {
        $message = "Display change skipped: $($_.Exception.Message)"
        Write-GuestLog $message
        if ($ShowWarning) { [Windows.MessageBox]::Show($window, $message, 'Display setting', 'OK', 'Warning') | Out-Null }
    }
    Update-GuestDisplayButtons
}
function Set-GuestDisplayTimeout([bool]$ShowWarning = $false) {
    try { Write-GuestLog (Set-ALFGuestDisplayTimeout $Role 120) }
    catch {
        $message = "Display timeout not changed: $($_.Exception.Message)"
        Write-GuestLog $message
        if ($ShowWarning) { [Windows.MessageBox]::Show($window, $message, 'Display setting', 'OK', 'Warning') | Out-Null }
    }
    Update-GuestDisplayButtons
}
function Test-GuestScript($Task) {
    $path = Join-Path $Here $Task.Script
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return "Missing $($Task.Script); redeliver the guest files." }
    $text = Get-Content -LiteralPath $path -Raw -ErrorAction Stop
    $requiredText = $text.Replace('{{TimeZone}}', '').Replace('{{LocalAdminPassword}}', '')
    if ($requiredText -match '\{\{[A-Za-z0-9_]+\}\}|__NODENAME__|__NODEIP__') { return "Unfilled $($Task.Script); redeliver its prepared copy." }
    if ($text -notmatch ('(?m)^# Version: ALF Lab Builder ' + [regex]::Escape($ALFVersion) + '(?:\s|$)')) { return "Wrong release: $($Task.Script)." }
    return $null
}
function Get-GuestStatus($Task) {
    $running = $false
    if ($script:Processes.ContainsKey($Task.Id)) {
        $process = $script:Processes[$Task.Id]
        if (-not $process.HasExited) { $running=$true }
        else { $process.Dispose(); $script:Processes.Remove($Task.Id) }
    }
    if ($running) { return New-ALFGuestCheck 'Running' 'In its own PowerShell window.' $false }
    try { $problem = Test-GuestScript $Task }
    catch { return New-ALFGuestCheck 'Attention' "Script could not be inspected: $($_.Exception.Message)" $false }
    if ($problem) { return New-ALFGuestCheck 'Attention' $problem $false }
    $check = Get-ALFGuestTaskCheck $Task $Role $Here
    $record = $script:Records[$Task.Id]
    $receipt = $null; $receiptError = ''
    if ($record.ResultPath -and (Test-Path -LiteralPath $record.ResultPath)) {
        try {
            $receipt = Get-Content -LiteralPath $record.ResultPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            if ($receipt.ExitCode -isnot [int] -and $receipt.ExitCode -isnot [long]) { throw 'Result has no valid exit code.' }
        }
        catch { $receiptError = "Step result could not be read: $($_.Exception.Message)" }
    }
    return Resolve-ALFGuestTaskState $check $record $false $receipt $receiptError
}
function Set-GuestCardState($Card, $Check) {
    $Card.status.Text = $StateText[$Check.State]
    $Card.status.Foreground = $Colors[$Check.State]
    $Card.statusDetail.Text = $Check.Detail
    $Card.numBack.Background = if ($Check.State -eq 'Done') { $Colors.Done } else { $Colors.Running }
}
function Refresh-GuestNodeDetails {
    try {
        $ui.txtArcValues.Text = Get-ALFGuestArcSettingsText $Here $script:NodeTargetVersion $script:NodeTargetVersionRemoved
        $ui.txtArcValues.Foreground = if ($ui.txtArcValues.Text.Contains("`nWARNING: ")) { $Colors.Attention } else { $Colors.NotDone }
        $script:ArcValuesError = ''
    }
    catch {
        $message = "Arc values unavailable: $($_.Exception.Message)"
        $ui.txtArcValues.Text = $message
        $ui.txtArcValues.Foreground = $Colors.Attention
        if ($script:ArcValuesError -ne $message) { Write-GuestLog $message }
        $script:ArcValuesError = $message
    }
    try {
        $ui.txtTimeStatus.Text = Get-ALFGuestTimeStatus
        $ui.txtTimeStatus.Foreground = $Colors.NotDone
        $script:TimeStatusError = ''
    }
    catch {
        $message = "Time status unavailable: $($_.Exception.Message)"
        $ui.txtTimeStatus.Text = $message
        $ui.txtTimeStatus.Foreground = $Colors.Attention
        if ($script:TimeStatusError -ne $message) { Write-GuestLog $message }
        $script:TimeStatusError = $message
    }
}
function Refresh-GuestStatus {
    $busy = @($script:Processes.Values | Where-Object { -not $_.HasExited }).Count -gt 0
    $done = 0
    foreach ($task in $Tasks) {
        $check = Get-GuestStatus $task
        $script:Current[$task.Id] = $check
        $card = $script:Cards[$task.Id]
        Set-GuestCardState $card $check
        $card.run.IsEnabled = -not $busy -and $check.RunAllowed
        $card.run.ToolTip = if ($check.RunAllowed) { 'Run this setup script.' } else { $check.Detail }
        $card.open.IsEnabled = Test-Path -LiteralPath (Join-Path $Here $task.Script)
        if ($check.State -eq 'Done') { $done++ }
    }
    foreach ($name in 'btnDisplay','btnDisplay1080','btnDisplayTimeout') { $ui[$name].IsEnabled = -not $busy }
    Update-GuestDisplayButtons
    $ui.txtProgress.Text = "$done of $($Tasks.Count) steps done"
    if ($Role -eq 'Node') {
        Refresh-GuestNodeDetails
        Update-GuestTargetVersionEditor
    }
}
function New-GuestDestructiveDialog([string]$ComputerName) {
    $dialogXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="STOP - destructive disk cleanup" Width="640" SizeToContent="Height" ResizeMode="NoResize"
        WindowStartupLocation="CenterOwner" ShowInTaskbar="False" FontFamily="Segoe UI" FontSize="15" Background="White">
  <Border Name="frame" BorderBrush="#C50F1F" BorderThickness="8">
    <StackPanel>
      <Border Name="banner" Background="#C50F1F" Padding="16,14">
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <Grid Name="stopSign" Width="76" Height="76" VerticalAlignment="Center">
            <Polygon Points="22,0 54,0 76,22 76,54 54,76 22,76 0,54 0,22" Fill="White"/>
            <Polygon Points="24,5 52,5 71,24 71,52 52,71 24,71 5,52 5,24" Fill="#A4262C"/>
            <TextBlock Text="STOP" Foreground="White" FontSize="19" FontWeight="Black" HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Grid>
          <StackPanel Grid.Column="1" Margin="16,0,0,0" VerticalAlignment="Center">
            <TextBlock Text="DESTRUCTIVE DISK CLEANUP" Foreground="White" FontSize="24" FontWeight="Bold" TextWrapping="Wrap"/>
            <TextBlock Name="txtTarget" Foreground="White" FontSize="16" FontWeight="SemiBold" TextWrapping="Wrap" Margin="0,4,0,0"/>
          </StackPanel>
        </Grid>
      </Border>
      <StackPanel Margin="20,16,20,8">
        <TextBlock TextWrapping="Wrap" FontWeight="SemiBold"
                   Text="Configure this node removes every storage pool and clears all eligible data disks (every disk that is not boot, system or USB) on this computer. Cleared data cannot be recovered."/>
        <Border Background="#FDE7E9" BorderBrush="#C50F1F" BorderThickness="2" CornerRadius="4" Padding="12,8" Margin="0,12,0,0">
          <TextBlock TextWrapping="Wrap" Foreground="#A4262C" FontWeight="Bold"
                     Text="NEVER run this on a node that is already part of a deployed Azure Local cluster. Only continue on a new node you are building for the first time."/>
        </Border>
        <TextBlock TextWrapping="Wrap" Foreground="#444444" Margin="0,12,0,0" Text="Not sure? Choose Cancel. Enter and Esc both cancel."/>
      </StackPanel>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="20,8,20,18">
        <Button Name="btnCancel" Content="Cancel - keep my disks" IsDefault="True" IsCancel="True" MinWidth="200" Height="40" Margin="0,0,10,0" FontWeight="SemiBold"/>
        <Button Name="btnErase" Content="Erase disks and configure" MinWidth="240" Height="40" Background="#C50F1F" Foreground="White" BorderBrush="#750B1C" FontWeight="Bold">
          <Button.Template>
            <ControlTemplate TargetType="Button">
              <Border Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="2" CornerRadius="3" Padding="14,0">
                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
              </Border>
              <ControlTemplate.Triggers>
                <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#A4262C"/></Trigger>
                <Trigger Property="IsPressed" Value="True"><Setter TargetName="bd" Property="Background" Value="#750B1C"/></Trigger>
                <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="Black"/></Trigger>
              </ControlTemplate.Triggers>
            </ControlTemplate>
          </Button.Template>
        </Button>
      </StackPanel>
    </StackPanel>
  </Border>
</Window>
'@
    $dialog = [Windows.Markup.XamlReader]::Parse($dialogXaml)
    $dialog.FindName('txtTarget').Text = "This erases data on THIS node: $ComputerName"
    # One slow pulse per second (well under the 3-flashes-per-second safety limit).
    $pulse = New-Object Windows.Media.Animation.ColorAnimation
    $pulse.From = [Windows.Media.Color]::FromRgb(0x75, 0x0B, 0x1C)
    $pulse.To = [Windows.Media.Color]::FromRgb(0xE8, 0x11, 0x23)
    $pulse.Duration = [Windows.Duration]::new([TimeSpan]::FromMilliseconds(500))
    $pulse.AutoReverse = $true
    $pulse.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
    $flash = New-Object Windows.Media.SolidColorBrush $pulse.From
    $dialog.FindName('banner').Background = $flash
    $dialog.FindName('frame').BorderBrush = $flash
    $flash.BeginAnimation([Windows.Media.SolidColorBrush]::ColorProperty, $pulse)
    $dialog.FindName('btnErase').Add_Click({ param($s) [Windows.Window]::GetWindow($s).DialogResult = $true })
    $dialog.Add_Loaded({
        param($s)
        $s.FindName('btnCancel').Focus() | Out-Null
        try { [System.Media.SystemSounds]::Hand.Play() } catch { }
    })
    $dialog
}
function Confirm-GuestDestructiveStep {
    try {
        $dialog = New-GuestDestructiveDialog $env:COMPUTERNAME
        $dialog.Owner = $window
        return [bool]$dialog.ShowDialog()
    }
    catch {
        Write-GuestLog "The red warning window could not open ($($_.Exception.Message)); using a standard warning."
        $message = "STOP: this removes storage pools and clears eligible data disks on THIS node ($env:COMPUTERNAME). Never run it on a deployed cluster.`n`nErase the disks and configure this node?"
        return ([Windows.MessageBox]::Show($window, $message, 'STOP - destructive disk cleanup', 'YesNo', 'Stop', 'No') -eq 'Yes')
    }
}
function Start-GuestStep([string]$Id) {
    $task = $Tasks | Where-Object Id -eq $Id | Select-Object -First 1
    if (-not $task) { throw "Unknown guest step '$Id'." }
    if (@($script:Processes.Values | Where-Object { -not $_.HasExited }).Count) { Write-GuestLog 'Wait for the current step window to close.'; return }
    if ($Role -eq 'Node' -and $Id -eq 'Arc' -and $ui.txtTargetVersion.Text.Trim() -cne $script:NodeTargetVersion) {
        Write-GuestLog 'Apply the target version change or restore the saved text before running Arc.'
        return
    }
    Refresh-GuestStatus
    $check = $script:Current[$Id]
    if (-not $check.RunAllowed) { Write-GuestLog $check.Detail; return }
    $missing = @($task.Needs | Where-Object { $script:Current[$_].State -ne 'Done' })
    if ($missing.Count) {
        $titles = @($Tasks | Where-Object Id -in $missing | ForEach-Object Title)
        if ([Windows.MessageBox]::Show($window, "These steps are not done yet:`n$($titles -join "`n")`n`nRun this step anyway?", 'Earlier steps incomplete', 'YesNo', 'Warning') -ne 'Yes') { return }
    }
    if ($Role -eq 'Node' -and $Id -eq 'Arc') {
        $targetWarning = try { Get-ALFGuestArcTargetWarning $Here $script:NodeTargetVersion $script:NodeTargetVersionRemoved } catch { '' }
        if ($targetWarning -and [Windows.MessageBox]::Show($window, "$targetWarning`n`nChange 'Target version (next Arc run)' and Apply first.`n`nRun Arc registration anyway?", 'Replaced target version', 'YesNo', 'Warning', 'No') -ne 'Yes') {
            Write-GuestLog "Arc was not started: $targetWarning"
            return
        }
    }
    if ($task.Destructive -and -not (Confirm-GuestDestructiveStep)) {
        Write-GuestLog 'Cancelled the destructive disk cleanup. Nothing was run and no disks were changed.'
        return
    }
    $resultPath = Join-Path $Here ("ALFGuestConsole-$Role-$Id-" + [guid]::NewGuid().ToString('N') + '.json')
    $script:Records[$Id] = @{ Started=(Get-Date).ToString('o'); ResultPath=$resultPath }
    try {
        $runner = Join-Path $Here 'ALFGuestStepRunner.ps1'
        if (-not (Test-Path -LiteralPath $runner -PathType Leaf)) { throw 'ALFGuestStepRunner.ps1 is missing.' }
        Save-GuestState
        $argList = "-NoProfile -STA -File `"$runner`" -ScriptPath `"$(Join-Path $Here $task.Script)`" -ResultPath `"$resultPath`""
        if ($task.Destructive) { $argList += ' -DiskEraseConfirmed' }
        if ($Role -eq 'Node' -and $Id -eq 'Arc' -and $script:NodeTargetVersionRemoved) { $argList += ' -NoTargetSolutionVersion' }
        elseif ($Role -eq 'Node' -and $Id -eq 'Arc' -and $script:NodeTargetVersion) {
            $target = ConvertTo-ALFGuestTargetVersion $script:NodeTargetVersion
            $argList += " -TargetSolutionVersionOverride `"$target`""
        }
        if ($Role -eq 'Admin' -and $task.Part) { $argList += " -Part $($task.Part)" }
        $process = Start-Process powershell.exe -ArgumentList $argList -WorkingDirectory $Here -PassThru -ErrorAction Stop
        $script:Processes[$Id] = $process
        $script:Records[$Id].ProcessId = $process.Id
        $script:Records[$Id].ProcessStarted = $process.StartTime.ToUniversalTime().ToString('o')
        Save-GuestState
        Write-GuestLog "Started $($task.Script). Reopen this console after any restart."
    }
    catch {
        $script:Records[$Id].LaunchError = "Could not start or record the step: $($_.Exception.Message)"
        Write-GuestLog $script:Records[$Id].LaunchError
        try { Save-GuestState }
        catch { Write-GuestLog "Could not save the failure: $($_.Exception.Message)" }
    }
    Refresh-GuestStatus
}

$Tasks = @(Get-GuestTasks $Role)
$StateFile = Join-Path $Here "ALFGuestConsole-$Role-State.json"
$script:Records = @{}
$script:Processes = @{}
$script:Cards = @{}
$script:Current = @{}
$script:ArcValuesError = ''
$script:TimeStatusError = ''
$script:NodeTargetVersion = ''
$script:NodeTargetVersionRemoved = $false
if (Test-Path -LiteralPath $StateFile) {
    try {
        $saved = Get-Content -LiteralPath $StateFile -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        $script:Records = ConvertTo-ALFGuestRecords $saved $Role $ALFVersion @($Tasks | ForEach-Object Id)
        if ($Role -eq 'Node' -and $saved.PSObject.Properties['TargetSolutionVersionOverride']) {
            if ($saved.TargetSolutionVersionOverride -isnot [string]) { throw 'Saved node target version must be text.' }
            $script:NodeTargetVersion = ConvertTo-ALFGuestTargetVersion $saved.TargetSolutionVersionOverride
        }
        if ($Role -eq 'Node' -and $saved.PSObject.Properties['TargetSolutionVersionRemoved']) {
            if ($saved.TargetSolutionVersionRemoved -isnot [bool]) { throw 'Saved node target-version removal must be true or false.' }
            if ($saved.TargetSolutionVersionRemoved -and $script:NodeTargetVersion) { throw 'Saved node target version cannot be both set and removed.' }
            $script:NodeTargetVersionRemoved = $saved.TargetSolutionVersionRemoved
        }
        foreach ($id in $script:Records.Keys) {
            $record = $script:Records[$id]
            if ($record.ProcessId -and $record.ProcessStarted) {
                $process = Get-Process -Id $record.ProcessId -ErrorAction SilentlyContinue
                if ($process -and $process.StartTime.ToUniversalTime().ToString('o') -eq $record.ProcessStarted) { $script:Processes[$id] = $process }
            }
        }
    }
    catch { Write-Host "Cannot safely load guest state: $($_.Exception.Message). Original state preserved." -ForegroundColor Red; exit 1 }
}
$roleTitle = @{ DC='Domain Controller'; Admin='Admin Station'; Node='Azure Local Node' }[$Role]
$next = @{
    DC='Next: finish the admin station and nodes, then prepare the Azure Local deployment.'
    Admin='Next: use the management tools and follow the Azure Local deployment steps.'
    Node='Next: register the other node, review Azure Policy, then deploy from the Azure portal.'
}[$Role]
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="ALF Guest Console" Width="1300" Height="850"
        WindowStartupLocation="CenterScreen" FontFamily="Segoe UI" FontSize="15" Background="#F3F3F3">
  <Window.Resources>
    <Style x:Key="DisplayChoice" TargetType="Button">
      <Style.Triggers>
        <Trigger Property="Tag" Value="Selected">
          <Setter Property="Background" Value="#0B5394"/>
          <Setter Property="BorderBrush" Value="#073763"/>
          <Setter Property="Foreground" Value="White"/>
          <Setter Property="FontWeight" Value="SemiBold"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="Button">
                <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" SnapsToDevicePixels="True">
                  <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" Margin="{TemplateBinding Padding}" RecognizesAccessKey="True"/>
                </Border>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Trigger>
        <MultiTrigger>
          <MultiTrigger.Conditions><Condition Property="Tag" Value="Selected"/><Condition Property="IsMouseOver" Value="True"/></MultiTrigger.Conditions>
          <Setter Property="Background" Value="#0E66B5"/>
        </MultiTrigger>
        <MultiTrigger>
          <MultiTrigger.Conditions><Condition Property="Tag" Value="Selected"/><Condition Property="IsEnabled" Value="False"/></MultiTrigger.Conditions>
          <Setter Property="Opacity" Value="0.6"/>
        </MultiTrigger>
      </Style.Triggers>
    </Style>
  </Window.Resources>
  <DockPanel Margin="12">
    <StackPanel DockPanel.Dock="Top" Margin="0,0,0,8">
      <WrapPanel>
        <TextBlock Name="txtTitle" FontSize="22" FontWeight="SemiBold" Foreground="#0B5394"/>
        <Border Background="#0B5394" CornerRadius="4" Padding="8,2" Margin="12,4,0,4" VerticalAlignment="Center">
          <TextBlock Name="txtVersion" Foreground="White" FontWeight="SemiBold"/>
        </Border>
        <TextBlock Name="txtProgress" FontSize="16" Foreground="#444444" Margin="16,0,0,0" VerticalAlignment="Center"/>
      </WrapPanel>
      <TextBlock Name="txtMachine" Foreground="Gray" TextWrapping="Wrap" Margin="0,2,0,0"/>
    </StackPanel>
    <Grid DockPanel.Dock="Bottom" Margin="0,10,0,0">
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="110"/></Grid.RowDefinitions>
      <TextBlock Name="txtNext" Grid.Row="0" TextWrapping="Wrap" Foreground="#444444" Margin="0,0,0,8"/>
      <WrapPanel Grid.Row="1" Margin="0,0,0,8">
        <Button Name="btnRefresh" Content="Refresh status" Width="150" Margin="0,0,8,0"/>
        <Button Name="btnFolder" Content="Open scripts folder" Width="175" Margin="0,0,8,0"/>
        <Button Name="btnDisplay" Content="1600 x 900 display" Width="165" Margin="0,0,8,0" Style="{StaticResource DisplayChoice}"
                ToolTip="Set this desktop to 1600 x 900 when supported. The button turns blue while the desktop is 1600 x 900."/>
        <Button Name="btnDisplay1080" Content="1920 x 1080 display" Width="175" Margin="0,0,8,0" Style="{StaticResource DisplayChoice}"
                ToolTip="Set this desktop to 1920 x 1080 when supported. The button turns blue while the desktop is 1920 x 1080."/>
        <Button Name="btnDisplayTimeout" Content="Turn off display: 2 hours" Width="205" Style="{StaticResource DisplayChoice}"
                ToolTip="Set 'Turn off the display' in the active power plan to 2 hours (powercfg /change monitor-timeout-ac 120 and monitor-timeout-dc 120), so the screen does not go dark after a few minutes. The button turns blue while it is 2 hours."/>
      </WrapPanel>
      <TextBox Name="txtLog" Grid.Row="2" IsReadOnly="True" FontFamily="Consolas" FontSize="13"
               TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" Background="#FFFFFF"/>
    </Grid>
    <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel Name="panelTasks"/></ScrollViewer>
  </DockPanel>
</Window>
'@
$RowXaml = @'
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        BorderBrush="#DDDDDD" BorderThickness="1" Background="White" CornerRadius="4" Padding="10" Margin="0,0,0,6">
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="50"/><ColumnDefinition Width="*"/><ColumnDefinition Width="250"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
    <Border Grid.Column="0" Name="numBack" Width="34" Height="34" CornerRadius="17" Background="#0B5394" VerticalAlignment="Top">
      <TextBlock Name="num" Foreground="White" FontWeight="SemiBold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
    </Border>
    <StackPanel Grid.Column="1" Margin="4,0,12,0">
      <TextBlock Name="title" FontSize="16" FontWeight="SemiBold" TextWrapping="Wrap"/>
      <TextBlock Name="desc" TextWrapping="Wrap" Foreground="#444444" Margin="0,2,0,0"/>
      <TextBlock Name="script" FontFamily="Consolas" FontSize="13" TextWrapping="Wrap" Foreground="Gray" Margin="0,2,0,0"/>
    </StackPanel>
    <StackPanel Grid.Column="2" VerticalAlignment="Center" Margin="0,0,8,0">
      <TextBlock Name="status" FontWeight="SemiBold" TextWrapping="Wrap"/>
      <TextBlock Name="statusDetail" Foreground="Gray" FontSize="13" TextWrapping="Wrap"/>
    </StackPanel>
    <StackPanel Grid.Column="3" Orientation="Horizontal" VerticalAlignment="Center">
      <Button Name="run" Content="Run" Width="100" Height="34" Margin="0,0,6,0" FontWeight="SemiBold"/>
      <Button Name="open" Content="Open script" Width="110" Height="34"/>
    </StackPanel>
  </Grid>
</Border>
'@
$NodeDetailsXaml = @'
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Margin="0,2,0,6">
  <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
  <Border Grid.Column="0" BorderBrush="#DDDDDD" BorderThickness="1" Background="White" CornerRadius="4" Padding="10" Margin="0,0,6,0">
    <StackPanel>
      <TextBlock Text="Arc registration values" FontSize="16" FontWeight="SemiBold" Foreground="#0B5394"/>
      <TextBlock Text="14.Node-ArcRegister.ps1" FontFamily="Consolas" FontSize="13" Foreground="Gray" Margin="0,2,0,4"/>
      <TextBox Name="txtArcValues" IsReadOnly="True" BorderThickness="0" Background="Transparent" Padding="0"
               FontFamily="Consolas" FontSize="13" TextWrapping="Wrap"/>
      <Grid Margin="0,6,0,0">
        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
        <TextBlock Text="Target version (next Arc run):" FontSize="13" VerticalAlignment="Center" Margin="0,0,6,0"/>
        <ComboBox Name="txtTargetVersion" Grid.Column="1" FontFamily="Consolas" FontSize="13" Height="26" IsEditable="True" IsTextSearchEnabled="True">
          <ComboBox.ToolTip>
            <TextBlock FontFamily="Consolas" FontSize="13" Text="Azure Local solution version: Major.YYMM.Build.Revision&#x0a;  12   = major line (12 = OS 26100 / 24H2, new deployments)&#x0a;  2610 = release train, YYMM (2610 = October 2026)&#x0a;  1004 = build family; copy it from Microsoft, do not guess&#x0a;  57   = revision; a re-release gets a higher number and Arc rejects the old one&#x0a;Pick a supported version from the list (newest first), e.g. 12.2610.1004.57&#x0a;Newer release: type its full version from Microsoft Learn&#x0a;'Azure Local release information'.&#x0a;Apply saves it on this node only; it is used the next time Arc runs.&#x0a;Blank + Apply = the version planned in the Planning Console, or a list to pick from if none was planned.&#x0a;Remove = no target version on this node, even if one was planned; Arc offers a list to pick from."/>
          </ComboBox.ToolTip>
          <ComboBox.ItemTemplate><DataTemplate><TextBlock><TextBlock.Style><Style TargetType="TextBlock"><Setter Property="Text" Value="{Binding}"/><Style.Triggers>
            <DataTrigger Binding="{Binding}" Value=""><Setter Property="Text" Value="(blank - planned version, or pick when Arc runs)"/><Setter Property="FontStyle" Value="Italic"/></DataTrigger>
          </Style.Triggers></Style></TextBlock.Style></TextBlock></DataTemplate></ComboBox.ItemTemplate>
        </ComboBox>
        <Button Name="btnApplyTargetVersion" Grid.Column="2" Content="Apply" Width="56" Height="26" Margin="6,0,0,0"/>
        <Button Name="btnRemoveTargetVersion" Grid.Column="3" Content="Remove" Width="64" Height="26" Margin="4,0,0,0"
                ToolTip="Remove the target version on this node now. The next Arc run sends no version and offers a list to pick from, even if the Planning Console planned one. Apply a version (or blank) to undo."/>
      </Grid>
      <TextBlock Name="txtTargetVersionHelp" FontSize="12" Foreground="Gray" TextWrapping="Wrap" Margin="0,4,0,0"
                 Text="Pick from the list or type 12.YYMM.Build.Revision (e.g. 12.2610.1004.57). Arc rejects replaced revisions; find new ones in 'Azure Local release information'. Blank = planned version; Remove = pick from a list when Arc runs."/>
    </StackPanel>
  </Border>
  <Border Grid.Column="1" BorderBrush="#DDDDDD" BorderThickness="1" Background="White" CornerRadius="4" Padding="10" Margin="6,0,0,0">
    <StackPanel>
      <TextBlock Text="Time synchronization (NTP/domain)" FontSize="16" FontWeight="SemiBold" TextWrapping="Wrap" Foreground="#0B5394"/>
      <TextBlock Text="w32tm /query /status" FontFamily="Consolas" FontSize="13" Foreground="Gray" Margin="0,2,0,4"/>
      <TextBox Name="txtTimeStatus" IsReadOnly="True" BorderThickness="0" Background="Transparent" Padding="0"
               FontFamily="Consolas" FontSize="13" TextWrapping="Wrap"/>
    </StackPanel>
  </Border>
</Grid>
'@
#Admin cards 4-6: optional, numbered after the setup steps. They have no status and do not change the setup step count.
$AdminWacXaml = @'
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        BorderBrush="#DDDDDD" BorderThickness="1" Background="White" CornerRadius="4" Padding="10" Margin="0,0,0,6">
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="50"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
    <Border Width="34" Height="34" CornerRadius="17" Background="#0B5394" VerticalAlignment="Top">
      <TextBlock Name="num" Foreground="White" FontWeight="SemiBold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
    </Border>
    <StackPanel Grid.Column="1" Margin="4,0,12,0">
      <TextBlock Text="Windows Admin Center" FontSize="16" FontWeight="SemiBold" TextWrapping="Wrap"/>
      <TextBlock TextWrapping="Wrap" Foreground="#444444" Margin="0,2,0,6"
                 Text="Windows Admin Center v2611 brings WAC A-mode and WAC V-mode together in the same installer."/>
      <Button Name="btnWacWhatsNew" Content="WAC 2611: what's new" Width="190" Height="30" HorizontalAlignment="Left" Margin="0,0,0,6"
              ToolTip="Open the Windows Admin Center 2611 announcement (virtualization mode is now generally available) in the browser."/>
      <TextBlock TextWrapping="Wrap" Foreground="#444444" Margin="0,0,0,6"
                 Text="Only WAC A-mode is intended for use with Azure Local. WAC V-mode is exclusively designed for use with Hyper-V failover clusters running in Windows Server."/>
      <TextBlock TextWrapping="Wrap" Foreground="#444444" Margin="0,0,0,6" Text="Download the installer and install WAC A-mode."/>
      <Button Name="btnWacDownload" Content="Download Windows Admin Center" Width="250" Height="30" HorizontalAlignment="Left"
              ToolTip="Open https://aka.ms/DownloadWAC in the browser to download the latest Windows Admin Center installer."/>
    </StackPanel>
  </Grid>
</Border>
'@
$AdminCliXaml = @'
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        BorderBrush="#DDDDDD" BorderThickness="1" Background="White" CornerRadius="4" Padding="10" Margin="0,0,0,6">
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="50"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
    <Border Width="34" Height="34" CornerRadius="17" Background="#0B5394" VerticalAlignment="Top">
      <TextBlock Name="num" Foreground="White" FontWeight="SemiBold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
    </Border>
    <StackPanel Grid.Column="1" Margin="4,0,12,0">
      <TextBlock Text="Azure CLI" FontSize="16" FontWeight="SemiBold" TextWrapping="Wrap"/>
      <TextBlock TextWrapping="Wrap" Foreground="#444444" Margin="0,2,0,6"
                 Text="Azure CLI can optionally be used on an Admin station for issuing commands to Azure portal."/>
      <Button Name="btnAzureCli" Content="Install Azure CLI (winget)" Width="220" Height="30" HorizontalAlignment="Left"
              ToolTip="Install the Azure CLI with winget in its own PowerShell window. Needs internet access."/>
    </StackPanel>
  </Grid>
</Border>
'@
$AdminDeployXaml = @'
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        BorderBrush="#DDDDDD" BorderThickness="1" Background="White" CornerRadius="4" Padding="10" Margin="0,0,0,6">
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="50"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
    <Border Width="34" Height="34" CornerRadius="17" Background="#0B5394" VerticalAlignment="Top">
      <TextBlock Name="num" Foreground="White" FontWeight="SemiBold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
    </Border>
    <StackPanel Grid.Column="1" Margin="4,0,12,0">
      <TextBlock Text="Monitor the Azure Local deployment" FontSize="16" FontWeight="SemiBold" TextWrapping="Wrap"/>
      <TextBlock TextWrapping="Wrap" Foreground="#444444" Margin="0,2,0,6"
                 Text="Once a deployment is started, progress of actions on the candidate nodes can be monitored with the &quot;Azure Local Deployment Troubleshooter&quot;, which is exclusive to this lab environment. By monitoring the progress of the logs, you can confirm that the deployment is proceeding and quickly identify any steps that might be encountering issues."/>
      <TextBlock TextWrapping="Wrap" Foreground="#444444" Margin="0,0,0,6" Text="This read-only tool does not change any setup steps."/>
      <Button Name="btnDeployTroubleshooter" Content="Open deployment troubleshooter" Width="260" Height="30" HorizontalAlignment="Left"
              ToolTip="Open the deployment troubleshooter in its own window. It connects to a node with PowerShell remoting (sign in as the node's local administrator)."/>
    </StackPanel>
  </Grid>
</Border>
'@
#Shown between the tools step and the networking step of the Admin console
$AdminWaitXaml = @'
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        BorderBrush="#DDBE5C" BorderThickness="1" Background="#FFF6D5" CornerRadius="4" Padding="10,6" Margin="0,0,0,6">
  <TextBlock Name="text" TextWrapping="Wrap" FontWeight="SemiBold" Foreground="#5C4100"/>
</Border>
'@
$Brush = New-Object Windows.Media.BrushConverter
$Colors = @{
    Done=$Brush.ConvertFromString('#107C10'); NotDone=$Brush.ConvertFromString('#605E5C')
    Attention=$Brush.ConvertFromString('#8A6100'); Running=$Brush.ConvertFromString('#0B5394'); Failed=$Brush.ConvertFromString('#A4262C')
}
$StateText = @{ Done='Done'; NotDone='Not started'; Attention='Needs attention'; Running='Running'; Failed='Failed' }
try { $window = [Windows.Markup.XamlReader]::Load([Xml.XmlNodeReader]::new($xaml)) }
catch { Write-Host "Console window failed: $($_.Exception.Message). No configuration was run." -ForegroundColor Red; exit 1 }
$ui = @{}
$xaml.SelectNodes('//*[@Name]') | ForEach-Object { $ui[$_.Name] = $window.FindName($_.Name) }
$window.Title = "3. ALF Lab Builder - $roleTitle Console"
$ui.txtTitle.Text = $window.Title
$ui.txtVersion.Text = "v$ALFVersion"
$ui.txtMachine.Text = "$env:COMPUTERNAME | $roleTitle | Scripts: $Here"
$ui.txtNext.Text = $next
#Azure Local nodes have no desktop: no File Explorer for the scripts folder, no display settings.
if ($Role -eq 'Node') { $ui.btnFolder.Visibility = 'Collapsed'; $ui.btnDisplay.Visibility = 'Collapsed'; $ui.btnDisplay1080.Visibility = 'Collapsed'; $ui.btnDisplayTimeout.Visibility = 'Collapsed' }
$count = 0
foreach ($task in $Tasks) {
    $count++
    $row = [Windows.Markup.XamlReader]::Parse($RowXaml)
    $card = @{}
    foreach ($name in 'numBack','num','title','desc','script','run','open','status','statusDetail') { $card[$name]=$row.FindName($name) }
    $card.num.Text = "$count"
    $card.title.Text = $task.Title
    $card.desc.Text = $task.Text
    $card.script.Text = if ($task.Part) { "$($task.Script) -Part $($task.Part)" } else { $task.Script }
    $id = $task.Id
    $path = Join-Path $Here $task.Script
    $card.run.Add_Click({ Start-GuestStep $id }.GetNewClosure())
    $card.open.Add_Click({ Start-Process notepad.exe -ArgumentList "`"$path`"" }.GetNewClosure())
    $script:Cards[$id] = $card
    $ui.panelTasks.Children.Add($row) | Out-Null
    if ($task.NoteAfter) {
        $note = [Windows.Markup.XamlReader]::Parse($AdminWaitXaml)
        $note.FindName('text').Text = $task.NoteAfter
        $ui.panelTasks.Children.Add($note) | Out-Null
    }
}
if ($Role -eq 'Node') {
    $details = [Windows.Markup.XamlReader]::Parse($NodeDetailsXaml)
    foreach ($name in 'txtArcValues','txtTimeStatus','txtTargetVersion','btnApplyTargetVersion','btnRemoveTargetVersion') { $ui[$name] = $details.FindName($name) }
    foreach ($choice in Get-ALFTargetSolutionVersionChoices $script:NodeTargetVersion) { $ui.txtTargetVersion.Items.Add($choice) | Out-Null }
    $ui.txtTargetVersion.Text = $script:NodeTargetVersion
    $ui.txtTargetVersion.AddHandler([Windows.Controls.Primitives.TextBoxBase]::TextChangedEvent, [Windows.Controls.TextChangedEventHandler]{ Update-GuestTargetVersionEditor })
    $ui.txtTargetVersion.Add_SelectionChanged({ $window.Dispatcher.BeginInvoke([action]{ Update-GuestTargetVersionEditor }) | Out-Null })
    $ui.btnApplyTargetVersion.Add_Click({ Apply-GuestTargetVersion })
    $ui.btnRemoveTargetVersion.Add_Click({ Remove-GuestTargetVersion })
    $ui.panelTasks.Children.Add($details) | Out-Null
}
if ($Role -eq 'Admin') {
    $adminWac = [Windows.Markup.XamlReader]::Parse($AdminWacXaml)
    $adminCli = [Windows.Markup.XamlReader]::Parse($AdminCliXaml)
    $adminDeploy = [Windows.Markup.XamlReader]::Parse($AdminDeployXaml)
    foreach ($optional in $adminWac, $adminCli, $adminDeploy) {
        $count++
        $optional.FindName('num').Text = "$count"
    }
    $ui.btnWacWhatsNew = $adminWac.FindName('btnWacWhatsNew')
    $ui.btnWacDownload = $adminWac.FindName('btnWacDownload')
    $ui.btnAzureCli = $adminCli.FindName('btnAzureCli')
    $ui.btnDeployTroubleshooter = $adminDeploy.FindName('btnDeployTroubleshooter')
    $ui.btnWacWhatsNew.Add_Click({ Open-GuestLink "the Windows Admin Center 2611 announcement" $AdminLinks.WacWhatsNew })
    $ui.btnWacDownload.Add_Click({ Open-GuestLink 'the Windows Admin Center download' $AdminLinks.WacDownload })
    $ui.btnAzureCli.Add_Click({ Start-GuestAzureCliInstall })
    $ui.btnDeployTroubleshooter.Add_Click({ Start-GuestDeploymentTroubleshooter })
    $ui.panelTasks.Children.Add($adminWac) | Out-Null
    $ui.panelTasks.Children.Add($adminCli) | Out-Null
    $ui.panelTasks.Children.Add($adminDeploy) | Out-Null
}
$ui.btnRefresh.Add_Click({ Refresh-GuestStatus })
$ui.btnFolder.Add_Click({ Start-Process explorer.exe -ArgumentList "`"$Here`"" })
$ui.btnDisplay.Add_Click({ Set-GuestConsoleDisplay 1600 900 $true })
$ui.btnDisplay1080.Add_Click({ Set-GuestConsoleDisplay 1920 1080 $true })
$ui.btnDisplayTimeout.Add_Click({ Set-GuestDisplayTimeout $true })
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(10)
$timer.Add_Tick({ Refresh-GuestStatus })
$window.Add_Closing({
    param($sender, $e)
    if (@($script:Processes.Values | Where-Object { -not $_.HasExited }).Count) {
        if ([Windows.MessageBox]::Show($window, 'A step is still running. Closing this console does not stop it. Close anyway?', 'Step still running', 'YesNo', 'Warning') -ne 'Yes') { $e.Cancel=$true }
    }
    elseif ($Role -eq 'Node' -and $ui.txtTargetVersion.Text.Trim() -cne $script:NodeTargetVersion) {
        if ([Windows.MessageBox]::Show($window, 'The target version change has not been applied. Close without saving it?', 'Target version', 'YesNo', 'Warning') -ne 'Yes') { $e.Cancel=$true }
    }
})
Write-GuestLog 'Status is detected from this guest. Reopen the console after any restart.'
$work = [Windows.SystemParameters]::WorkArea
$window.Width = [Math]::Min($window.Width, $work.Width)
$window.Height = [Math]::Min($window.Height, $work.Height)
Refresh-GuestStatus
$timer.Start()
try { $window.ShowDialog() | Out-Null } finally { $timer.Stop() }
