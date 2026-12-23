# Run in an approved PowerShell session. Hyper-V operations are mocked; no VM is changed.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$script:Calls = [Collections.Generic.List[string]]::new()
function Disable-VMIntegrationService {
    [CmdletBinding()]
    param([string]$VMName, [string]$Name)
    if ($Name -ne 'Time Synchronization') { throw 'Only Time Synchronization may be disabled.' }
    $script:Calls.Add($VMName)
}
$passed = 0
foreach ($entry in @(
    @('04dc.Host-CreateDCVM.ps1', 'VMName', 'ContosoDC1'),
    @('04adm.Host-CreateAdminStationVM.ps1', 'VMName', 'AdminStation'),
    @('10.Host-CreateNodeVMs.ps1', 'NodeName', 'AzL2778Node1'),
    @('10.Host-CreateNodeVMs.ps1', 'NodeName', 'AzL2778Node2'),
    @('05.Host-CopyScriptsToVM.ps1', 'VMName', 'ContosoDC1'),
    @('05.Host-CopyScriptsToVM.ps1', 'VMName', 'AdminStation'),
    @('11.Host-PrepareNodes.ps1', 'NodeName', 'AzL2778Node1'),
    @('11.Host-PrepareNodes.ps1', 'NodeName', 'AzL2778Node2')
)) {
    $tokens = $null; $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root $entry[0]), [ref]$tokens, [ref]$errors)
    if ($errors.Count) { throw "Syntax errors in $($entry[0])" }
    $commands = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Disable-VMIntegrationService' }, $true))
    if (-not $commands.Count) { throw "Missing time synchronization action in $($entry[0])" }
    Set-Variable -Name $entry[1] -Value $entry[2]
    foreach ($command in $commands) {
        $script:Calls.Clear()
        . ([scriptblock]::Create($command.Extent.Text))
        if ($script:Calls.Count -ne 1 -or $script:Calls[0] -ne $entry[2]) { throw "Wrong VM target in $($entry[0])" }
        $passed++
    }
}

#Script 03 turns Microsoft NDIS Capture off on both lab switches unless $NdisCapture is set
$tokens = $null; $errors = $null
$switchAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root '03.Host-CreateVMSwitches.ps1'), [ref]$tokens, [ref]$errors)
$setting = $switchAst.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq '$NdisCapture' } | Select-Object -First 1
$loop = $switchAst.FindAll({ param($n) $n -is [Management.Automation.Language.ForEachStatementAst] -and $n.Body.Extent.Text -match 'Set-ALFSwitchCapture \$switchName \$NdisCapture' }, $true) | Select-Object -First 1
if ($setting.Right.Extent.Text -ne '$false' -or $loop.Condition.Extent.Text -ne '$NATSwitchName, $StorageSwitchName') { throw 'NDIS Capture must default to off on both lab switches.' }
$passed++
. ([scriptblock]::Create($switchAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Set-ALFSwitchCapture' }, $true)[0].Extent.Text))
function Write-Host { param($Object, $ForegroundColor) }
function Get-VMSwitchExtension { param($VMSwitchName, $Name, $ErrorAction) if ($script:Extension) { [pscustomobject]@{ Name = $Name; Enabled = $script:Extension -eq 'on' } } }
function Enable-VMSwitchExtension { param($VMSwitchName, $Name, $ErrorAction) $script:Changes += "enable $VMSwitchName $Name" }
function Disable-VMSwitchExtension { param($VMSwitchName, $Name, $ErrorAction) $script:Changes += "disable $VMSwitchName $Name" }
foreach ($case in @(
    @{ Now = 'on'; Want = $false; Change = 'disable StorageSwitch Microsoft NDIS Capture' },
    @{ Now = 'off'; Want = $false; Change = '' },
    @{ Now = 'off'; Want = $true; Change = 'enable StorageSwitch Microsoft NDIS Capture' },
    @{ Now = 'on'; Want = $true; Change = '' },
    @{ Now = ''; Want = $false; Change = '' }
)) {
    $script:Extension = $case.Now; $script:Changes = @()
    Set-ALFSwitchCapture 'StorageSwitch' $case.Want
    if (($script:Changes -join ';') -ne $case.Change) { throw "NDIS Capture from '$($case.Now)' to $($case.Want): expected '$($case.Change)', got '$($script:Changes -join ';')'." }
    $passed++
}
Write-Output "PASS: $passed creation/existing-VM action and switch extension checks; no Hyper-V changes."
