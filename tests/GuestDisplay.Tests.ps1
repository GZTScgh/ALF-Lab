# Run normally in an approved PowerShell session. Native display and powercfg changes are mocked.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'ALFGuestDisplay.ps1')
$script:Passed=0
function Assert($Condition,[string]$Message) {
    if (-not $Condition) { throw $Message }
    $script:Passed++
}
function Assert-Throws([scriptblock]$Action,[string]$Pattern) {
    $message=''
    try { & $Action } catch { $message=$_.Exception.Message }
    Assert ($message -match $Pattern) "Expected explicit display warning: $Pattern"
}
Initialize-ALFGuestDisplay
Assert ([Runtime.InteropServices.Marshal]::SizeOf([Activator]::CreateInstance(('ALFLab.GuestDisplay+DeviceMode' -as [type]))) -eq 220) 'DEVMODEW uses the correct native layout.'
Assert ([ALFLab.GuestDisplay]::GetDisplayTimeoutSeconds() -ge 0) 'The active power plan display timeout can be read without changing it.'
$script:Width=1024; $script:Height=768; $script:Remote=$false; $script:Result=0; $script:ChangeCalls=0; $script:Apply=$true
function Get-ALFGuestDisplaySize { return @($script:Width,$script:Height) }
function Test-ALFGuestRemoteDisplay { return $script:Remote }
function Invoke-ALFGuestDisplayChange([int]$Width,[int]$Height) {
    $script:ChangeCalls++
    if ($script:Result -eq 0 -and $script:Apply) { $script:Width=$Width; $script:Height=$Height }
    return $script:Result
}
foreach ($role in 'DC','Admin') {
    $script:Width=1024; $script:Height=768
    Assert ((Set-ALFGuestDisplayResolution $role) -match 'Desktop set to 1600 x 900' -and $script:Width -eq 1600 -and $script:Height -eq 900) 'Both supported guest roles apply 1600 x 900 by default.'
    Assert ((Set-ALFGuestDisplayResolution $role 1920 1080) -match 'Desktop set to 1920 x 1080' -and $script:Width -eq 1920 -and $script:Height -eq 1080) 'Both supported guest roles can switch to 1920 x 1080.'
}
$before=$script:ChangeCalls
Assert ((Set-ALFGuestDisplayResolution DC 1920 1080) -match 'already 1920 x 1080' -and $script:ChangeCalls -eq $before) 'An already-correct size does not change the display.'
Assert-Throws { Set-ALFGuestDisplayResolution Admin 1280 720 } 'not one of the offered sizes'
Assert ($script:ChangeCalls -eq $before) 'Sizes outside the offered buttons are never attempted.'
$script:Width=1024; $script:Height=768; $script:Remote=$true
Assert-Throws { Set-ALFGuestDisplayResolution Admin 1920 1080 } 'Select 1920 x 1080 in the connection client'
Assert ($script:ChangeCalls -eq $before) 'Client-controlled sessions do not attempt a native display change.'
$script:Remote=$false; $script:Result=-2
Assert-Throws { Set-ALFGuestDisplayResolution DC 1920 1080 } '1920 x 1080 is not supported'
Assert ($script:Width -eq 1024 -and $script:Height -eq 768) 'Unsupported mode never produces a success response.'
$script:Result=0; $script:Apply=$false
Assert-Throws { Set-ALFGuestDisplayResolution Admin } 'did not apply the requested 1600 x 900'
Assert-Throws { Set-ALFGuestDisplayResolution Node } 'only available'
$script:Apply=$true

$script:Timeout=10; $script:PowerCfg=@(); $script:PowerApply=$true
function Get-ALFGuestDisplayTimeoutMinutes { return $script:Timeout }
function Invoke-ALFGuestPowerCfg([string[]]$Arguments) {
    $script:PowerCfg += ($Arguments -join ' ')
    if ($script:PowerApply) { $script:Timeout=[int]$Arguments[-1] }
}
Assert ((Set-ALFGuestDisplayTimeout Admin) -match 'set to 2 hours \(was 10 minutes\)' -and $script:Timeout -eq 120) 'The timeout button sets Turn off the display to 2 hours.'
Assert (($script:PowerCfg -join ';') -eq '/change monitor-timeout-ac 120;/change monitor-timeout-dc 120') 'Both plugged-in and battery display timeouts are set through powercfg.'
$script:PowerCfg=@()
Assert ((Set-ALFGuestDisplayTimeout DC) -match 'already 2 hours' -and $script:PowerCfg.Count -eq 0) 'An already-correct timeout runs no powercfg command.'
$script:Timeout=0
Assert ((Set-ALFGuestDisplayTimeout DC) -match 'was never' -and $script:Timeout -eq 120) 'A display that never turned off is reported honestly.'
$script:Timeout=15; $script:PowerApply=$false
Assert-Throws { Set-ALFGuestDisplayTimeout Admin } 'did not apply the display timeout; it is still 15 minutes'
Assert-Throws { Set-ALFGuestDisplayTimeout Node } 'only available'
$script:PowerApply=$true

$tokens=$null; $errors=$null
$console=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'ALFGuestConsole.ps1'),[ref]$tokens,[ref]$errors)
foreach ($name in 'Update-GuestDisplayButtons','Set-GuestConsoleDisplay','Set-GuestDisplayTimeout') {
    $definition=$console.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)[0]
    . ([scriptblock]::Create($definition.Extent.Text))
}
Add-Type -AssemblyName PresentationFramework
function Write-GuestLog([string]$Text) { $script:DisplayLog=$Text }
$window=[pscustomobject]@{Width=1024;Height=768};$Role='Admin'
$ui=@{}
foreach ($name in 'btnDisplay','btnDisplay1080','btnDisplayTimeout') { $ui[$name]=[pscustomobject]@{Tag=$null;IsEnabled=$true} }
$script:Width=1024;$script:Height=768;$script:Remote=$false;$script:Timeout=10
Set-GuestConsoleDisplay 1600 900
Assert ($script:Width -eq 1600 -and $script:Height -eq 900 -and $ui.btnDisplay.Tag -eq 'Selected' -and $null -eq $ui.btnDisplay1080.Tag) 'Choosing 1600 x 900 turns only that button blue.'
Set-GuestConsoleDisplay 1920 1080
Assert ($script:Width -eq 1920 -and $script:Height -eq 1080 -and $ui.btnDisplay1080.Tag -eq 'Selected' -and $null -eq $ui.btnDisplay.Tag) 'Choosing 1920 x 1080 turns 1600 x 900 back to normal.'
$script:Width=1280;$script:Height=720
Update-GuestDisplayButtons
Assert ($null -eq $ui.btnDisplay.Tag -and $null -eq $ui.btnDisplay1080.Tag) 'A desktop size changed outside the console leaves no resolution button blue.'
$script:Width=1024;$script:Height=768;$script:Remote=$true;$before=$script:ChangeCalls
Set-GuestConsoleDisplay 1920 1080
Assert ($script:DisplayLog -match 'connection client' -and $script:ChangeCalls -eq $before -and $null -eq $ui.btnDisplay1080.Tag) 'A client-controlled display request is logged without a native change or a blue button.'
Assert ($null -eq $ui.btnDisplayTimeout.Tag) 'The timeout button is not blue while the display turns off after 10 minutes.'
Set-GuestDisplayTimeout
Assert ($script:Timeout -eq 120 -and $ui.btnDisplayTimeout.Tag -eq 'Selected' -and $script:DisplayLog -match '2 hours') 'Setting the 2-hour timeout turns its button blue.'
$script:Timeout=20
Update-GuestDisplayButtons
Assert ($null -eq $ui.btnDisplayTimeout.Tag) 'A timeout changed outside the console clears the blue timeout button.'
$Role='Node'; $ui.btnDisplay.Tag='Keep'
Update-GuestDisplayButtons
Assert ($ui.btnDisplay.Tag -eq 'Keep') 'Nodes never query the hidden display buttons.'

$windowXaml=$console.FindAll({param($n) $n -is [Management.Automation.Language.StringConstantExpressionAst] -and $n.Value -match '^\s*<Window' -and $n.Value -match 'btnDisplay1080'},$true)[0].Value
$styled=[Windows.Markup.XamlReader]::Load([Xml.XmlNodeReader]::new([xml]$windowXaml))
$buttons=@('btnDisplay','btnDisplay1080','btnDisplayTimeout' | ForEach-Object { $styled.FindName($_) })
Assert (@($buttons | Where-Object { $_ -is [Windows.Controls.Button] }).Count -eq 3) 'The console window has 1600 x 900, 1920 x 1080 and 2-hour timeout buttons.'
$normal=$buttons[1].Background.ToString()
$buttons[1].Tag='Selected'
Assert ($buttons[1].Background.ToString() -eq '#FF0B5394' -and $buttons[1].Foreground.ToString() -eq '#FFFFFFFF') 'A selected display button is drawn blue with white text.'
$buttons[1].Tag=$null
Assert ($buttons[1].Background.ToString() -eq $normal -and $buttons[0].Background.ToString() -eq $normal) 'Deselected display buttons return to the normal look.'

$clickTargets=@{ 'Set-GuestConsoleDisplay'=@('$ui.btnDisplay','$ui.btnDisplay1080'); 'Set-GuestDisplayTimeout'=@('$ui.btnDisplayTimeout') }
foreach ($command in $clickTargets.Keys) {
    $calls=@($console.FindAll({param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq $command},$true))
    $clicks=@($console.FindAll({param($n) $n -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Member.Value -eq 'Add_Click' -and $n.Expression.Extent.Text -in $clickTargets[$command]},$true))
    $inside=@($calls | Where-Object { $call=$_; @($clicks | Where-Object { $call.Extent.StartOffset -gt $_.Extent.StartOffset -and $call.Extent.EndOffset -lt $_.Extent.EndOffset }).Count -eq 1 })
    Assert ($clicks.Count -eq $clickTargets[$command].Count -and $calls.Count -eq $clicks.Count -and $inside.Count -eq $calls.Count) "Only clicking its button runs $command; opening the console does not change the display."
}
Write-Output "PASS: $script:Passed optional display cases; no real display or power settings changed."