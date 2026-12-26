# Run in an approved STA PowerShell session. Sizing and mocked host checks only; no provisioning.
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'ALFGuestSizing.ps1')
$script:Passed = 0
function Assert($Condition, [string]$Message) { if (-not $Condition) { throw $Message }; $script:Passed++ }
function Assert-Throws([scriptblock]$Action, [string]$Message) {
    $threw = $false
    try { & $Action } catch { $threw = $true }
    Assert $threw $Message
}
$values = @{
    HostVMSize='Standard_D48als_v7'; HostAvailableVcpus='20'; HostMemoryGB='96'; HostMemoryReserveGB='16'
    DCVcpus='2'; DCMemoryGB='2'; AdminVcpus='2'; AdminMemoryGB='4'; NodeVcpus='12'; NodeMemoryGB='36'
}
$budget = Test-ALFLabSizing $values
Assert ($budget.GuestMemoryGB -eq 78 -and $budget.AllocatableMemoryGB -eq 80 -and $budget.RemainingHostMemoryGB -eq 18) 'The four default guests must fit a 96-GB host while preserving its 16-GB reserve.'
Assert ($budget.GuestVcpus -eq 28 -and $budget.Warning -match 'overcommit') 'The 20-vCPU default must allow 28 shared guest vCPUs and warn, not force 28 host CPUs.'
Assert ($budget.Warning -notmatch 'recommended 20') 'The recommended 20 vCPUs gives no below-recommended warning.'
foreach ($cpus in '16', '12') {
    $lean = $values.Clone(); $lean.HostAvailableVcpus = $cpus
    $leanBudget = Test-ALFLabSizing $lean
    Assert ($leanBudget.HostVcpus -eq [int]$cpus -and $leanBudget.Warning -match "^$cpus SuperHost vCPUs is below the recommended 20" -and $leanBudget.Warning -match 'overcommit') "$cpus SuperHost vCPUs is allowed for testing with a performance warning."
}
$leanNodes = $values.Clone(); $leanNodes.HostAvailableVcpus = '16'; $leanNodes.NodeVcpus = '16'
Assert ((Test-ALFLabSizing $leanNodes).GuestVcpus -eq 36) 'Nodes may use every vCPU of a 16-vCPU SuperHost.'
foreach ($case in @(
    @('HostAvailableVcpus','11'),  @('HostMemoryGB','95'), @('HostMemoryReserveGB','0'),
    @('DCVcpus','1'), @('DCMemoryGB','1'), @('AdminVcpus','1'), @('AdminMemoryGB','3'),
    @('NodeVcpus','11'), @('NodeMemoryGB','0'), @('NodeMemoryGB',''), @('NodeVcpus','21')
)) {
    $bad = $values.Clone(); $bad[$case[0]] = $case[1]
    Assert-Throws { Test-ALFLabSizing $bad } 'Reject sizes below the lab minimum or a single guest exceeding host CPUs.'
}
Assert ($budget.Warning -notmatch 'node RAM') 'The recommended 36 GB node RAM gives no node-RAM warning.'
foreach ($ram in '35', '32', '24') {
    $leanRam = $values.Clone(); $leanRam.NodeMemoryGB = $ram
    $leanRamBudget = Test-ALFLabSizing $leanRam
    $underMicrosoft = $leanRamBudget.Warning -match 'Microsoft documents as the Azure Local minimum'
    Assert ($leanRamBudget.GuestMemoryGB -eq (6 + 2 * [int]$ram) -and $leanRamBudget.Warning -match "$ram GB node RAM is below the recommended 36 GB" -and $underMicrosoft -eq ([int]$ram -lt 32)) "$ram GB node RAM is allowed with a warning; only below 32 GB cites Microsoft's minimum."
}
foreach ($text in '', '-2', '12.5', '9999999999999999999999') {
    $bad = $values.Clone(); $bad.NodeVcpus = $text
    Assert-Throws { Test-ALFLabSizing $bad } 'Require bounded positive whole-number CPU allocations.'
}
$exact = $values.Clone(); $exact.HostMemoryReserveGB = '18'
Assert ((Test-ALFLabSizing $exact).AllocatableMemoryGB -eq 78) 'Allow guest memory exactly equal to the allocatable budget.'
$exact.HostMemoryReserveGB = '19'
Assert-Throws { Test-ALFLabSizing $exact } 'Reject even a one-GB RAM over-allocation after reserving host memory.'
$larger = $values.Clone(); $larger.HostVMSize = 'Standard_D96als_v7'; $larger.HostAvailableVcpus = '48'; $larger.HostMemoryGB = '192'
$larger.DCVcpus = '4'; $larger.DCMemoryGB = '8'; $larger.AdminVcpus = '4'; $larger.AdminMemoryGB = '8'; $larger.NodeVcpus = '20'; $larger.NodeMemoryGB = '64'
$sku = [pscustomobject]@{ name=$larger.HostVMSize; capabilities=@(@{name='MemoryGB';value='192'}) }
$scaled = Test-ALFLabSizing $larger $sku
Assert ($scaled.GuestMemoryGB -eq 144 -and $scaled.GuestVcpus -eq 48 -and [string]::IsNullOrEmpty($scaled.Warning)) 'Apply equal enlarged node allocations twice and allow a larger balanced host without CPU-sharing warnings.'
$wrong = $values.Clone(); $wrong.HostMemoryGB = '192'
Assert-Throws { Test-ALFLabSizing $wrong } 'Typing more RAM must not pretend the default Azure SKU gained memory.'
Assert-Throws { Test-ALFLabSizing $values $sku } 'Do not use memory metadata from another SKU.'
Assert ((Test-ALFLabSizing $larger).Warning -match 'unverified') 'Unknown SKU RAM can budget declared memory, but must not claim Azure verification.'
$custom = $values.Clone(); $custom.HostVMSize = 'Custom (on-premises)'; $custom.HostAvailableVcpus = '64'; $custom.HostMemoryGB = '256'
$custom.NodeVcpus = '24'; $custom.NodeMemoryGB = '64'
$customBudget = Test-ALFLabSizing $custom $sku
Assert ($customBudget.GuestMemoryGB -eq 134 -and $customBudget.GuestVcpus -eq 52 -and [string]::IsNullOrEmpty($customBudget.Warning)) 'Use manually entered custom CPU/RAM without Azure metadata checks or unverified-SKU warnings.'
$threeNodes = Test-ALFLabSizing $custom $sku -NodeCount 3
Assert ($threeNodes.GuestMemoryGB -eq 198 -and $threeNodes.GuestVcpus -eq 76 -and $threeNodes.Warning -match 'overcommit') 'Budget every node chosen in Host Console step 9.'
$defaultTooMany = ''
try { Test-ALFLabSizing $values -NodeCount 3 | Out-Null } catch { $defaultTooMany = $_.Exception.Message }
Assert ($defaultTooMany -match '3 nodes' -and $defaultTooMany -match 'fewer nodes') 'The default 96-GB host holds only two nodes and says how to fix it.'
$plannedThree = $values.Clone(); $plannedThree.NodeCount = '3'
$plannedTooMany = ''
try { Test-ALFLabSizing $plannedThree | Out-Null } catch { $plannedTooMany = $_.Exception.Message }
Assert ($plannedTooMany -match '3 nodes' -and $plannedTooMany -match 'Planning Console') 'The planned Number of Azure Local nodes is budgeted from the plan values.'
Assert ((Test-ALFLabSizing $plannedThree -NodeCount 2).NodeCount -eq 2) 'The count chosen in Host Console step 9 overrides the plan.'
$customThree = $custom.Clone(); $customThree.NodeCount = '3'
Assert ((Test-ALFLabSizing $customThree $sku).GuestMemoryGB -eq 198) 'A larger host can plan three nodes up front.'
foreach ($text in '1', '17', 'x', '02') {
    $bad = $custom.Clone(); $bad.NodeCount = $text; $field = ''
    try { Test-ALFLabSizing $bad | Out-Null } catch { $field = $_.Exception.Data['Field'] }
    Assert ($field -eq 'NodeCount') "A planned node count of '$text' must be rejected on its own field."
}
Assert-Throws { Test-ALFLabSizing $custom -NodeCount 16 } 'Sixteen 64-GB nodes do not fit a 256-GB host.'
foreach ($count in 1, 17) {
    Assert-Throws { Test-ALFLabSizing $custom -NodeCount $count } 'The lab supports 2 to 16 nodes.'
}
$badCustom = $custom.Clone(); $badCustom.NodeMemoryGB = '128'
Assert-Throws { Test-ALFLabSizing $badCustom } 'Custom hosts still enforce the RAM reserve and guest budget.'
$badCustom = $custom.Clone(); $badCustom.HostAvailableVcpus = '11'
Assert-Throws { Test-ALFLabSizing $badCustom } 'The same minimum host CPU requirement applies on-premises.'
$badCustom = $custom.Clone(); $badCustom.HostMemoryGB = '95'
Assert-Throws { Test-ALFLabSizing $badCustom } 'The same minimum host RAM requirement applies on-premises.'
$onPremisesType = $values.Clone(); $onPremisesType.SuperHostType = 'OnPremises'; $onPremisesType.HostVMSize = 'Standard_D48als_v7'; $onPremisesType.HostAvailableVcpus = '64'; $onPremisesType.HostMemoryGB = '256'
$typeBudget = Test-ALFLabSizing $onPremisesType $sku
Assert ($typeBudget.AllocatableMemoryGB -eq 240 -and [string]::IsNullOrEmpty($typeBudget.Warning)) 'An on-premises Super Host type budgets its entered 256 GB, not the greyed-out D48als_v7''s 96 GB, with no SKU warnings.'
$onPremisesType.SuperHostType = 'AzureVM'
Assert-Throws { Test-ALFLabSizing $onPremisesType } 'The same values as an Azure VM must match the D48als_v7''s 96 GB.'
Assert ((Test-ALFOnPremisesHost @{ SuperHostType = 'OnPremises' }) -and (Test-ALFOnPremisesHost @{ HostVMSize = 'Custom (on-premises)' }) -and -not (Test-ALFOnPremisesHost @{ SuperHostType = 'AzureVM'; HostVMSize = 'Standard_D48als_v7' }) -and -not (Test-ALFOnPremisesHost @{ SuperHostType = '{{SuperHostType}}' })) 'On-premises is the Super Host type, or the Custom (on-premises) size of older plans and presets.'
Assert ((Get-Command Get-ALFPlannedGuestSizing).Definition.Contains("SuperHostType='{{SuperHostType}}'")) 'Scripts 04dc, 04adm and 10 receive the Super Host type, so on-premises RAM is not matched to an Azure size.'

Assert (@('', 'starter', '{{SizingMode}}', 'unknown' | Where-Object { (Get-ALFSizingMode $_) -ne 'Starter' }).Count -eq 0 -and (Get-ALFSizingMode 'crazy') -eq 'Crazy' -and (Get-ALFSizingMode 'FASTTRACK') -eq 'Fasttrack') 'A blank, unknown or unfilled sizing option is the starter template; names match in any case.'
$exampleByKey = @{}; foreach ($row in (Get-Content -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'LabValues.example.json') -Raw | ConvertFrom-Json).Values) { $exampleByKey[$row.Key] = $row.Value }
#The sizing a new plan starts with, as Fast Track/starter values (there are no built-in values; tests build their own)
function New-TestPreset { $p = [ordered]@{}; foreach ($key in Get-ALFSizingKeys) { $p[$key] = [string]$exampleByKey[$key] }; $p }
$fast = New-TestPreset
Assert ($fast.Count -eq 11 -and @($fast.Keys | Where-Object { -not $fast[$_] }).Count -eq 0 -and -not (Get-Command Get-ALFFasttrackSizing -ErrorAction SilentlyContinue)) 'The 11 sizing keys all have values in a new plan, and there are no built-in Fast Track values.'
$fastValues = @{ SizingMode = 'Fasttrack' }; foreach ($key in $fast.Keys) { $fastValues[$key] = $fast[$key] }
$fastBudget = Test-ALFLabSizing $fastValues
Assert ($fastBudget.NodeCount -eq 2 -and $fastBudget.GuestMemoryGB -eq 78 -and $fastBudget.RemainingHostMemoryGB -eq 18) 'Fasttrack is the default 2-node lab on Standard_D48als_v7.'
$tiny = @{ HostVMSize='Standard_D48als_v7'; HostAvailableVcpus='8'; HostMemoryGB='64'; HostMemoryReserveGB='4'
    DCVcpus='1'; DCMemoryGB='1'; AdminVcpus='1'; AdminMemoryGB='2'; NodeVcpus='4'; NodeMemoryGB='16'; NodeCount='2' }
Assert-Throws { Test-ALFLabSizing $tiny } 'The starter template keeps the lab minimums.'
$tiny.SizingMode = 'Crazy'
$crazyBudget = Test-ALFLabSizing $tiny
Assert ($crazyBudget.GuestMemoryGB -eq 35 -and $crazyBudget.Warning -match 'No guardrails' -and $crazyBudget.Warning -notmatch 'recommended|unverified') 'Let''s get crazy!! drops the lab minimums, recommendations and the D48als_v7 RAM match, and says so.'
$over = $tiny.Clone(); $over.NodeMemoryGB = '30'
Assert-Throws { Test-ALFLabSizing $over } 'Let''s get crazy!! still stops guests that need more RAM than the SuperHost has after its reserve.'
$wide = $tiny.Clone(); $wide.NodeVcpus = '9'
Assert-Throws { Test-ALFLabSizing $wide } 'Let''s get crazy!! still stops a guest with more vCPUs than the SuperHost.'
$zero = $tiny.Clone(); $zero.DCMemoryGB = '0'
Assert-Throws { Test-ALFLabSizing $zero } 'Let''s get crazy!! still needs positive whole numbers.'

$plan = [pscustomobject]@{ ClusterIdentifier='3222'; Values=@(
    [pscustomobject]@{Key='HostAvailableVcpus';Group='2. Host';Value='20'},
    [pscustomobject]@{Key='HostVMName';Group='2. Host';Value='LABHOST3222-vm'}
) }
Initialize-ALFGuestSizingPlan $plan
Assert (($plan.Values | Where-Object Key -eq 'NodeVcpus').Value -eq '12' -and ($plan.Values | Where-Object Key -eq 'HostMemoryGB').Value -eq '96') 'Older plans acquire the requested node and SuperHost defaults.'
($plan.Values | Where-Object Key -eq 'DCMemoryGB').Value = '8'
Initialize-ALFGuestSizingPlan $plan
Assert ($plan.Values.Count -eq 10 -and ($plan.Values | Where-Object Key -eq 'DCMemoryGB').Value -eq '8' -and $plan.ClusterIdentifier -eq '3222') 'Repeated migration must not duplicate fields, change selected sizes or retarget names.'
$nodeRamField = Get-ALFGuestSizingFields | Where-Object { $_.Key -eq 'NodeMemoryGB' }
$oldRamText = 'Static RAM assigned equally to each node. Minimum 36 GB each. The plan budgets this value once per node.'
$ramPlan = [pscustomobject]@{ Values = @(
    [pscustomobject]@{ Key = 'NodeMemoryGB'; Label = 'Each Azure Local node RAM (GB, min 36)'; Value = '48'; Description = $oldRamText; Hint = $oldRamText }
) }
Initialize-ALFGuestSizingPlan $ramPlan
$ramRow = $ramPlan.Values[0]
Assert ($ramRow.Label -eq $nodeRamField.Label -and $ramRow.Description -eq $nodeRamField.Detail -and $ramRow.Hint -eq $nodeRamField.Detail -and $ramRow.Value -eq '48' -and $ramPlan.Values.Count -eq 1) 'Plans saved before 2.1.9 get the recommended-36 node RAM label and help text and keep their value.'
Assert ($nodeRamField.Label -match 'recommended 36' -and $nodeRamField.Detail -notmatch 'Minimum 36') 'Node RAM is described as recommended, not a hard minimum.'
Initialize-ALFNodeCountPlan $plan
$keys = @($plan.Values | ForEach-Object Key)
$countRow = $plan.Values | Where-Object Key -eq 'NodeCount'
Assert ($keys[$keys.IndexOf('NodeCount') + 1] -eq 'NodeVcpus' -and $countRow.Value -eq '2' -and $countRow.Group -eq '2. Host') 'Older plans gain a 2-node count in the host section, just before the node sizing rows.'
$countRow.Value = '4'
Initialize-ALFNodeCountPlan $plan
Assert ($plan.Values.Count -eq 11 -and ($plan.Values | Where-Object Key -eq 'NodeCount').Value -eq '4') 'Repeated migration keeps the chosen node count.'
$exampleRows = @((Get-Content -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'LabValues.example.json') -Raw | ConvertFrom-Json).Values)
$exampleKeys = @($exampleRows | ForEach-Object Key)
$exampleCount = $exampleRows | Where-Object Key -eq 'NodeCount'
$migratedCount = Get-ALFNodeCountRow $exampleCount.Group
$sameFields = @('Label', 'Value', 'Example', 'Pattern', 'Description', 'Hint', 'UsedIn' | Where-Object { $exampleCount.$_ -cne $migratedCount.$_ }).Count -eq 0
Assert ($sameFields -and $exampleKeys[$exampleKeys.IndexOf('NodeCount') + 1] -eq 'NodeVcpus') 'New plans and migrated plans get the same node-count row before the node sizing rows.'

$script:HostInfo = [pscustomobject]@{NumberOfLogicalProcessors=20;TotalPhysicalMemory=([long](95.9 * 1GB))}
function Get-CimInstance { param($ClassName, $ErrorAction) return $script:HostInfo }
try {
    Assert-ALFGuestSizingHost $values $budget 3>$null
    Assert $true 'Allow normal OS/firmware accounting slightly below the nominal 96 GB.'
    $script:HostInfo.NumberOfLogicalProcessors = 16
    Assert-Throws { Assert-ALFGuestSizingHost $values $budget } 'Reject a real host exposing fewer CPUs than planned.'
    $lean = $values.Clone(); $lean.HostAvailableVcpus = '16'
    Assert-ALFGuestSizingHost $lean (Test-ALFLabSizing $lean) 3>$null
    Assert $true 'A 16-vCPU SuperHost planned for 16 vCPUs can create guests (with a warning).'
    $lean.HostAvailableVcpus = '12'; $script:HostInfo.NumberOfLogicalProcessors = 11
    Assert-Throws { Assert-ALFGuestSizingHost $lean (Test-ALFLabSizing $lean) } 'Reject a real host below the 12-vCPU lab minimum.'
    $script:HostInfo.NumberOfLogicalProcessors = 20; $script:HostInfo.TotalPhysicalMemory = 80GB
    Assert-Throws { Assert-ALFGuestSizingHost $values $budget } 'Reject a real host too small for the planned RAM and reserve before creating disks or VMs.'
    $script:HostInfo.NumberOfLogicalProcessors = 64; $script:HostInfo.TotalPhysicalMemory = 256GB
    Assert-ALFGuestSizingHost $custom $customBudget
    Assert $true 'A custom host matching declared capacity can create the planned guests.'
    $script:HostInfo.NumberOfLogicalProcessors = 32
    Assert-Throws { Assert-ALFGuestSizingHost $custom $customBudget } 'Manual on-premises sizing must not hide an undersized real host.'
    $script:HostInfo.NumberOfLogicalProcessors = 8; $script:HostInfo.TotalPhysicalMemory = 64GB
    Assert-ALFGuestSizingHost $tiny $crazyBudget 3>$null
    Assert $true 'Let''s get crazy!! creates guests on an 8-vCPU host planned for 8 vCPUs.'
    $starterTiny = $tiny.Clone(); $starterTiny.SizingMode = 'Starter'
    Assert-Throws { Assert-ALFGuestSizingHost $starterTiny $crazyBudget } 'The starter template keeps the 12-vCPU real-host minimum.'
    $script:HostInfo.NumberOfLogicalProcessors = 6
    Assert-Throws { Assert-ALFGuestSizingHost $tiny $crazyBudget } 'Let''s get crazy!! still stops when the real host has fewer vCPUs than planned.'
    $script:HostInfo.NumberOfLogicalProcessors = 8; $script:HostInfo.TotalPhysicalMemory = 32GB
    Assert-Throws { Assert-ALFGuestSizingHost $tiny $crazyBudget } 'Let''s get crazy!! still stops when the real host has less RAM than planned.'
} finally { Remove-Item function:Get-CimInstance }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path (Split-Path $PSScriptRoot -Parent) 'ALFLabBuilder.ps1'), [ref]$tokens, [ref]$errors)
$fn = $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Update-LabSizingStatus'}, $true)[0]
. ([scriptblock]::Create($fn.Extent.Text))
$items = @($values.GetEnumerator() | ForEach-Object {[pscustomobject]@{Key=$_.Key;Value=$_.Value;Status='';Hint=''}})
foreach ($name in 'Get-ALFSizingChart', 'Update-SizingChart') { . ([scriptblock]::Create($ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name}, $true)[0].Extent.Text)) }
$script:HostSkus = @(); $script:HostSkuContext = ''
$script:SizingMode = ''
Assert ((Update-LabSizingStatus) -and $script:SizingSummaryText -match '^Choose a sizing option above \(the Fast Track values are shown until you do\)\. 2 nodes: 78 / 80') 'Until a sizing option is chosen, the summary asks for one.'
$script:SizingMode = 'Starter'
Assert (Update-LabSizingStatus) 'Planning accepts the default budget even without Azure refresh.'
Assert ($script:SizingSummaryText -match '78 / 80' -and $script:SizingSummaryText -match '28 guest vCPUs / 20') 'Show RAM headroom and shared CPU allocations together.'
($items | Where-Object Key -eq 'HostAvailableVcpus').Value = '16'
Assert ((Update-LabSizingStatus) -and $script:SizingSummaryText -match 'below the recommended 20' -and ($items | Where-Object Key -eq 'HostAvailableVcpus').Status -eq '') 'Planning allows a 16-vCPU SuperHost and shows the performance warning.'
($items | Where-Object Key -eq 'HostAvailableVcpus').Value = '11'
Assert (-not (Update-LabSizingStatus) -and ($items | Where-Object Key -eq 'HostAvailableVcpus').Status -eq 'Invalid sizing') 'Planning flags a SuperHost below the 12-vCPU minimum.'
$cpuItem = $items | Where-Object Key -eq 'HostAvailableVcpus'; $cpuItem.Value = '20'; $cpuItem.Status = ''
$items += [pscustomobject]@{Key='NodeCount';Value='3';Status='';Hint=''}
Assert (-not (Update-LabSizingStatus) -and $script:SizingSummaryText -match '3 nodes' -and ($items | Where-Object Key -eq 'HostMemoryReserveGB').Status -eq 'Invalid sizing') 'Planning three nodes on the default SuperHost is flagged before rollout.'
($items | Where-Object Key -eq 'NodeCount').Value = '17'
Assert (-not (Update-LabSizingStatus) -and ($items | Where-Object Key -eq 'NodeCount').Status -eq 'Invalid sizing') 'An out-of-range node count marks its own row.'
($items | Where-Object Key -eq 'NodeCount').Value = '2'
Assert ((Update-LabSizingStatus) -and $script:SizingSummaryText -match '^2 nodes: 78 / 80' -and ($items | Where-Object Key -eq 'NodeCount').Status -eq 'OK') 'The summary names the planned node count.'
Assert (($items | Where-Object Key -eq 'NodeMemoryGB').Status -eq 'OK') 'The recommended 36 GB node RAM is OK.'
($items | Where-Object Key -eq 'NodeMemoryGB').Value = '24'
Assert ((Update-LabSizingStatus) -and ($items | Where-Object Key -eq 'NodeMemoryGB').Status -eq 'Below recommended' -and $script:SizingSummaryText -match '24 GB node RAM is below the recommended 36 GB' -and $script:LabSizingWarning -match '32 GB') 'Planning allows node RAM below 36 GB with a warning instead of blocking rollout.'
($items | Where-Object Key -eq 'NodeMemoryGB').Value = '0'
Assert (-not (Update-LabSizingStatus) -and ($items | Where-Object Key -eq 'NodeMemoryGB').Status -eq 'Invalid sizing') 'Node RAM must still be a positive whole number.'
($items | Where-Object Key -eq 'NodeMemoryGB').Value = '72'
Assert (-not (Update-LabSizingStatus)) 'Planning reports insufficient RAM before command copying or rollout.'
Assert ($script:SizingSummaryText -match '^INVALID LAB SIZING:') 'Expose the actionable allocation failure in the live summary.'
$chart = $script:SizingChart
$ramBar = $chart.Bars[0]; $cpuBar = $chart.Bars[1]
Assert ($chart.Text -ceq $script:SizingSummaryText -and $chart.Color -eq '#A4262C') 'The chart after section 4 shows the summary line in its colour.'
Assert ($ramBar.Label -eq 'RAM (GB)' -and @($ramBar.Segments).Count -eq 4 -and $ramBar.MarkerVisibility -eq 'Visible' -and $ramBar.Detail -eq '166 GB needed of 96 GB - 70 GB over' -and [math]::Abs((($ramBar.Segments | Measure-Object Width -Sum).Sum) - $ramBar.TrackWidth) -lt 1 -and [math]::Abs($ramBar.MarkerX - 96 / 166 * $ramBar.TrackWidth) -lt 0.1) 'Too much RAM: the bar is scaled to what the VMs need, with a marker at the SuperHost''s RAM.'
Assert ($cpuBar.Label -eq 'vCPUs' -and $cpuBar.Detail -eq '28 vCPUs assigned to 20 host vCPUs - shared (1.4x)' -and $cpuBar.MarkerVisibility -eq 'Visible' -and $cpuBar.OverColor -ne $ramBar.OverColor) 'Shared vCPUs are tinted amber past the host''s vCPU marker, not the RAM red.'
$fit = Get-ALFSizingChart @{ HostMemoryGB = '96'; HostMemoryReserveGB = '16'; HostAvailableVcpus = '48'; DCMemoryGB = '2'; DCVcpus = '2'; AdminMemoryGB = '4'; AdminVcpus = '2'; NodeMemoryGB = '36'; NodeVcpus = '12'; NodeCount = '2' } 'fits' '#107C10' 500
Assert ($fit.Bars[0].Detail -eq '78 GB to VMs + 16 GB reserve of 96 GB; 2 GB free' -and $fit.Bars[0].MarkerVisibility -eq 'Collapsed' -and (@($fit.Bars[0].Segments | ForEach-Object Width) -join ',') -eq '10.4,20.8,375,83.3') 'A plan that fits: one RAM segment each for the DC, admin station, both nodes and the reserve, sized to the SuperHost RAM, with the rest free.'
Assert ($fit.Bars[1].Detail -eq '28 of 48 vCPUs assigned; 20 free' -and (@($fit.Bars[1].Segments | ForEach-Object Width) -join ',') -eq '20.8,20.8,250' -and $fit.Legend[2].Text -eq 'Azure Local nodes: 2 x 36 GB, 2 x 12 vCPUs' -and $fit.Legend.Count -eq 5) 'vCPUs have DC, admin station and node segments; the legend gives each VM type''s RAM and vCPUs.'
$unreadable = Get-ALFSizingChart @{ HostMemoryGB = 'x'; NodeMemoryGB = '' } 'bad' '#A4262C'
Assert (@($unreadable.Bars[0].Segments).Count -eq 0 -and $unreadable.Bars[0].MarkerVisibility -eq 'Collapsed') 'Unreadable values draw empty bars instead of failing.'
($items | Where-Object Key -eq 'NodeVcpus').Value = ''
($items | Where-Object Key -eq 'DCMemoryGB').Value = ''
Update-LabSizingStatus | Out-Null
Assert (($items | Where-Object Key -eq 'NodeVcpus').Status -eq 'Invalid sizing' -and ($items | Where-Object Key -eq 'DCMemoryGB').Status -eq 'Invalid sizing') 'Several invalid input fields must not be shown as OK when the first validation failure is reported.'
foreach ($row in $items) { if ($tiny.ContainsKey($row.Key)) { $row.Value = $tiny[$row.Key] } }
$script:SizingMode = 'Crazy'
Assert ((Update-LabSizingStatus) -and @($items | Where-Object { $_.Key -in $tiny.Keys -and $_.Status -notin '', 'OK' }).Count -eq 0 -and $script:SizingSummaryText -match 'No guardrails') 'Let''s get crazy!! shows small sizes as OK, never Below recommended, and says the guardrails are off.'
$script:SizingMode = 'Starter'
Assert (-not (Update-LabSizingStatus) -and ($items | Where-Object Key -eq 'HostMemoryGB').Status -eq 'Invalid sizing') 'The starter template flags the same sizes again.'

foreach ($name in 'Get-ALFImagePlanRows', 'Initialize-ALFImagePlan') {
    . ([scriptblock]::Create($ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name}, $true)[0].Extent.Text))
}
$imageRows = @(Get-ALFImagePlanRows)
$oldImageText = 'The host downloads https://aka.ms/hcireleaseimage/<release> to C:\ISO\AzureLocal-<release>.iso; an ISO already in C:\ISO for the same release is used as is.'
$oldTargetText = 'OPTIONAL. ... 50 is the revision. Other published examples: 12.2604.1003.1006 and 12.2602.1002.501. For a newer release, copy the full version ...'
$imagePlan = [pscustomobject]@{ Values = @(
    [pscustomobject]@{ Key = 'AzureLocalImageRelease'; Value = '2609'; Description = $oldImageText },
    [pscustomobject]@{ Key = 'TargetSolutionVersion'; Value = '12.2609.1003.7'; Description = $oldTargetText; Hint = 'Blank (pick on the node), or four numbers' }
) }
Initialize-ALFImagePlan $imagePlan
$imageRow = $imagePlan.Values | Where-Object Key -eq 'AzureLocalImageRelease'
Assert ($imageRow.Description -eq $imageRows[0].Description -and $imageRow.Value -eq '2609' -and $imagePlan.Values.Count -eq 2) 'Plans from 2.1.0 get the keep-Microsoft''s-name ISO help text and keep their release.'
$linkPlan = [pscustomobject]@{ Values = @([pscustomobject]@{ Key = 'AzureLocalImageRelease'; Value = '2611'; Hint = 'Pick 2601 to 2611 from the list (YYMM). 2611 may not be published yet - if its download fails, use Open page / the Azure portal, or choose 2610.'
    Description = 'Which Azure Local release image (ISO) ... keeps Microsoft''s file name (AzureLocal-<release>.iso if the name can''t be read); an ISO already in C:\ISO ...' }) }
Initialize-ALFImagePlan $linkPlan
Assert ($linkPlan.Values[0].Description -eq $imageRows[0].Description -and $linkPlan.Values[0].Hint -eq $imageRows[0].Hint -and $linkPlan.Values[0].Value -eq '2611' -and $imageRows[0].Description -match 'checks that the link leads to that release''s ISO and stops' -and $imageRows[0].Description -notmatch 'AzureLocal-<release>\.iso') 'Plans before 2.2.10 get the check-the-link help text (no made-up fallback name) and keep their release.'
$exampleRelease = ((Get-Content -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'LabValues.example.json') -Raw | ConvertFrom-Json).Values | Where-Object Key -eq 'AzureLocalImageRelease')
Assert ($exampleRelease.Description -eq $imageRows[0].Description -and $exampleRelease.Hint -eq $imageRows[0].Hint) 'The example plan carries the same release help text as the Planning Console.'
Assert ($ast.Extent.Text.Contains("Test-ALFRolloutImageLink `$map['AzureLocalImageRelease']") -and $ast.Extent.Text.Contains('Test-ALFAzureLocalIsoLink "https://aka.ms/hcireleaseimage/$Release" $Release 10 1')) 'Roll out scripts checks whether the chosen release''s ISO is published.'
$targetRow = $imagePlan.Values | Where-Object Key -eq 'TargetSolutionVersion'
Assert ($targetRow.Description -eq $imageRows[1].Description -and $targetRow.Hint -eq $imageRows[1].Hint -and $targetRow.Value -eq '12.2609.1003.7') 'Older plans get the drop-down help text without the out-of-support examples and keep their version.'
Assert ($imageRows[1].Description -notmatch '\b12\.260[0-4]\.' -and $ast.Extent.Text.Contains('Name="cmbTargetVersion"') -and $ast.Extent.Text.Contains('Get-ALFTargetSolutionVersionChoices $o.Value')) 'The Planning Console offers the shared version list for the target solution version.'
$replacedText = 'OPTIONAL. ... Format Major.YYMM.Build.Revision: in 12.2610.1004.50, 12 is the major line (OS 26100 / 24H2) ...'
$replacedPlan = [pscustomobject]@{ Values = @(
    [pscustomobject]@{ Key = 'AzureLocalImageRelease'; Value = '2610'; Description = $imageRows[0].Description },
    [pscustomobject]@{ Key = 'TargetSolutionVersion'; Value = '12.2610.1004.55'; Description = $replacedText; Example = '12.2610.1004.50'; Hint = 'four numbers like 12.2610.1004.50' }
) }
Initialize-ALFImagePlan $replacedPlan
$targetRow = $replacedPlan.Values | Where-Object Key -eq 'TargetSolutionVersion'
Assert ($targetRow.Description -eq $imageRows[1].Description -and $targetRow.Example -eq '12.2610.1004.59' -and $targetRow.Hint -eq $imageRows[1].Hint -and $targetRow.Value -eq '12.2610.1004.55') 'Plans from 2.1.1 to 2.1.4 get the replaced-revision help text and example; the saved value is kept for Check values to flag.'
$replacedText = 'OPTIONAL. ... Format Major.YYMM.Build.Revision: in 12.2610.1004.57, 12 is the major line (OS 26100 / 24H2) ...'
$replacedPlan = [pscustomobject]@{ Values = @(
    [pscustomobject]@{ Key = 'AzureLocalImageRelease'; Value = '2611'; Description = $imageRows[0].Description },
    [pscustomobject]@{ Key = 'TargetSolutionVersion'; Value = '12.2611.1004.10'; Description = $replacedText; Example = '12.2610.1004.57'; Hint = 'four numbers like 12.2610.1004.57' }
) }
Initialize-ALFImagePlan $replacedPlan
$targetRow = $replacedPlan.Values | Where-Object Key -eq 'TargetSolutionVersion'
Assert ($targetRow.Description -eq $imageRows[1].Description -and $targetRow.Example -eq '12.2610.1004.59' -and $targetRow.Hint -eq $imageRows[1].Hint -and $targetRow.Value -eq '12.2611.1004.10') 'Plans from 2.1.5 to 2.2.06 (help text citing 12.2610.1004.57) get the current example; the saved value is kept for Check values to flag.'
Assert ($imageRows[1].Description -match 'not valid' -and $imageRows[1].Description -notmatch '\b12\.2610\.1004\.5[057]\b') 'The help text explains that Arc rejects replaced revisions and does not cite one.'
$testValues = $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Test-Values'}, $true)[0].Extent.Text
Assert ($testValues.Contains('Get-ALFTargetSolutionVersionWarning $i.Value') -and $testValues.Contains('$problems++')) 'Check values counts a replaced target version as a problem.'

foreach ($name in 'Get-ALFPlanSections', 'Initialize-ALFPlanSections', 'Get-ALFPlanSizingChoice', 'Set-ALFSizingModeValues', 'Test-ALFSizingPreset', 'Read-ALFSizingPresets', 'Write-ALFSizingPresets', 'Format-ALFSizingPreset') {
    . ([scriptblock]::Create($ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name}, $true)[0].Extent.Text))
}
$sections = @(Get-ALFPlanSections)
$oldHost = '2. Azure host VM - super-host for the domain controller, admin station and Azure Local nodes'
function New-PlanRow($Key, $Group, $Description = '') { [pscustomobject]@{ Key = $Key; Group = $Group; Value = 'kept'; Description = $Description } }
$oldPlan = [pscustomobject]@{ Values = @(
    (New-PlanRow 'TenantId' '1. Getting started - Azure tenant and subscription'),
    (New-PlanRow 'HostVMSize' $oldHost), (New-PlanRow 'HostVMName' $oldHost), (New-PlanRow 'HostMemoryReserveGB' $oldHost),
    (New-PlanRow 'DCVcpus' $oldHost), (New-PlanRow 'NodeCount' $oldHost), (New-PlanRow 'NodeMemoryGB' $oldHost),
    (New-PlanRow 'CliCreateHostVM' $oldHost "Uses this plan. Region is the plan's Region (section 4), the same as script 00."),
    (New-PlanRow 'HostAdminName' $oldHost), (New-PlanRow 'LabSubnet' '3. Lab network'),
    (New-PlanRow 'ArcRegion' '4. Azure Local cluster'), (New-PlanRow 'OUPath' '5. Active Directory'),
    (New-PlanRow 'NodeIPEnd' '6. Nodes' 'One address per planned node (Number of Azure Local nodes in section 2, default 2, up to 16).'),
    (New-PlanRow 'DomainFqdn' '7. Azure portal deployment wizard' 'Choose it before 07dc runs - the OU path in section 5 must end with this domain.'),
    (New-PlanRow 'AdminStationName' '8. Admin station'), (New-PlanRow 'MyNote' 'Extras')
) }
Initialize-ALFPlanSections $oldPlan
$migrated = $oldPlan | ConvertTo-Json -Depth 4
$groupOf = @{}; foreach ($row in $oldPlan.Values) { $groupOf[$row.Key] = $row.Group }
Assert ((@($oldPlan.Values | ForEach-Object Key) -join ',') -eq 'TenantId,HostVMSize,HostVMName,HostMemoryReserveGB,CliCreateHostVM,HostAdminName,LabSubnet,DCVcpus,NodeCount,NodeMemoryGB,ArcRegion,OUPath,NodeIPEnd,DomainFqdn,AdminStationName,MyNote') 'Plans saved before 2.2.00: the guest VM rows move to section 4 after the lab network, in their old order, and the Super Host rows stay in section 2.'
Assert ($groupOf.HostAdminName -ceq $sections[1] -and $groupOf.HostMemoryReserveGB -ceq $sections[1] -and $groupOf.NodeCount -ceq $sections[3] -and $groupOf.ArcRegion -ceq $sections[4] -and $groupOf.NodeIPEnd -ceq $sections[6] -and $groupOf.AdminStationName -ceq $sections[8] -and $groupOf.MyNote -ceq 'Extras' -and @($oldPlan.Values | Where-Object Value -ne 'kept').Count -eq 0) 'Old sections 4-8 become 5-9; values and unknown sections are kept.'
$help = @{}; foreach ($row in $oldPlan.Values) { $help[$row.Key] = $row.Description }
Assert ($help.CliCreateHostVM -match 'Region \(section 5\)' -and $help.NodeIPEnd -match 'nodes in section 4,' -and $help.DomainFqdn -match 'OU path in section 6') 'Help text that names a section is renumbered.'
Initialize-ALFPlanSections $oldPlan
Assert (($oldPlan | ConvertTo-Json -Depth 4) -ceq $migrated) 'Upgrading the sections again changes nothing.'
$examplePlan = Get-Content -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'LabValues.example.json') -Raw | ConvertFrom-Json
$exampleJson = $examplePlan | ConvertTo-Json -Depth 6
Initialize-ALFPlanSections $examplePlan
$sectionIndex = @($examplePlan.Values | ForEach-Object { [array]::IndexOf($sections, $_.Group) })
Assert (($examplePlan | ConvertTo-Json -Depth 6) -ceq $exampleJson -and $sectionIndex -notcontains -1 -and (($sectionIndex | Sort-Object) -join ',') -eq ($sectionIndex -join ',')) 'New plans already use the nine sections, in order.'
Assert ((@($examplePlan.Values | Where-Object Group -ceq $sections[1] | ForEach-Object Key) -join ',') -eq 'SuperHostType,HostVMSize,HostAvailableVcpus,HostMemoryGB,HostResourceGroup,CliCreateHostRG,HostVMName,CliCreateHostVM,HostAdminName,HostAdminPassword' -and $sections[1] -ceq '2. Super Host - Azure VM or on-premises Hyper-V host. This will host the VMs used in this lab') 'Section 2 is only the Super Host: its type first, its size, CPUs and RAM, then the Azure-only rows.'
Assert ((@($examplePlan.Values | Where-Object Group -ceq $sections[3] | ForEach-Object Key) -join ',') -eq 'DCVcpus,DCMemoryGB,AdminVcpus,AdminMemoryGB,NodeCount,NodeVcpus,NodeMemoryGB,HostMemoryReserveGB') 'Section 4 holds the lab VM sizing, with Reserve RAM for Super Host last (just above the sizing chart).'
$phaseCode = $ast.EndBlock.Statements | Where-Object { $_ -is [Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq '$SectionPhase' } | Select-Object -First 1
. ([scriptblock]::Create($phaseCode.Extent.Text))
Assert ((@(1..9 | ForEach-Object { $SectionPhase["$_"] }) -join ',') -eq 'Lab,Lab,Lab,Lab,Cluster,Cluster,Cluster,Cluster,Lab') 'Section 4 is blue like the other lab sections; 5-8 are the purple cluster sections.'

function New-SizingRow($Key, $Value) { [pscustomobject]@{ Key = $Key; Label = "$Key label"; Value = $Value; Locked = $false } }
$sizingRows = @((New-SizingRow 'HostVMSize' 'Standard_E32s_v5'), (New-SizingRow 'HostMemoryGB' '256'), (New-SizingRow 'NodeCount' '3'), (New-SizingRow 'NodeVcpus' '12'), (New-SizingRow 'HostVMName' 'LABHOST2200-vm'))
$preview = @(Set-ALFSizingModeValues $sizingRows 'Fasttrack' $fast -Preview)
Assert ($preview.Count -eq 3 -and $preview[0] -ceq 'HostVMSize label: Standard_E32s_v5 -> Standard_D48als_v7' -and $sizingRows[0].Value -eq 'Standard_E32s_v5' -and -not $sizingRows[0].Locked) 'Fasttrack lists what it would change before anything is changed.'
$changed = @(Set-ALFSizingModeValues $sizingRows 'Fasttrack' $fast)
Assert ($changed.Count -eq 3 -and (@($sizingRows[0..3] | ForEach-Object Value) -join ',') -eq 'Standard_D48als_v7,96,2,12' -and @($sizingRows[0..3] | Where-Object { -not $_.Locked }).Count -eq 0 -and $sizingRows[4].Value -eq 'LABHOST2200-vm' -and -not $sizingRows[4].Locked) 'Fasttrack sets and locks only the sizing rows.'
Assert (@(Set-ALFSizingModeValues $sizingRows 'Fasttrack' $fast).Count -eq 0) 'Choosing fasttrack again changes nothing.'
$null = Set-ALFSizingModeValues $sizingRows 'Crazy' $null
Assert (@($sizingRows | Where-Object Locked).Count -eq 0 -and $sizingRows[0].Value -eq 'Standard_D48als_v7') 'Let''s get crazy!! unlocks the sizing rows and keeps their values.'
$starterValues = New-TestPreset; $starterValues.NodeCount = '3'
$starterChanges = @(Set-ALFSizingModeValues $sizingRows 'Starter' $starterValues)
Assert ($starterChanges.Count -eq 1 -and $sizingRows[2].Value -eq '3' -and @($sizingRows | Where-Object Locked).Count -eq 0) 'The starter template applies its recorded values and leaves the rows editable.'
$unchosen = @(Set-ALFSizingModeValues $sizingRows '' $fast)
Assert ($unchosen.Count -eq 1 -and $sizingRows[2].Value -eq '2' -and @($sizingRows[0..3] | Where-Object { -not $_.Locked }).Count -eq 0 -and -not $sizingRows[4].Locked) 'Until an option is chosen, the fasttrack values are filled in and locked.'
$typeRows = @((New-SizingRow 'SuperHostType' 'AzureVM'), (New-SizingRow 'HostVMSize' 'Standard_E32s_v5'), (New-SizingRow 'HostMemoryGB' '96'))
$onPremisesPreset = New-TestPreset; $onPremisesPreset.HostVMSize = 'Custom (on-premises)'; $onPremisesPreset.HostMemoryGB = '256'
$typeChanges = @(Set-ALFSizingModeValues $typeRows 'Fasttrack' $onPremisesPreset)
Assert ($typeChanges -contains 'SuperHostType label: AzureVM -> OnPremises' -and $typeRows[0].Value -eq 'OnPremises' -and $typeRows[1].Value -eq 'Standard_E32s_v5' -and $typeRows[2].Value -eq '256') 'Values saved for an on-premises Super Host choose it and keep the plan''s Azure size instead of writing Custom (on-premises) into the SKU.'
Assert (-not $typeRows[0].Locked -and $typeRows[1].Locked -and -not $typeRows[2].Locked) 'Fast Track locks the SKU but not the Super Host type or an on-premises host''s RAM.'
$hostRows = @((New-SizingRow 'SuperHostType' 'OnPremises'), (New-SizingRow 'HostVMSize' 'Standard_D48als_v7'), (New-SizingRow 'HostAvailableVcpus' '64'), (New-SizingRow 'HostMemoryGB' '256'), (New-SizingRow 'HostMemoryReserveGB' '32'), (New-SizingRow 'NodeMemoryGB' '48'))
$onPremisesChanges = @(Set-ALFSizingModeValues $hostRows 'Fasttrack' $fast)
Assert ((@($hostRows[2..4] | ForEach-Object Value) -join ',') -eq '64,256,32' -and @($hostRows[2..4] | Where-Object Locked).Count -eq 0 -and $hostRows[5].Value -eq '36' -and $hostRows[5].Locked -and $hostRows[1].Locked -and $onPremisesChanges.Count -eq 1) 'On-premises under Fast Track: the typed vCPUs, RAM and reserve are kept and stay editable; the guest sizing is still set and locked.'
$null = Set-ALFSizingModeValues $hostRows '' $fast
Assert ((@($hostRows[2..4] | ForEach-Object Value) -join ',') -eq '64,256,32' -and @($hostRows[2..4] | Where-Object Locked).Count -eq 0) 'Before a sizing option is chosen, an on-premises host''s values are also kept and editable.'
$hostRows[0].Value = 'AzureVM'
$backToAzure = @(Set-ALFSizingModeValues $hostRows 'Fasttrack' $fast -KeepHostType)
Assert ((@($hostRows[2..4] | ForEach-Object Value) -join ',') -eq '20,96,16' -and @($hostRows[2..4] | Where-Object { -not $_.Locked }).Count -eq 0 -and $backToAzure.Count -eq 3) 'Back on Azure VM, Fast Track sets its host values and locks them again.'
$null = Set-ALFSizingModeValues $hostRows 'Fasttrack' $onPremisesPreset -KeepHostType
Assert ($hostRows[0].Value -eq 'AzureVM' -and (@($hostRows[2..4] | ForEach-Object Value) -join ',') -eq '20,96,16' -and @($hostRows[2..4] | Where-Object Locked).Count -eq 0) 'Picking Azure VM is not undone by Fast Track values saved for an on-premises host; their host values do not fit an Azure size, so the rows stay editable.'
Assert ((Format-ALFSizingPreset $onPremisesPreset) -like 'On-premises Super Host, 20 vCPUs, 256 GB RAM*') 'Values saved for an on-premises Super Host are described as such.'
#The table row class: the Super Host type option buttons and the greyed-out Azure-only rows
$classSource = ($tokens | Where-Object { $_.Kind -eq 'HereStringLiteral' -and $_.Value.Contains('public class LabValue') } | Select-Object -First 1).Value
Add-Type -TypeDefinition $classSource.Replace('public class LabValue', 'public class LabValueSuperHostTest')
$typeRow = New-Object LabValueSuperHostTest
$typeRow.Value = 'AzureVM'
Assert ($typeRow.IsAzureVm -and -not $typeRow.IsOnPremises) 'Azure VM is checked for an Azure VM Super Host.'
$typeRow.IsOnPremises = $true; $typeRow.IsAzureVm = $false
Assert ($typeRow.Value -ceq 'OnPremises' -and $typeRow.IsOnPremises -and -not $typeRow.IsAzureVm) 'Clicking On-premises saves OnPremises; the other button clearing itself changes nothing.'
$typeRow.IsAzureVm = $true; $typeRow.IsOnPremises = $false
Assert ($typeRow.Value -ceq 'AzureVM') 'Clicking Azure VM saves AzureVM.'
$skuRow = New-Object LabValueSuperHostTest
Assert ($skuRow.Usable) 'An Azure-only row is usable for an Azure VM Super Host.'
$skuRow.NotApplicable = $true
Assert (-not $skuRow.Usable -and $skuRow.Editable) 'On-premises greys out an Azure-only row without locking it.'
$skuRow.NotApplicable = $false; $skuRow.Locked = $true
Assert (-not $skuRow.Usable) 'Fast Track still disables a locked SKU.'
$xamlText = ($tokens | Where-Object { $_.Kind -eq 'HereStringLiteral' -and $_.Value.TrimStart().StartsWith('<Window') } | Select-Object -First 1).Value
Assert ($xamlText.Contains('Content="On-premises Windows Server with Hyper-V" IsChecked="{Binding IsOnPremises, Mode=TwoWay}"') -and $xamlText.Contains('Content="Azure VM" IsChecked="{Binding IsAzureVm, Mode=TwoWay}"') -and $xamlText.Contains('<DockPanel IsEnabled="{Binding Usable}">') -and $xamlText.Contains('Binding="{Binding NotApplicable}" Value="True"><Setter Property="Foreground" Value="#A0A0A0"/>')) 'Section 2 shows the two Super Host type buttons; the SKU and Refresh Azure sizes grey out with the Azure-only rows.'
Assert ($xamlText.Contains("<DataTrigger Binding=`"{Binding Name}`" Value=`"$($sections[3])`"><Setter Property=`"Visibility`" Value=`"Visible`"/>") -and $xamlText.Contains('Content="{Binding Tag, RelativeSource={RelativeSource AncestorType=Window}}"') -and -not $xamlText.Contains('txtSizingSummary')) 'The sizing summary and bar chart sit right after section 4, not at the top of the window.'
$choices = foreach ($plan in [pscustomobject]@{ Values = @() }, [pscustomobject]@{ SizingMode = '' }, [pscustomobject]@{ SizingMode = ' ' }, [pscustomobject]@{ SizingMode = 'crazy' }, [pscustomobject]@{ SizingMode = 'Fasttrack' }, [pscustomobject]@{ SizingMode = 'unknown' }) { "[$(Get-ALFPlanSizingChoice $plan)]" }
Assert (($choices -join ',') -ceq '[Starter],[],[],[Crazy],[Fasttrack],[Starter]') 'Plans saved before 2.2.00 use the starter template; a blank choice means none chosen yet.'

. (Join-Path (Split-Path $PSScriptRoot -Parent) 'ALFHostSizing.ps1')
$shipped = Read-ALFSizingPresets (Join-Path (Split-Path $PSScriptRoot -Parent) 'SizingPresets.json')
Assert ($shipped.Problems.Count -eq 0 -and -not $shipped.Missing -and $shipped.Presets.Fasttrack.Count -eq 11 -and @($fast.Keys | Where-Object { $shipped.Presets.Starter[$_] -cne $fast[$_] }).Count -eq 0) 'The shipped SizingPresets.json has usable Fast Track values, and its starter template is the sizing a new plan starts with.'
$presetFile = Join-Path ([IO.Path]::GetTempPath()) ('ALF-SizingPresets-' + [guid]::NewGuid().ToString('N') + '.json')
try {
    $none = Read-ALFSizingPresets $presetFile
    Assert ($none.Missing -and $none.Presets.Count -eq 0 -and $none.Problems.Fasttrack -match 'was not found' -and $none.Problems.Starter -match 'was not found') 'Without SizingPresets.json neither option has values - there are no built-in ones.'
    $threeNodes = New-TestPreset
    $threeNodes.HostVMSize = 'Standard_E32s_v5'; $threeNodes.HostAvailableVcpus = '32'; $threeNodes.HostMemoryGB = '256'; $threeNodes.NodeCount = '3'; $threeNodes.NodeMemoryGB = '48'
    Assert ((Test-ALFSizingPreset $threeNodes) -eq '') 'A 3-node E32s_v5 sizing can be recorded.'
    Write-ALFSizingPresets $presetFile @{ Fasttrack = $threeNodes; Starter = (New-TestPreset) }
    $bytes = [IO.File]::ReadAllBytes($presetFile)
    $read = Read-ALFSizingPresets $presetFile
    Assert ($read.Problems.Count -eq 0 -and @($threeNodes.Keys | Where-Object { $read.Presets.Fasttrack[$_] -cne $threeNodes[$_] }).Count -eq 0 -and $bytes[0] -eq 0xEF -and -not ([Text.Encoding]::UTF8.GetString($bytes) -match '(?<!\r)\n') -and ([Text.Encoding]::UTF8.GetString($bytes)) -match 'there are no built-in values') 'Recorded values read back the same; the file is UTF-8 with CRLF like LabValues.json and says there are no built-in values.'
    Assert ((Format-ALFSizingPreset $read.Presets.Fasttrack) -ceq 'Standard_E32s_v5, 32 vCPUs, 256 GB RAM (16 GB reserved); DC 2 vCPUs/2 GB; admin station 2 vCPUs/4 GB; 3 nodes at 12 vCPUs/48 GB each') 'The recorded values are described in one line for tooltips and questions.'
    $starterOnly = New-TestPreset; $starterOnly.NodeVcpus = '14'
    Write-ALFSizingPresets $presetFile @{ Starter = $starterOnly }
    $read = Read-ALFSizingPresets $presetFile
    Assert ($read.Presets.Fasttrack.NodeCount -eq '3' -and $read.Presets.Starter.NodeVcpus -eq '14') 'Saving one option keeps the other option in the file.'
    Set-Content -LiteralPath $presetFile -Value '{ "Fasttrack": { "HostVMSize": "Standard_D48als_v7", "HostAvailableVcpus": 20, "HostMemoryGB": 96, "HostMemoryReserveGB": 16, "DCVcpus": 2, "DCMemoryGB": 2, "AdminVcpus": 2, "AdminMemoryGB": 4, "NodeVcpus": 12, "NodeMemoryGB": 32, "NodeCount": 2 }, "Starter": { "HostMemoryGB": "64" } }'
    $partial = Read-ALFSizingPresets $presetFile
    Assert ($partial.Presets.Fasttrack.NodeMemoryGB -ceq '32' -and -not $partial.Presets.Contains('Starter') -and $partial.Problems.Starter -match 'Starter values .* not usable: HostVMSize has no value') 'Numbers typed without quotes work; an option with a value left out is not used, and the problem names it - nothing is filled in.'
    $refreshedOnly = New-TestPreset; $refreshedOnly.HostVMSize = 'Standard_D96als_v7'
    Assert ((Test-ALFSizingPreset $refreshedOnly) -match 'not a built-in size') 'Only sizes known offline can be recorded, so a locked fasttrack plan never needs an Azure refresh.'
    $onPremises = New-TestPreset; $onPremises.HostVMSize = 'Custom (on-premises)'; $onPremises.HostAvailableVcpus = '64'; $onPremises.HostMemoryGB = '256'
    Assert ((Test-ALFSizingPreset $onPremises) -eq '') 'Custom (on-premises) can be recorded.'
    $belowMinimum = New-TestPreset; $belowMinimum.NodeVcpus = '8'
    Assert ((Test-ALFSizingPreset $belowMinimum) -match 'at least 12') 'Sizing below the lab minimums (Let''s get crazy!! values) is not recorded.'
    Set-Content -LiteralPath $presetFile -Value '{ broken'
    $broken = Read-ALFSizingPresets $presetFile
    Assert ($broken.Presets.Count -eq 0 -and $broken.Problems.Fasttrack -match 'could not be read' -and -not $broken.Missing) 'A damaged SizingPresets.json is reported and neither option has values.'

    #The Planning Console reads the file again whenever it needs the values, and creates a missing one from the plan
    foreach ($name in 'Update-SizingPresets', 'Get-CurrentSizingPreset', 'Get-SizingModeTitle', 'Test-OnPremisesPlan') {
        . ([scriptblock]::Create($ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name}, $true)[0].Extent.Text))
    }
    $SizingPresetsFile = $presetFile
    $script:PresetLog = @(); function Write-Log([string]$Text) { $script:PresetLog += @($Text) }
    $items = @(foreach ($key in $fast.Keys) { [pscustomobject]@{ Key = $key; Value = $fast[$key] } }) + [pscustomobject]@{ Key = 'SuperHostType'; Value = 'AzureVM' }
    $script:SizingPresets = @{}; $script:SizingPresetProblems = @{}
    Remove-Item -LiteralPath $presetFile
    Update-SizingPresets | Out-Null
    Assert ((Test-Path -LiteralPath $presetFile) -and @($fast.Keys | Where-Object { $script:SizingPresets.Fasttrack[$_] -cne $fast[$_] -or $script:SizingPresets.Starter[$_] -cne $fast[$_] }).Count -eq 0 -and @($script:PresetLog | Where-Object { $_ -match '^Created .* from this plan''s sizing' }).Count -eq 1) 'A missing SizingPresets.json is created from the current plan''s sizing, for both options.'
    $edited = New-TestPreset; $edited.NodeCount = '3'; $edited.HostVMSize = 'Standard_E32s_v5'; $edited.HostAvailableVcpus = '32'; $edited.HostMemoryGB = '256'
    Write-ALFSizingPresets $presetFile @{ Fasttrack = $edited }
    Update-SizingPresets | Out-Null
    Assert ($script:SizingPresets.Fasttrack.NodeCount -eq '3' -and (Get-SizingModeTitle 'Fasttrack') -eq '3-Node Azure Local Fast Track') 'An edit to the file is picked up the next time the values are needed, without Reload.'
    Set-Content -LiteralPath $presetFile -Value '{ broken'
    $script:PresetLog = @()
    Update-SizingPresets | Out-Null
    Assert (-not $script:SizingPresets.Contains('Fasttrack') -and $script:SizingPresetProblems.Fasttrack -match 'could not be read' -and (Get-SizingModeTitle 'Fasttrack') -eq 'Azure Local Fast Track' -and @($script:PresetLog | Where-Object { $_ -match '^WARNING: .*could not be read' }).Count -eq 2 -and (Get-Content -LiteralPath $presetFile -Raw).Trim() -eq '{ broken') 'A damaged file is reported, not overwritten, and the Fast Track button has no values.'
    Remove-Item -LiteralPath $presetFile
    ($items | Where-Object Key -eq 'NodeVcpus').Value = '8'
    Update-SizingPresets | Out-Null
    Assert (-not (Test-Path -LiteralPath $presetFile) -and @($script:PresetLog | Where-Object { $_ -match 'not found, and this plan''s sizing can''t be used' }).Count -eq 1) 'A plan whose sizing fails the checks does not create the file.'
    $selectText = $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Select-SizingMode'}, $true)[0].Extent.Text
    Assert ($selectText.IndexOf('Update-SizingPresets') -ge 0 -and $selectText.IndexOf('Update-SizingPresets') -lt $selectText.IndexOf('$preset = $script:SizingPresets[$Mode]') -and $selectText.Contains("Write-Log `"Sizing option not changed: `$problem`"")) 'Clicking Fast Track or starter template reads the file first, and does nothing (with a message) when its values can''t be used.'
    $menuText = $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'New-SizingPresetMenu'}, $true)[0].Extent.Text
    Assert ($menuText -notmatch 'built-in' -and $menuText.Contains('Save current sizing as the') -and $menuText.Contains('Open SizingPresets.json')) 'The right-click menu has Save and Open, and no reset to built-in values.'
}
finally { Remove-Item -LiteralPath $presetFile -ErrorAction SilentlyContinue }
Write-Output "PASS: $script:Passed guest-sizing checks; no provisioning."
