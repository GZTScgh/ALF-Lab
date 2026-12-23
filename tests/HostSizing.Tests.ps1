# Run in an approved PowerShell session. Azure responses are mocked; no deployment occurs.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'ALFHostSizing.ps1')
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
$sku = [pscustomobject]@{
    name = 'Standard_D48als_v7'
    restrictions = @()
    capabilities = @(
        @{ name = 'vCPUs'; value = '48' },
        @{ name = 'vCPUsConstraintsAllowed'; value = '[2, 4, 20, 24, 48]' },
        @{ name = 'NestedVirtualization'; value = 'True' },
        @{ name = 'PremiumIO'; value = 'True' },
        @{ name = 'MemoryGB'; value = '96' },
        @{ name = 'MaxResourceVolumeMB'; value = '0' }
    )
}
Assert ((Test-ALFHostSizing $sku.name '20' $sku) -eq 48) 'Advertised 20 must validate with a maximum of 48.'
Assert ((Test-ALFHostSizing $sku.name '48' $sku) -eq 48) 'Full SKU count must be permitted.'
$customSize = 'Custom (on-premises)'
Assert ((Test-ALFHostSizing $customSize '64' $sku) -eq 64) 'Custom CPUs are declared capacity, not limited by a stale Azure SKU maximum.'
Assert ([string]::IsNullOrEmpty((Get-ALFHostSizingWarning $customSize '64' $sku))) 'Custom hosts must not show Azure CPU-support warnings.'
foreach ($count in '', '0', '-2', '2.5', '9999999999999999999999') {
    Assert-Throws { Test-ALFHostSizing $customSize $count } 'Custom CPU capacity must still be a bounded positive whole number.'
}
$choices = @(Get-ALFHostSizeChoices $customSize @($sku))
Assert ($choices -notcontains $customSize -and $choices -contains $sku.name) 'The SKU list offers Azure sizes only; on-premises is the Super Host type option, not a size.'
$choices = @(Get-ALFHostSizeChoices 'Standard_D96als_v7' @($sku))
Assert ($choices -notcontains $customSize -and $choices -contains 'Standard_D96als_v7') 'Refreshing sizes retains the selected Azure size.'
foreach ($count in '', '0', '-2', '2.5', '50', '9999999999999999999999') {
    Assert-Throws { Test-ALFHostSizing $sku.name $count $sku } 'Reject empty, malformed or over-maximum counts.'
}
Assert ((Test-ALFHostSizing $sku.name '20' $null) -eq 48) 'Default 20 must validate without live metadata using the documented maximum.'
Assert ((Get-ALFHostSizingWarning $sku.name '20' $null) -match 'unverified') 'Offline requests must include an Azure support warning.'
Assert-Throws { Test-ALFHostSizing 'Standard_E64s_v5' '20' $null } 'Do not guess maximums for unknown sizes.'
Assert ((Test-ALFHostSizing 'Standard_E16s_v5' '16' $null) -eq 16 -and (Test-ALFHostSizing 'Standard_D48s_v6' '20' $null) -eq 48) 'Built-in Intel sizes validate offline with their documented maximum.'
Assert-Throws { Test-ALFHostSizing 'Standard_E16s_v5' '20' $null } 'A built-in 16-vCPU size rejects the default 20 available vCPUs.'
Assert ((Get-ALFHostSizingWarning 'Standard_E32s_v5' '20' $null) -match 'documented 32-vCPU maximum') 'Built-in sizes still warn that Azure has not confirmed them.'
Assert-Throws { Test-ALFHostSizing 'standard_e16s_v5' '16' $null } 'Built-in sizes match exactly, like Azure metadata.'
$known = Get-ALFKnownHostSizes
$intel = @($known.Keys | Where-Object { $_ -ne 'Standard_D48als_v7' })
Assert ($intel.Count -eq 27 -and -not @($intel | Where-Object { $_ -notmatch '^Standard_[DE]\d+(l|b)?s_v[4-7]$' -or $known[$_].Vcpus -lt 16 -or $known[$_].Vcpus -gt 48 -or $known[$_].MemoryGB -lt 96 -or $known[$_].MemoryGB -gt 256 })) 'Built-in Intel sizes have 16-48 vCPUs, 96-256 GiB and no temp disk (no "d").'
$builtIn = @(Get-ALFHostSizeChoices 'Standard_D48als_v7' @())
Assert ($builtIn[0] -eq 'Standard_D48als_v7' -and $builtIn -notcontains $customSize -and $builtIn.Count -eq 28 -and $builtIn -contains 'Standard_E32bs_v6') 'The size list shows the default and every built-in size without an Azure refresh.'
$refreshed = @(Get-ALFHostSizeChoices 'Standard_D48als_v7' @([pscustomobject]@{ name = 'Standard_D32s_v5' }, [pscustomobject]@{ name = 'Standard_D96als_v7' }))
Assert ($refreshed.Count -eq 29 -and @($refreshed | Where-Object { $_ -eq 'Standard_D32s_v5' }).Count -eq 1) 'Refreshed sizes are added to the built-in list without duplicates.'
Assert-Throws { Test-ALFHostSizing $sku.name '50' $null } 'Offline default requests still reject counts above 48.'
Assert-Throws { Test-ALFHostSizing 'Standard_E16s_v5' '20' $sku } 'Metadata from another SKU must not be accepted.'
$noConstraints = $sku | ConvertTo-Json -Depth 5 | ConvertFrom-Json
$noConstraints.capabilities = @($noConstraints.capabilities | Where-Object name -ne 'vCPUsConstraintsAllowed')
Assert ((Test-ALFHostSizing $sku.name '20' $noConstraints) -eq 48) 'Missing reduced-count metadata must not block the request.'
Assert ((Get-ALFHostSizingWarning $sku.name '20' $noConstraints) -match 'does not provide') 'Missing reduced-count metadata must produce a warning.'
Assert ((Test-ALFHostSizing $sku.name '21' $sku) -eq 48) 'A non-advertised count within the maximum is a request, not a local failure.'
Assert ((Get-ALFHostSizingWarning $sku.name '21' $sku) -match 'may reject') 'An unlisted count must warn that Azure may reject it.'
Assert ([string]::IsNullOrEmpty((Get-ALFHostSizingWarning $sku.name '20' $sku))) 'A listed count needs no unsupported-count warning.'
Assert ((Test-ALFHostSizing $sku.name '48' $noConstraints) -eq 48) 'Full count must not need reduced-count metadata.'
Assert ([string]::IsNullOrEmpty((Get-ALFHostSizingWarning $sku.name '48' $noConstraints))) 'Full counts must not warn about missing reduced-count metadata.'
$noMaximum = $sku | ConvertTo-Json -Depth 5 | ConvertFrom-Json
$noMaximum.capabilities = @($noMaximum.capabilities | Where-Object name -ne 'vCPUs')
Assert ((Test-ALFHostSizing $sku.name '20' $noMaximum) -eq 48) 'Absent maximum metadata can use the documented default maximum.'
Assert ((Get-ALFHostSizingWarning $sku.name '20' $noMaximum) -match 'unverified') 'Fallback must not be presented as verified metadata.'
foreach ($badMaximum in '0', 'invalid', '9999999999999999999999') {
    $invalidMaximum = $sku | ConvertTo-Json -Depth 5 | ConvertFrom-Json
    ($invalidMaximum.capabilities | Where-Object name -eq 'vCPUs').value = $badMaximum
    Assert-Throws { Test-ALFHostSizing $sku.name '20' $invalidMaximum } 'Invalid maximum metadata must not silently fall back to 48.'
}
$small = $sku | ConvertTo-Json -Depth 5 | ConvertFrom-Json
$small.name = 'Standard_D16als_v7'
($small.capabilities | Where-Object name -eq 'vCPUs').value = '16'
Assert-Throws { Test-ALFHostSizing $small.name '20' $small } 'A smaller selected SKU must constrain the maximum.'

$planningPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'ALFLabBuilder.ps1'
$tokens = $null; $errors = $null
$planningAst = [Management.Automation.Language.Parser]::ParseFile($planningPath, [ref]$tokens, [ref]$errors)
$fn = $planningAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Update-HostSizingStatus' }, $true) | Select-Object -First 1
. ([scriptblock]::Create($fn.Extent.Text))
. ([scriptblock]::Create($planningAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Test-OnPremisesPlan' }, $true)[0].Extent.Text))
$items = @(
    [pscustomobject]@{ Key = 'HostVMSize'; Value = $sku.name; Status = ''; Hint = '' },
    [pscustomobject]@{ Key = 'HostAvailableVcpus'; Value = '20'; Status = ''; Hint = '' },
    [pscustomobject]@{ Key = 'SubscriptionId'; Value = '11111111-1111-1111-1111-111111111111' },
    [pscustomobject]@{ Key = 'ArcRegion'; Value = 'southcentralus' }
)
$script:HostSkus = @(); $script:HostSkuContext = ''
Assert (Update-HostSizingStatus) 'Planning must allow 20 when there has been no Azure refresh.'
Assert ($items[1].Status -eq '20 / 48 max' -and $items[0].Status -eq 'Check Azure') 'Show the requested count and warning, not an invalid status.'
$script:HostSkus = @($noConstraints); $script:HostSkuContext = '11111111-1111-1111-1111-111111111111|southcentralus'
Assert (Update-HostSizingStatus) 'Planning must allow 20 when reduced-count metadata is absent.'
$items[1].Value = '50'
Assert (-not (Update-HostSizingStatus)) 'Planning must still reject counts over the maximum.'
$items[1].Value = '20'
$items[3].Value = 'eastus'
Assert ((Update-HostSizingStatus) -and $items[1].Hint -match 'unverified') 'Sizes read for another region are not reused after the plan''s Region changes.'
$items[3].Value = 'southcentralus'
Assert ((Update-HostSizingStatus) -and $items[1].Hint -notmatch 'unverified') 'Sizes read for the plan''s Region are used.'
$items[2].Value = '22222222-2222-2222-2222-222222222222'
Assert (Update-HostSizingStatus) 'Changed subscription must use offline default validation without blocking 20.'
Assert ($items[1].Hint -match 'unverified') 'Changed subscription must not reuse verified metadata from another subscription.'
$items[0].Value = $customSize
$items[1].Value = '64'
Assert (Update-HostSizingStatus) 'Planning permits custom capacity above the default Azure maximum without a refresh.'
Assert ($items[0].Status -eq 'Not applicable' -and $items[1].Status -eq '64 entered' -and $items[1].Hint -notmatch 'quota') 'Display declared custom capacity, not Azure availability or a fabricated maximum.'
$items[0].Value = $sku.name
$items += [pscustomobject]@{ Key = 'SuperHostType'; Value = 'OnPremises' }
Assert ((Update-HostSizingStatus) -and $items[0].Status -eq 'Not applicable' -and $items[1].Status -eq '64 entered') 'On-premises Super Host type: the kept Azure size is not applicable and 64 vCPUs need no SKU maximum.'
$commandFn = $planningAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Update-Commands' }, $true)[0]
$expandFn = $planningAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Expand-LabTemplate' }, $true)[0]
. ([scriptblock]::Create($commandFn.Extent.Text))
. ([scriptblock]::Create($expandFn.Extent.Text))
$commandRow = [pscustomobject]@{ Key='CliCreateHostVM'; Type='cli'; Command='az vm create --size "{{HostVMSize}}"'; Value=''; Example=''; Status='' }
$groupRow = [pscustomobject]@{ Key='CliCreateHostRG'; Type='cli'; Command='az group create --name LABHOST-rg'; Value=''; Example=''; Status='' }
$items += $commandRow, $groupRow
Update-Commands
Assert ($commandRow.Status -eq 'Not applicable' -and $commandRow.Value -notmatch 'az vm create' -and $groupRow.Status -eq 'Not applicable' -and $groupRow.Value -notmatch 'az group create') 'An on-premises Super Host shows neither Azure host command (VM or resource group) as runnable.'
($items | Where-Object Key -eq 'SuperHostType').Value = 'AzureVM'
$items[0].Value = $customSize
Update-Commands
Assert ($commandRow.Status -eq 'Not applicable' -and $commandRow.Value -notmatch 'az vm create') 'Do not display a runnable Azure host command for a plan still sized Custom (on-premises).'
$items[0].Value = $sku.name
Update-Commands
Assert ($commandRow.Value -match 'az vm create' -and $commandRow.Value -match 'Standard_D48als_v7' -and $commandRow.Status -eq 'Copy' -and $groupRow.Value -match 'az group create' -and $groupRow.Status -eq 'Copy') 'Switching back to Azure VM restores both commands with the kept SKU and copy status.'
$hostTokens = $null; $hostErrors = $null
$hostAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path (Split-Path $PSScriptRoot -Parent) '00.Workstation-CreateHostVM.ps1'), [ref]$hostTokens, [ref]$hostErrors)
$guard = $hostAst.FindAll({ param($n) $n -is [Management.Automation.Language.IfStatementAst] -and $n.Extent.Text.StartsWith("if (`$SuperHostType -eq 'OnPremises'") }, $true)[0]
$SuperHostType = 'AzureVM'; $VMSize = $customSize
Assert-Throws { & ([scriptblock]::Create($guard.Extent.Text)) } 'Script 00 explicitly refuses Azure creation for a custom on-premises host.'
$SuperHostType = 'OnPremises'; $VMSize = $sku.name
Assert-Throws { & ([scriptblock]::Create($guard.Extent.Text)) } 'Script 00 refuses Azure creation for an on-premises Super Host type, even with a (greyed-out) Azure size.'
$SuperHostType = 'AzureVM'
& ([scriptblock]::Create($guard.Extent.Text))
Assert $true 'Script 00 continues for an Azure VM Super Host.'
$restricted = $sku | ConvertTo-Json -Depth 5 | ConvertFrom-Json
$restricted.name = 'Standard_D64als_v7'
$restricted.restrictions = @(@{ type = 'Location'; reasonCode = 'NotAvailableForSubscription' })
$script:MockResponse = @($sku, $restricted) | ConvertTo-Json -Depth 6
function az {
    $script:AzureArgs = @($args)
    $global:LASTEXITCODE = 0
    $script:MockResponse
}
$available = @(Get-ALFHostSkus '11111111-1111-1111-1111-111111111111' 'southcentralus')
Assert ($available.Count -eq 1 -and $available[0].name -eq $sku.name) 'Region-restricted sizes must be filtered.'
Assert ($script:AzureArgs -contains '--subscription' -and $script:AzureArgs -contains 'southcentralus') 'Discovery must explicitly scope subscription and region.'
function az { $global:LASTEXITCODE = 1; 'CLI failed' }
Assert-Throws { Get-ALFHostSkus '11111111-1111-1111-1111-111111111111' 'southcentralus' } 'A failed query must not produce a verified SKU list.'
Remove-Item function:az

#Azure Prep (Planning Console Azure buttons): resource groups no longer register providers; step 4 does, with one list call
$prepRoot = Split-Path $PSScriptRoot -Parent
$prepTokens = $null; $prepErrors = $null
$prepAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $prepRoot 'Azure-Prep.ps1'), [ref]$prepTokens, [ref]$prepErrors)
function Get-PrepStep([string]$Name) { $prepAst.FindAll({ param($n) $n -is [Management.Automation.Language.IfStatementAst] -and $n.Clauses[0].Item1.Extent.Text -ceq "`$Step -in `"$Name`", `"All`"" }, $false)[0].Extent.Text }
function az {
    $global:AzCalls += @(@($args) -join ' ')
    $global:LASTEXITCODE = 0
    if ($args[0] -eq 'provider' -and $args[1] -eq 'list') { return $global:ProviderListJson }
    if ($args[0] -eq 'group' -and $args[1] -eq 'exists') { return 'true' }
}
$global:AzCalls = @()
$Step = 'Providers'; $SubscriptionId = '11111111-1111-1111-1111-111111111111'
$ResourceProviders = @('Microsoft.HybridCompute', 'Microsoft.KeyVault', 'Microsoft.Attestation')
$global:ProviderListJson = '[{"Namespace":"Microsoft.HybridCompute","State":"Registered"},{"Namespace":"Microsoft.KeyVault","State":"NotRegistered"},{"Namespace":"Microsoft.Compute","State":"Registered"}]'
$prepOut = @(& ([scriptblock]::Create((Get-PrepStep 'Providers'))) 6>&1 | ForEach-Object { "$_" })
Assert (@($global:AzCalls | Where-Object { $_ -like 'provider list*' }).Count -eq 1 -and -not @($global:AzCalls | Where-Object { $_ -like 'provider show*' }).Count -and (@($global:AzCalls | Where-Object { $_ -like 'provider register*' } | ForEach-Object { ($_ -split ' ')[3] }) -join ',') -eq 'Microsoft.KeyVault,Microsoft.Attestation') 'Step 4 reads every provider with one call and registers only the ones that are not registered.'
Assert ($prepOut -contains '  Microsoft.HybridCompute - already registered' -and $prepOut -contains '  Microsoft.KeyVault - registered now' -and $prepOut -contains '  Microsoft.Attestation - registered now') 'Registered providers say "already registered", like existing resource groups say "already exists".'
$global:AzCalls = @()
$Step = 'ResourceGroups'; $HostResourceGroup = 'LABHOST2778-rg'; $ResourceGroup = 'LABCLUSTER2778-rg'; $Location = 'southcentralus'; $SuperHostType = 'AzureVM'
$prepOut = @(& ([scriptblock]::Create((Get-PrepStep 'ResourceGroups'))) 6>&1 | ForEach-Object { "$_" })
Assert ($prepOut -contains '  LABHOST2778-rg - already exists' -and -not @($global:AzCalls | Where-Object { $_ -like 'provider*' }).Count -and -not @($prepOut | Where-Object { $_ -match 'provider' }).Count) 'Step 1 creates or checks the resource groups only; providers are step 4.'
Assert ([bool](Get-PrepStep 'Providers') -and [bool](Get-PrepStep 'ResourceGroups')) 'All 4 includes the providers step as well as the resource groups.'
Remove-Item function:az
$prepTokens = $null; $prepErrors = $null
$null = [Management.Automation.Language.Parser]::ParseFile((Join-Path $prepRoot 'ALFLabBuilder.ps1'), [ref]$prepTokens, [ref]$prepErrors)
$planningXaml = ($prepTokens | Where-Object { $_.Kind -eq 'HereStringLiteral' -and $_.Value.TrimStart().StartsWith('<Window') } | Select-Object -First 1).Value
Assert ($planningXaml.Contains('Name="btnAzProviders" Content="4. Register providers"') -and $planningXaml.Contains('Name="btnAzAll"    Content="All 4"') -and $planningAst.Extent.Text.Contains('$ui.btnAzProviders.Add_Click({ Start-AzurePrep "Providers" })')) 'The Planning Console has a 4. Register providers button, and All 4 runs every step.'
#The Azure buttons start for an on-premises Super Host, whose host resource group is Not applicable
. ([scriptblock]::Create($planningAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Start-AzurePrep' }, $true)[0].Extent.Text))
function Set-ClusterIdentifier { $true }; function Test-Values { 0 }; function Save-Values { }; function Expand-LabTemplate([string]$Text) { $Text }
function az { }
function Start-Process { $global:PrepStarted = "$args" }
function Write-Log([string]$Text) { $global:PrepLog += @($Text) }
$prepOutDir = Join-Path ([IO.Path]::GetTempPath()) ('ALF-prep-' + [guid]::NewGuid().ToString('N'))
$ui = @{ txtTemplates = [pscustomobject]@{ Text = $prepRoot }; txtRollout = [pscustomobject]@{ Text = $prepOutDir } }
try {
    $items = @(foreach ($k in 'TenantId', 'SubscriptionId', 'ArcRegion', 'ClusterResourceGroup') { [pscustomobject]@{ Key = $k; Label = $k; Status = 'OK'; Value = 'x' } }) + [pscustomobject]@{ Key = 'HostResourceGroup'; Label = 'Resource group for host VM'; Status = 'Not applicable'; Value = 'LABHOST2778-rg' }
    $global:PrepStarted = ''; $global:PrepLog = @()
    Start-AzurePrep 'Providers'
    Assert ($global:PrepStarted -match '-Step Providers' -and -not @($global:PrepLog | Where-Object { $_ -match 'Fix these values' }).Count) 'Azure buttons run for an on-premises Super Host (host resource group Not applicable).'
    ($items | Where-Object Key -eq 'HostResourceGroup').Status = 'Missing'; $global:PrepStarted = ''
    Start-AzurePrep 'Providers'
    Assert (-not $global:PrepStarted -and @($global:PrepLog | Where-Object { $_ -match 'Fix these values first: Resource group for host VM' }).Count) 'A missing host resource group still stops the Azure buttons for an Azure VM Super Host.'
}
finally {
    Remove-Item -LiteralPath $prepOutDir -Recurse -Force -ErrorAction SilentlyContinue
    foreach ($name in 'Set-ClusterIdentifier', 'Test-Values', 'Save-Values', 'Expand-LabTemplate', 'az', 'Start-Process', 'Write-Log') { Remove-Item "function:$name" -ErrorAction SilentlyContinue }
}

$plan = [pscustomobject]@{ ClusterIdentifier = '2778'; Values = @(
    [pscustomobject]@{ Key = 'HostVMName'; Group = '2. Host'; Value = 'LABHOST2778-vm' },
    [pscustomobject]@{ Key = 'CliCreateHostVM'; Command = 'az vm create --size Standard_D48als_v7' }
) }
Initialize-ALFHostSizingPlan $plan
Assert (($plan.Values | Where-Object Key -eq 'HostVMSize').Value -eq $sku.name) 'Legacy plans must acquire a default SKU row.'
Assert (($plan.Values | Where-Object Key -eq 'HostAvailableVcpus').Value -eq '20') 'Legacy plans must acquire the requested default count.'
Assert ($plan.ClusterIdentifier -eq '2778' -and ($plan.Values | Where-Object Key -eq 'HostVMName').Value -eq 'LABHOST2778-vm') 'Migration must preserve student names and identifiers.'
($plan.Values | Where-Object Key -eq 'HostAvailableVcpus').Value = '24'
Initialize-ALFHostSizingPlan $plan
Assert (@($plan.Values | Where-Object Key -eq 'HostVMSize').Count -eq 1 -and ($plan.Values | Where-Object Key -eq 'HostAvailableVcpus').Value -eq '24') 'Repeated migration must preserve selected values and not duplicate rows.'
Assert (($plan.Values | Where-Object Key -eq 'CliCreateHostVM').Command.Contains('--v-cpus-available {{HostAvailableVcpus}}')) 'Legacy CLI commands must use selected counts.'
$oldRegionCli = [pscustomobject]@{ Key = 'CliCreateHostVM'; Command = 'az vm create --name "{{HostVMName}}" --location southcentralus --size "{{HostVMSize}}"'; Description = 'Uses this plan. Region is fixed to southcentralus and size/available vCPUs to the section 2 selections. Default request.' }
$regionPlan = [pscustomobject]@{ Values = @([pscustomobject]@{ Key = 'HostVMName'; Group = '2. Host'; Value = 'LABHOST2778-vm' }, $oldRegionCli) }
Initialize-ALFHostSizingPlan $regionPlan
Initialize-ALFHostSizingPlan $regionPlan
Assert ($oldRegionCli.Command -ceq 'az vm create --name "{{HostVMName}}" --location "{{ArcRegion}}" --size "{{HostVMSize}}"' -and $oldRegionCli.Description -match "plan's Region \(section 5\)" -and $oldRegionCli.Description -notmatch 'southcentralus') 'Plans saved with the fixed southcentralus host command create the host in the plan''s Region.'
$exampleCli = @((Get-Content -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'LabValues.example.json') -Raw | ConvertFrom-Json).Values) | Where-Object Key -eq 'CliCreateHostVM'
Assert ($exampleCli.Command.Contains('--location "{{ArcRegion}}"') -and $exampleCli.Command -notmatch 'southcentralus') 'New plans create the host in the plan''s Region.'
($plan.Values | Where-Object Key -eq 'HostVMSize').Value = $customSize
Initialize-ALFHostSizingPlan $plan
$sizeRow = $plan.Values | Where-Object Key -eq 'HostVMSize'
Assert ($sizeRow.Value -eq $customSize -and $sizeRow.Value -match $sizeRow.Pattern) 'Save/reload migration retains a valid custom selection.'
Assert (($plan.Values | Where-Object Group -eq '2. Host' | Select-Object -First 1).Key -eq 'HostVMSize') 'The size choice appears first in the host section after migration and reload.'
$exampleRows = @((Get-Content -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'LabValues.example.json') -Raw | ConvertFrom-Json).Values)
function New-HostRow($Key, $Value = 'kept', $Description = '') { [pscustomobject]@{ Key = $Key; Group = '2. Super Host'; Label = "$Key old label"; Value = $Value; Description = $Description; Hint = $Description; Pattern = '' } }
$legacy = [pscustomobject]@{ Values = @(
    [pscustomobject]@{ Key = 'TenantId'; Group = '1. Getting started'; Value = 'kept' },
    (New-HostRow 'HostVMSize' $customSize 'Select an Azure VM SKU or Custom (on-premises). Custom hosts use manually entered SuperHost CPU/RAM.'),
    (New-HostRow 'HostResourceGroup'), (New-HostRow 'CliCreateHostRG' ''), (New-HostRow 'HostVMName'),
    (New-HostRow 'HostAvailableVcpus' '64' 'Lab minimum is 12. For Custom (on-premises), enter the logical processors available to this lab; no Azure SKU ceiling applies.'),
    (New-HostRow 'HostMemoryGB' '256' 'Enter the SuperHost RAM available to this lab. Custom (on-premises) uses your manually entered capacity; Azure sizes must match known SKU memory.'),
    (New-HostRow 'HostMemoryReserveGB' '16'), (New-HostRow 'MyHostNote'), (New-HostRow 'CliCreateHostVM' ''), (New-HostRow 'HostAdminName'), (New-HostRow 'HostAdminPassword'),
    [pscustomobject]@{ Key = 'LabSubnet'; Group = '3. Lab network'; Value = 'kept' },
    [pscustomobject]@{ Key = 'DCVcpus'; Group = '4. Lab VMs'; Value = 'kept' }, [pscustomobject]@{ Key = 'NodeMemoryGB'; Group = '4. Lab VMs'; Value = 'kept' },
    [pscustomobject]@{ Key = 'ArcRegion'; Group = '5. Azure Local cluster'; Value = 'kept' }
) }
Initialize-ALFSuperHostPlan $legacy
$migrated = $legacy | ConvertTo-Json -Depth 4
$byKey = @{}; foreach ($row in $legacy.Values) { $byKey[$row.Key] = $row }
Assert ((@($legacy.Values | ForEach-Object Key) -join ',') -eq 'TenantId,SuperHostType,HostVMSize,HostAvailableVcpus,HostMemoryGB,HostResourceGroup,CliCreateHostRG,HostVMName,CliCreateHostVM,HostAdminName,HostAdminPassword,MyHostNote,LabSubnet,DCVcpus,NodeMemoryGB,HostMemoryReserveGB,ArcRegion') 'Section 2 starts with the Super Host type, size, CPUs and RAM, then the Azure-only rows (an unknown row stays after them); Reserve RAM moves to the end of section 4.'
Assert ($byKey.HostMemoryReserveGB.Group -eq '4. Lab VMs' -and $byKey.HostMemoryReserveGB.Value -eq '16') 'Reserve RAM joins section 4 and keeps its value.'
Assert ($byKey.HostAvailableVcpus.Label -ceq 'Super Host available CPUs (or vCPUS)' -and $byKey.HostMemoryGB.Label -ceq 'Super Host RAM (GB)' -and $byKey.HostMemoryReserveGB.Label -ceq 'Reserve RAM for Super Host (GB)' -and $byKey.HostVMName.Label -ceq 'HostVMName old label') 'Older plans get the new Super Host CPU, RAM and reserve names; other names are kept.'
Assert ($byKey.SuperHostType.Value -eq 'OnPremises' -and $byKey.SuperHostType.Group -eq '2. Super Host' -and $byKey.HostVMSize.Value -eq 'Standard_D48als_v7' -and $byKey.HostVMSize.Value -match $byKey.HostVMSize.Pattern -and $customSize -notmatch $byKey.HostVMSize.Pattern) 'A plan sized Custom (on-premises) becomes an on-premises Super Host type and keeps a valid default SKU for switching to Azure VM.'
Assert ($byKey.HostAvailableVcpus.Value -eq '64' -and $byKey.HostMemoryGB.Value -eq '256' -and @($legacy.Values | Where-Object { $_.Key -notin 'SuperHostType', 'HostVMSize', 'HostAvailableVcpus', 'HostMemoryGB', 'HostMemoryReserveGB' -and $_.Value -ne 'kept' -and $_.Value -ne '' }).Count -eq 0) 'The on-premises vCPUs, RAM and every other value are kept.'
Assert (-not @($legacy.Values | Where-Object { "$($_.Description)$($_.Hint)" -match 'Custom \(on-premises\)' }).Count -and $byKey.HostAvailableVcpus.Description -match 'For an on-premises Super Host, enter' -and $byKey.HostMemoryGB.Hint -match 'An on-premises Super Host uses') 'Help text no longer offers Custom (on-premises) as a size.'
Initialize-ALFSuperHostPlan $legacy
Assert (($legacy | ConvertTo-Json -Depth 4) -ceq $migrated) 'Upgrading the Super Host rows again changes nothing.'
$azurePlan = [pscustomobject]@{ Values = @((New-HostRow 'HostVMName'), (New-HostRow 'HostVMSize' 'Standard_E32s_v5')) }
Initialize-ALFSuperHostPlan $azurePlan
Assert ((@($azurePlan.Values | ForEach-Object Key) -join ',') -eq 'SuperHostType,HostVMSize,HostVMName' -and $azurePlan.Values[0].Value -eq 'AzureVM' -and $azurePlan.Values[1].Value -eq 'Standard_E32s_v5') 'A plan with an Azure size becomes an Azure VM Super Host and keeps its size.'
$exampleType = $exampleRows | Where-Object Key -eq 'SuperHostType'
Assert ($exampleType.Value -eq 'AzureVM' -and $exampleType.Label -ceq 'Super Host type' -and 'OnPremises' -match $exampleType.Pattern -and 'Custom' -notmatch $exampleType.Pattern -and (@($exampleRows | Where-Object Group -eq $exampleType.Group | ForEach-Object Key) -join ',') -eq ((Get-ALFSuperHostRowOrder) -join ',')) 'New plans start as an Azure VM Super Host with section 2 in the new order.'
Assert (@(Get-ALFAzureHostKeys | Where-Object { $_ -notin (Get-ALFSuperHostRowOrder) }).Count -eq 0 -and (Get-ALFAzureHostKeys) -notcontains 'HostAvailableVcpus' -and (Get-ALFAzureHostKeys) -notcontains 'SuperHostType') 'Only Azure-only rows are greyed out on-premises; the type and sizing rows stay usable.'
$exampleCpu = @((Get-Content -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'LabValues.example.json') -Raw | ConvertFrom-Json).Values) | Where-Object Key -eq 'HostAvailableVcpus'
$oldCpu = [pscustomobject]@{ Key = 'HostAvailableVcpus'; Group = '2. Host'; Value = '16'
    Label = 'SuperHost available vCPUs (min 20)'
    Description = $exampleCpu.Description.Replace('Lab minimum is 12 available vCPUs; 20 or more is recommended. 12 to 19 is allowed for testing with a performance warning.', 'Lab minimum is 20 available vCPUs.')
    Hint = $exampleCpu.Hint.Replace('Lab minimum is 12 available vCPUs; 20 or more is recommended. 12 to 19 is allowed for testing with a performance warning.', 'Lab minimum is 20 available vCPUs.') }
$cpuPlan = [pscustomobject]@{ Values = @(
    [pscustomobject]@{ Key = 'HostVMName'; Group = '2. Host'; Value = 'LABHOST2778-vm' },
    [pscustomobject]@{ Key = 'HostVMSize'; Group = '2. Host'; Value = $sku.name; Pattern = '' }, $oldCpu) }
Initialize-ALFHostSizingPlan $cpuPlan
Initialize-ALFHostSizingPlan $cpuPlan
Assert ($oldCpu.Label -ceq 'SuperHost available vCPUs (min 12, 20 recommended)' -and $oldCpu.Description -ceq $exampleCpu.Description -and $oldCpu.Hint -ceq $exampleCpu.Hint -and $oldCpu.Value -eq '16') 'Plans saved with the old 20-vCPU minimum get the 12-minimum wording and keep their value.'
Initialize-ALFSuperHostPlan $cpuPlan
Assert ($oldCpu.Label -ceq $exampleCpu.Label -and $exampleCpu.Label -ceq 'Super Host available CPUs (or vCPUS)') '...and then the 2.2.08 name of new plans.'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'ALFGuestSizing.ps1')
$labels = Get-ALFSuperHostLabels
Assert (@(Get-ALFGuestSizingFields | Where-Object { $labels.ContainsKey($_.Key) -and $labels[$_.Key] -cne $_.Label }).Count -eq 0 -and (Get-Command Test-ALFLabSizing).Definition.Contains("Label='$($labels.HostAvailableVcpus)'")) 'The Super Host CPU, RAM and reserve names are the same for new plans, older plans and sizing messages.'
$intelPlan = @{
    HostVMSize='Standard_E32s_v5'; HostAvailableVcpus='32'; HostMemoryGB='96'; HostMemoryReserveGB='16'
    DCVcpus='2'; DCMemoryGB='2'; AdminVcpus='2'; AdminMemoryGB='4'; NodeVcpus='12'; NodeMemoryGB='36'
}
Assert-Throws { Test-ALFLabSizing $intelPlan } 'A built-in size''s documented RAM is enforced without an Azure refresh.'
$intelPlan.HostMemoryGB = '256'
Assert ((Test-ALFLabSizing $intelPlan).Warning -notmatch 'unverified') 'A built-in size''s RAM counts as documented, not unverified.'

$e32 = Get-ALFHostSizeSpec 'Standard_E32s_v5' $null
Assert ($e32.Vcpus -eq 32 -and $e32.MemoryGB -eq 256 -and $null -eq (Get-ALFHostSizeSpec $customSize $null) -and $null -eq (Get-ALFHostSizeSpec 'Standard_E64s_v5' $null)) 'A built-in size gives its vCPUs and RAM; Custom and unknown sizes give nothing.'
$d96 = $sku | ConvertTo-Json -Depth 5 | ConvertFrom-Json
$d96.name = 'Standard_D96als_v7'
($d96.capabilities | Where-Object name -eq 'vCPUs').value = '96'
($d96.capabilities | Where-Object name -eq 'MemoryGB').value = '192'
$d96Spec = Get-ALFHostSizeSpec 'Standard_D96als_v7' $d96
Assert ($d96Spec.Vcpus -eq 96 -and $d96Spec.MemoryGB -eq 192) 'Refreshed Azure metadata gives the vCPUs and RAM of a size that is not built in.'
($d96.capabilities | Where-Object name -eq 'MemoryGB').value = '191.5'
Assert ($null -eq (Get-ALFHostSizeSpec 'Standard_D96als_v7' $d96)) 'RAM that is not a whole number of GB is not filled in.'

$guidedFn = $planningAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Set-GuidedHostSize' }, $true)[0]
. ([scriptblock]::Create($guidedFn.Extent.Text))
function Write-Log([string]$Text) { $script:GuidedLog += @($Text) }
function New-GuidedItems([string]$Size, [string]$Memory, [string]$Cpus) {
    @([pscustomobject]@{ Key = 'HostVMSize'; Value = $Size }, [pscustomobject]@{ Key = 'HostMemoryGB'; Value = $Memory },
      [pscustomobject]@{ Key = 'HostAvailableVcpus'; Value = $Cpus }, [pscustomobject]@{ Key = 'SubscriptionId'; Value = '11111111-1111-1111-1111-111111111111' },
      [pscustomobject]@{ Key = 'ArcRegion'; Value = 'southcentralus' })
}
function Get-GuidedValue([string]$Key) { ($items | Where-Object Key -eq $Key).Value }
$script:HostSkus = @(); $script:HostSkuContext = ''; $script:SizingMode = 'Starter'; $script:GuidedLog = @()
$items = New-GuidedItems 'Standard_E32s_v5' '96' '48'
Set-GuidedHostSize
Assert ((Get-GuidedValue 'HostMemoryGB') -eq '256' -and (Get-GuidedValue 'HostAvailableVcpus') -eq '32' -and $script:GuidedLog.Count -eq 2) 'Starter template: picking E32s_v5 fills in 256 GB RAM and caps Available vCPUs at 32, and logs both.'
$items = New-GuidedItems 'Standard_E32s_v5' '96' '20'
Set-GuidedHostSize
Assert ((Get-GuidedValue 'HostMemoryGB') -eq '256' -and (Get-GuidedValue 'HostAvailableVcpus') -eq '20') 'Available vCPUs within the size''s maximum are kept.'
$script:HostSkus = @($d96); $script:HostSkuContext = '11111111-1111-1111-1111-111111111111|southcentralus'
($d96.capabilities | Where-Object name -eq 'MemoryGB').value = '192'
$items = New-GuidedItems 'Standard_D96als_v7' '96' '20'
Set-GuidedHostSize
Assert ((Get-GuidedValue 'HostMemoryGB') -eq '192') 'Refreshed sizes fill in their RAM too.'
foreach ($case in @(@{ Mode = 'Crazy'; Size = 'Standard_E32s_v5' }, @{ Mode = 'Fasttrack'; Size = 'Standard_E32s_v5' }, @{ Mode = 'Starter'; Size = $customSize }, @{ Mode = 'Starter'; Size = 'Standard_E64s_v5' })) {
    $script:SizingMode = $case.Mode
    $items = New-GuidedItems $case.Size '96' '48'
    Set-GuidedHostSize
    Assert ((Get-GuidedValue 'HostMemoryGB') -eq '96' -and (Get-GuidedValue 'HostAvailableVcpus') -eq '48') "Nothing is filled in for $($case.Size) with the $($case.Mode) option."
}
$script:SizingMode = 'Starter'
$items = @(New-GuidedItems 'Standard_E32s_v5' '96' '48') + [pscustomobject]@{ Key = 'SuperHostType'; Value = 'OnPremises' }
Set-GuidedHostSize
Assert ((Get-GuidedValue 'HostMemoryGB') -eq '96' -and (Get-GuidedValue 'HostAvailableVcpus') -eq '48') 'Starter template: an on-premises Super Host keeps its entered RAM and vCPUs; the greyed-out Azure size fills in nothing.'
Write-Output "PASS: $script:Passed host-sizing checks; mocked Azure metadata, no provisioning."
