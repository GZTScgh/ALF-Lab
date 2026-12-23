# Version: ALF Lab Builder 2.2.09
# Runs one guest configuration step. A receipt records execution, not configuration verification.
param(
    [Parameter(Mandatory = $true)][string]$ScriptPath,
    [Parameter(Mandatory = $true)][string]$ResultPath,
    [string]$TargetSolutionVersionOverride = '',
    [switch]$NoTargetSolutionVersion,
    [switch]$DiskEraseConfirmed,
    [ValidateSet('', 'Tools', 'Network', 'Identity')][string]$Part = ''
)

$ErrorActionPreference = 'Stop'
#The guest console's Running... button finds this window by its title
if ($host.Name -eq 'ConsoleHost') { $host.UI.RawUI.WindowTitle = "ALF step - $([IO.Path]::GetFileName($ScriptPath))" }
$exitCode = 0
try {
    $global:LASTEXITCODE = 0
    $stepParameters = @{}
    if ($TargetSolutionVersionOverride -or $NoTargetSolutionVersion) {
        if ([IO.Path]::GetFileName($ScriptPath) -ine '14.Node-ArcRegister.ps1') { throw 'A target-version override is only valid for the Arc registration step.' }
        if ($TargetSolutionVersionOverride -and $NoTargetSolutionVersion) { throw 'Use either a target-version override or -NoTargetSolutionVersion, not both.' }
    }
    if ($TargetSolutionVersionOverride) { $stepParameters.TargetSolutionVersionOverride = $TargetSolutionVersionOverride }
    if ($NoTargetSolutionVersion) { $stepParameters.NoTargetSolutionVersion = $true }
    if ($DiskEraseConfirmed) {
        if ([IO.Path]::GetFileName($ScriptPath) -ine '12.Node-Configure.ps1') { throw 'Disk-erase confirmation is only valid for the node configuration step.' }
        $stepParameters.DiskEraseConfirmed = $true
    }
    if ($Part) {
        if ([IO.Path]::GetFileName($ScriptPath) -ine '08adm.Admin-Configure.ps1') { throw 'A part is only valid for the admin station configuration script.' }
        $stepParameters.Part = $Part
    }
    & $ScriptPath @stepParameters
    if ($LASTEXITCODE -ne 0) { throw "A native command returned exit code $LASTEXITCODE." }
}
catch {
    $exitCode = 1
    Write-Host "Step failed: $($_.Exception.Message)" -ForegroundColor Red
}
finally {
    #A reboot or terminated process may prevent this receipt from being written.
    [ordered]@{ ExitCode = $exitCode; Finished = (Get-Date).ToString('o') } |
        ConvertTo-Json | Set-Content -LiteralPath $ResultPath -Encoding UTF8
}
Write-Host 'The guest console refreshes configuration status automatically. Reopen it after any restart.' -ForegroundColor Cyan
Read-Host 'Press Enter to close this step window' | Out-Null
exit $exitCode
