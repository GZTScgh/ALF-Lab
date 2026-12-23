# Version: ALF Lab Builder 2.2.08
# Shared planning and creation checks for the four nested guests.
function Get-ALFGuestSizingFields {
    @(
        @{ Key='HostMemoryGB'; Label='Super Host RAM (GB)'; Default='96'; Minimum=96; Detail='Enter the SuperHost RAM available to this lab. An on-premises Super Host uses your manually entered capacity; Azure sizes must match known SKU memory. Actual host capacity is checked before guest creation.' }
        @{ Key='HostMemoryReserveGB'; Label='Reserve RAM for Super Host (GB)'; Default='16'; Minimum=1; Detail='RAM kept for the SuperHost OS and Hyper-V, not assigned to guests. Default 16 GB. Guest RAM plus this reserve must fit the host.' }
        @{ Key='DCVcpus'; Label='DC vCPUs (minimum 2)'; Default='2'; Minimum=2; Detail='Processors for ContosoDC1. Minimum 2. CPU is shared across VMs; this is not a dedicated CPU reservation.' }
        @{ Key='DCMemoryGB'; Label='DC RAM (GB, minimum 2)'; Default='2'; Minimum=2; Detail='Static RAM for ContosoDC1. Minimum 2 GB. Increase if the lab has spare memory.' }
        @{ Key='AdminVcpus'; Label='Admin station vCPUs (minimum 2)'; Default='2'; Minimum=2; Detail='Processors for the planned admin station. Minimum 2. CPU is shared across VMs.' }
        @{ Key='AdminMemoryGB'; Label='Admin station RAM (GB, minimum 4)'; Default='4'; Minimum=4; Detail='Static RAM for the planned admin station. Minimum 4 GB.' }
        @{ Key='NodeVcpus'; Label='Each Azure Local node vCPUs (min 12)'; Default='12'; Minimum=12; Detail='Processors assigned equally to each node. Minimum 12 per node. The plan budgets the Number of Azure Local nodes above (default 2); Host Console step 9 can change it (2-16) and checks the host for that many before creating VMs.' }
        @{ Key='NodeMemoryGB'; Label='Each Azure Local node RAM (GB, recommended 36)'; Default='36'; Minimum=1; Recommended=36; Detail='Static RAM assigned equally to each node. 36 GB each is recommended. Less is allowed for testing with a warning; below 32 GB is under Microsoft''s documented Azure Local minimum, so deployment and updates may be slow or fail. The plan budgets this value once per node in the Number of Azure Local nodes above (default 2); Host Console step 9 can change it (2-16) and stops before creating VMs if the host RAM cannot hold that many.' }
    )
}

#Super Host type (Planning Console section 2): OnPremises = an existing Windows Server with Hyper-V, AzureVM = created
#in Azure by script 00. Plans and sizing presets saved before 2.2.08 mark on-premises with the size Custom (on-premises).
function Test-ALFOnPremisesHost($Values) {
    return [string]$Values['SuperHostType'] -eq 'OnPremises' -or [string]$Values['HostVMSize'] -eq 'Custom (on-premises)'
}

#Sizing options, chosen with the three buttons at the top of the Planning Console:
#  Fasttrack = Azure Local fasttrack: recorded values, locked.
#  Starter   = Azure Local starter template: recorded values, editable, with the lab minimums and recommendations
#              (plans saved before 2.2.00).
#  Crazy     = Let's get crazy!!: no lab minimums, recommendations or SKU RAM match. Guests must still fit the SuperHost.
#The Planning Console records the fasttrack and starter values in SizingPresets.json; the scripts only need the option.
function Get-ALFSizingModes { @('Fasttrack', 'Starter', 'Crazy') }

#A blank (no option chosen yet in the Planning Console), unknown or unfilled ({{SizingMode}}) option is Starter.
function Get-ALFSizingMode([string]$Mode) {
    foreach ($known in Get-ALFSizingModes) { if ($known -ieq "$Mode".Trim()) { return $known } }
    return 'Starter'
}

#The built-in fasttrack and starter template values (used when SizingPresets.json has none):
#Standard_D48als_v7 with 20 vCPUs and 96 GB, and every guest at its default.
function Get-ALFFasttrackSizing {
    $values = [ordered]@{ HostVMSize = 'Standard_D48als_v7'; HostAvailableVcpus = '20' }
    foreach ($field in Get-ALFGuestSizingFields) { $values[$field.Key] = $field.Default }
    $values['NodeCount'] = '2'
    return $values
}

function Get-ALFNodeCountRow([string]$Group) {
    [pscustomobject]@{
        Key='NodeCount'; Group=$Group; Label='Number of Azure Local nodes (2-16)'; Value='2'
        Description='How many Azure Local node VMs the lab plans for (2 to 16, default 2). The SuperHost RAM and vCPU budget counts each node''s RAM and vCPUs this many times, so memory is planned before the SuperHost is built. Names after NodeName2 are suggested by continuing the numbering (for example AzL2208Node3), and the node IP range must hold one address per node. Host Console step 9 starts with this many nodes and can still change it.'
        Example='2'; Pattern='^([2-9]|1[0-6])$'
        Hint='2 to 16. Budgets node RAM/vCPU on the SuperHost; Host Console step 9 can still change it.'
        UsedIn='ALFGuestSizing.ps1, 00, 04dc, 04adm, 10, 11, ALFHostConsole.ps1'
        DifferentFrom=''; Type=''; Command=''; Private=$false
    }
}

#Adds the node-count row to plans saved before 2.1.1 (before the node sizing rows).
function Initialize-ALFNodeCountPlan($Plan) {
    if ($Plan.Values | Where-Object Key -eq 'NodeCount') { return }
    $anchor = $Plan.Values | Where-Object Key -eq 'NodeVcpus' | Select-Object -First 1
    $after = $false
    if (-not $anchor) {
        $anchor = $Plan.Values | Where-Object Key -eq 'HostAvailableVcpus' | Select-Object -First 1
        $after = $true
    }
    $group = if ($anchor) { $anchor.Group } else { '' }
    $row = Get-ALFNodeCountRow $group
    $rows = @()
    foreach ($existing in $Plan.Values) {
        if ($anchor -and -not $after -and $existing.Key -eq $anchor.Key) { $rows += $row }
        $rows += $existing
        if ($anchor -and $after -and $existing.Key -eq $anchor.Key) { $rows += $row }
    }
    if (-not $anchor) { $rows += $row }
    $Plan.Values = $rows
}

function Initialize-ALFGuestSizingPlan($Plan) {
    #Plans saved before 2.1.9 still say node RAM has a hard 36 GB minimum; replace only that old help text.
    $nodeMemory = $Plan.Values | Where-Object Key -eq 'NodeMemoryGB' | Select-Object -First 1
    if ($nodeMemory -and ($nodeMemory.Label -eq 'Each Azure Local node RAM (GB, min 36)' -or "$($nodeMemory.Description)" -match 'Minimum 36 GB each')) {
        $field = Get-ALFGuestSizingFields | Where-Object { $_.Key -eq 'NodeMemoryGB' }
        $nodeMemory.Label = $field.Label
        $nodeMemory.Description = $field.Detail
        if ($nodeMemory.PSObject.Properties['Hint']) { $nodeMemory.Hint = $field.Detail }
    }
    $anchor = $Plan.Values | Where-Object Key -eq 'HostAvailableVcpus' | Select-Object -First 1
    if (-not $anchor) { return }
    $rows = @()
    foreach ($row in $Plan.Values) {
        $rows += $row
        if ($row.Key -eq $anchor.Key) {
            foreach ($field in Get-ALFGuestSizingFields) {
                if (-not ($Plan.Values | Where-Object Key -eq $field.Key)) {
                    $rows += [pscustomobject]@{
                        Key=$field.Key; Group=$anchor.Group; Label=$field.Label; Value=$field.Default
                        Description=$field.Detail; Example=$field.Default; Pattern='^[1-9][0-9]*$'
                        Hint=$field.Detail; UsedIn='ALFGuestSizing.ps1, 00, 04dc, 04adm, 10'
                        DifferentFrom=''; Type=''; Command=''; Private=$false
                    }
                }
            }
        }
    }
    $Plan.Values = $rows
}

#NodeCount is the number of Azure Local nodes (2-16). Without -NodeCount the plan's NodeCount value
#is used (2 if the plan has none); script 10 passes the count actually chosen in Host Console step 9.
function Test-ALFLabSizing($Values, $Sku, [int]$NodeCount = 2) {
    if (-not $PSBoundParameters.ContainsKey('NodeCount') -and $Values -and "$($Values['NodeCount'])" -ne '') {
        $plannedCount = [string]$Values['NodeCount']
        if ($plannedCount -notmatch '^([2-9]|1[0-6])$') {
            $exception = [ArgumentException]::new("Number of Azure Local nodes must be a whole number from 2 to 16, not '$plannedCount'.")
            $exception.Data['Field'] = 'NodeCount'
            throw $exception
        }
        $NodeCount = [int]$plannedCount
    }
    if ($NodeCount -lt 2 -or $NodeCount -gt 16) { throw "The lab needs 2 to 16 Azure Local nodes, not $NodeCount." }
    $crazy = (Get-ALFSizingMode ([string]$Values['SizingMode'])) -eq 'Crazy'
    $numbers = @{}
    #12 is the floor (a node needs 12 vCPUs); 20 is recommended, and 12-19 only warns. Crazy drops every minimum to 1.
    $fields = @(@{Key='HostAvailableVcpus'; Label='Super Host available CPUs (or vCPUS)'; Minimum=12}) + @(Get-ALFGuestSizingFields)
    foreach ($field in $fields) {
        $text = [string]$Values[$field.Key]
        $number = 0
        $minimum = if ($crazy) { 1 } else { $field.Minimum }
        if ($text -notmatch '^[1-9][0-9]*$' -or -not [int]::TryParse($text, [ref]$number) -or $number -lt $minimum) {
            $exception = [ArgumentException]::new("$($field.Label) must be a whole number of at least $minimum.")
            $exception.Data['Field'] = $field.Key
            throw $exception
        }
        $numbers[$field.Key] = $number
    }
    $onPremises = Test-ALFOnPremisesHost $Values
    if ($onPremises) { $Sku = $null }
    if ($Sku -and $Sku.name -cne $Values['HostVMSize']) { throw 'SKU metadata does not match the planned SuperHost size.' }
    $memoryText = if ($Sku) { [string]($Sku.capabilities | Where-Object name -eq 'MemoryGB' | Select-Object -First 1).value } else { '' }
    [decimal]$knownMemory = 0
    #An on-premises Super Host has no SKU RAM to match (the greyed-out Azure size is kept only for switching back)
    if ($onPremises) { $knownMemory = 0 }
    elseif ($memoryText) {
        if (-not [decimal]::TryParse($memoryText, [Globalization.NumberStyles]::Number, [Globalization.CultureInfo]::InvariantCulture, [ref]$knownMemory) -or $knownMemory -le 0) {
            throw 'Azure returned invalid RAM metadata for the selected SKU.'
        }
    }
    elseif (Get-Command Get-ALFKnownHostSize -ErrorAction SilentlyContinue) { $knownMemory = [decimal](Get-ALFKnownHostSize $Values['HostVMSize']).MemoryGB }
    elseif ($Values['HostVMSize'] -ceq 'Standard_D48als_v7') { $knownMemory = 96 }   #ALFHostSizing.ps1 not loaded (host-side VM scripts)
    if (-not $crazy -and $knownMemory -gt 0 -and $numbers.HostMemoryGB -ne $knownMemory) {
        $exception = [ArgumentException]::new("$($Values['HostVMSize']) has $knownMemory GB RAM, not $($numbers.HostMemoryGB). Choose a larger SKU or correct SuperHost RAM; the RAM field cannot resize an Azure SKU.")
        $exception.Data['Field'] = 'HostMemoryGB'
        throw $exception
    }
    foreach ($key in 'DCVcpus','AdminVcpus','NodeVcpus') {
        if ($numbers[$key] -gt $numbers.HostAvailableVcpus) {
            $exception = [ArgumentException]::new("$key cannot exceed the SuperHost's $($numbers.HostAvailableVcpus) available vCPUs. Increase the host CPU setting or lower this guest allocation.")
            $exception.Data['Field'] = $key
            throw $exception
        }
    }
    [long]$guestMemory = [long]$numbers.DCMemoryGB + $numbers.AdminMemoryGB + [long]$NodeCount * $numbers.NodeMemoryGB
    [long]$memoryBudget = [long]$numbers.HostMemoryGB - $numbers.HostMemoryReserveGB
    if ($guestMemory -gt $memoryBudget) {
        $fewer = if ($NodeCount -gt 2) { ', or plan fewer nodes (Planning Console Number of Azure Local nodes, or Host Console step 9)' } else { '' }
        $exception = [ArgumentException]::new("Guests ($NodeCount nodes, DC and admin station) need $guestMemory GB RAM; only $memoryBudget GB is allocatable after the $($numbers.HostMemoryReserveGB)-GB SuperHost reserve. Increase host RAM/choose a matching larger SKU, or reduce guest allocations within their minimums$fewer.")
        $exception.Data['Field'] = 'HostMemoryReserveGB'
        throw $exception
    }
    [long]$guestCpus = [long]$numbers.DCVcpus + $numbers.AdminVcpus + [long]$NodeCount * $numbers.NodeVcpus
    $warning = if ($crazy) {
        "No guardrails (Let's get crazy!!): the lab minimums, recommendations and SKU RAM match are off. Guests must still fit the SuperHost RAM and vCPUs."
    } elseif ($numbers.HostAvailableVcpus -lt 20) {
        "$($numbers.HostAvailableVcpus) SuperHost vCPUs is below the recommended 20 (minimum 12). The lab can run for testing, but expect slower deployment, updates and validation."
    } else { '' }
    if ($guestCpus -gt $numbers.HostAvailableVcpus) {
        $warning += " $guestCpus guest vCPUs share $($numbers.HostAvailableVcpus) SuperHost vCPUs. This lab uses CPU overcommit; concurrent CPU-heavy workloads may compete. Guest allocations do not increase the host's available CPU count."
    }
    #LEARN: Microsoft documents 32 GB RAM per machine as the Azure Local minimum; the lab recommends 36 GB per node VM.
    if (-not $crazy -and $numbers.NodeMemoryGB -lt 36) {
        $belowMicrosoft = if ($numbers.NodeMemoryGB -lt 32) { ' That is also under the 32 GB per machine Microsoft documents as the Azure Local minimum.' } else { '' }
        $warning += " $($numbers.NodeMemoryGB) GB node RAM is below the recommended 36 GB.$belowMicrosoft The lab can be built for testing, but Azure Local deployment and updates may be slow or fail."
    }
    if (-not $crazy -and $knownMemory -eq 0 -and -not $onPremises) { $warning += ' Selected SKU RAM is unverified; the budget uses your declared SuperHost RAM. Actual host capacity is checked before guest creation.' }
    return [pscustomobject]@{
        GuestMemoryGB=$guestMemory; AllocatableMemoryGB=$memoryBudget
        RemainingHostMemoryGB=([long]$numbers.HostMemoryGB - $guestMemory)
        HostReserveGB=$numbers.HostMemoryReserveGB; GuestVcpus=$guestCpus
        HostVcpus=$numbers.HostAvailableVcpus; NodeCount=$NodeCount; Warning=$warning.Trim()
    }
}

function Get-ALFPlannedGuestSizing {
    $values = @{
        HostVMSize='{{HostVMSize}}'; HostAvailableVcpus='{{HostAvailableVcpus}}'; SuperHostType='{{SuperHostType}}'
        HostMemoryGB='{{HostMemoryGB}}'; HostMemoryReserveGB='{{HostMemoryReserveGB}}'
        DCVcpus='{{DCVcpus}}'; DCMemoryGB='{{DCMemoryGB}}'
        AdminVcpus='{{AdminVcpus}}'; AdminMemoryGB='{{AdminMemoryGB}}'
        NodeVcpus='{{NodeVcpus}}'; NodeMemoryGB='{{NodeMemoryGB}}'; NodeCount='{{NodeCount}}'
        SizingMode='{{SizingMode}}'
    }
    if (@($values.Values | Where-Object { $_ -match '\{\{' }).Count) {
        throw 'Guest sizing has unfilled placeholders. Save planning values and roll out the complete release before creating VMs.'
    }
    return $values
}

function Assert-ALFGuestSizingHost($Values, $Budget) {
    $hostInfo = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
    $actualCpus = [int]$hostInfo.NumberOfLogicalProcessors
    $actualMemoryGB = $hostInfo.TotalPhysicalMemory / 1GB
    #Let's get crazy!! drops the 12-vCPU lab minimum; the host must still have the planned vCPUs and RAM.
    $crazy = (Get-ALFSizingMode ([string]$Values.SizingMode)) -eq 'Crazy'
    $minimumCpus = if ($crazy) { 1 } else { 12 }
    if ($actualCpus -lt $minimumCpus -or $actualCpus -lt [int]$Values.HostAvailableVcpus) {
        $limits = if ($crazy) { 'no lab minimum (Let''s get crazy!!)' } else { 'lab minimum 12, recommended 20' }
        throw "This SuperHost exposes $actualCpus vCPUs, fewer than the planned $($Values.HostAvailableVcpus) ($limits). Correct the host sizing before creating guests."
    }
    # Firmware/OS accounting can report slightly less than the installed memory.
    if ([math]::Ceiling($actualMemoryGB) -lt [int]$Values.HostMemoryGB -or $Budget.GuestMemoryGB + $Budget.HostReserveGB -gt $actualMemoryGB) {
        throw "This SuperHost reports $([math]::Round($actualMemoryGB,2)) GB RAM; the plan declares $($Values.HostMemoryGB) GB and requires $($Budget.GuestMemoryGB + $Budget.HostReserveGB) GB including reserve. Correct the plan or use a larger host before creating guests."
    }
    Write-Host "  Sizing plan: $($Budget.GuestMemoryGB) GB guest RAM, $($Budget.RemainingHostMemoryGB) GB left for the host; $($Budget.GuestVcpus) shared guest vCPUs." -ForegroundColor Cyan
    if ($Budget.Warning) { Write-Warning $Budget.Warning -WarningAction Continue }
}
