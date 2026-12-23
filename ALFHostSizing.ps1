# Version: ALF Lab Builder 2.2.09
# SKU capabilities are scoped to the chosen subscription and region.
function Initialize-ALFHostSizingPlan($Plan) {
    $hostRow = $Plan.Values | Where-Object Key -eq 'HostVMName' | Select-Object -First 1
    if (-not $hostRow) { return }
    $rows = @()
    foreach ($row in $Plan.Values) {
        $rows += $row
        if ($row.Key -eq 'HostVMName') {
            foreach ($spec in @(@('HostVMSize', 'Host VM size (SKU)', 'Standard_D48als_v7', '^(Standard_[A-Za-z0-9_]+|Custom \(on-premises\))$'), @('HostAvailableVcpus', 'Available vCPUs (default 20)', '20', '^[1-9][0-9]*$'))) {
                if (-not ($Plan.Values | Where-Object Key -eq $spec[0])) {
                    $rows += [pscustomobject]@{ Key = $spec[0]; Group = $hostRow.Group; Label = $spec[1]; Value = $spec[2]; Description = 'Optional Refresh Azure sizes inspects regional support. Requests up to the known maximum pass locally; missing/unlisted reduced-count support warns without blocking. Base VM price is unchanged; quota is separate.'; Example = $spec[2]; Pattern = $spec[3]; Hint = 'Default D48als_v7 maximum: 48. Requested available vCPUs: 20, subject to Azure-supported counts.'; UsedIn = '00.Workstation-CreateHostVM.ps1, CliCreateHostVM'; DifferentFrom = ''; Type = ''; Command = ''; Private = $false }
                }
            }
        }
    }
    $Plan.Values = $rows
    $sizeRow = $Plan.Values | Where-Object Key -eq 'HostVMSize' | Select-Object -First 1
    $sizeRow.Pattern = '^(Standard_[A-Za-z0-9_]+|Custom \(on-premises\))$'
    $sizeAdded = $false
    $Plan.Values = @(
        foreach ($row in $rows) {
            if (-not $sizeAdded -and $row.Group -eq $sizeRow.Group) {
                $sizeRow
                $sizeAdded = $true
            }
            if ($row.Key -ne 'HostVMSize') { $row }
        }
    )
    #Plans from 2.1.0 and older say the SuperHost needs 20 vCPUs; it now needs 12 (20 recommended).
    $cpuRow = $Plan.Values | Where-Object Key -eq 'HostAvailableVcpus' | Select-Object -First 1
    if ($cpuRow) {
        $replacements = @{
            Label = @('(min 20)', '(min 12, 20 recommended)')
            Description = @('Lab minimum is 20 available vCPUs.', 'Lab minimum is 12 available vCPUs; 20 or more is recommended. 12 to 19 is allowed for testing with a performance warning.')
            Hint = @('Lab minimum is 20 available vCPUs.', 'Lab minimum is 12 available vCPUs; 20 or more is recommended. 12 to 19 is allowed for testing with a performance warning.')
        }
        foreach ($name in $replacements.Keys) {
            if ($cpuRow.PSObject.Properties[$name] -and $cpuRow.$name) {
                $cpuRow.$name = ([string]$cpuRow.$name).Replace($replacements[$name][0], $replacements[$name][1])
            }
        }
    }
    $cli = $Plan.Values | Where-Object Key -eq 'CliCreateHostVM' | Select-Object -First 1
    if ($cli -and $cli.Command -notmatch 'HostVMSize') {
        $cli.Command = $cli.Command.Replace('--size Standard_D48als_v7', '--size "{{HostVMSize}}" --v-cpus-available {{HostAvailableVcpus}}')
    }
    #Plans from 2.1.13 and older create the host in southcentralus whatever the plan's Region; script 00 uses the Region.
    if ($cli -and $cli.Command) {
        $cli.Command = ([string]$cli.Command).Replace('--location southcentralus ', '--location "{{ArcRegion}}" ')
        if ($cli.PSObject.Properties['Description'] -and $cli.Description) {
            $cli.Description = ([string]$cli.Description).Replace('Region is fixed to southcentralus and size/available vCPUs to the section 2 selections.', "Region is the plan's Region (section 5), the same as script 00 and Refresh Azure sizes; size/available vCPUs are the section 2 selections.")
        }
    }
}

#Super Host type, the first row of Planning Console section 2: an Azure VM (created by script 00 or the Azure CLI
#rows) or an existing on-premises Windows Server with Hyper-V. Test-ALFOnPremisesHost (ALFGuestSizing.ps1) reads it.
function Get-ALFSuperHostTypeRow([string]$Group) {
    [pscustomobject]@{
        Key = 'SuperHostType'; Group = $Group; Label = 'Super Host type'; Value = 'AzureVM'
        Description = 'Where the lab VMs run. On-premises Windows Server with Hyper-V: a server you already have; enter the vCPUs and RAM it has for this lab below. The Azure-only rows (Host VM size, resource group, both Azure CLI rows, Azure VM name and administrator account) are greyed out, Azure Prep does not create the host resource group, and script 00 is skipped. Azure VM: script 00 or the Azure CLI rows create the Super Host in Azure with the Host VM size (SKU) and the rows below Super Host RAM. Switching keeps the greyed-out values. The sizing options at the top do not lock this choice, and an on-premises Super Host''s vCPUs, RAM and reserve can always be typed in (Fast Track values don''t overwrite them).'
        Example = 'AzureVM'; Pattern = '^(AzureVM|OnPremises)$'
        Hint = 'Choose On-premises Windows Server with Hyper-V or Azure VM.'
        UsedIn = '00.Workstation-CreateHostVM.ps1, Azure-Prep.ps1, ALFGuestSizing.ps1 (04dc, 04adm, 10)'
        DifferentFrom = ''; Type = ''; Command = ''; Private = $false
    }
}

#Section 2 rows only used to create the Azure VM; greyed out (not applicable) for an on-premises Super Host
function Get-ALFAzureHostKeys { @('HostVMSize', 'HostResourceGroup', 'CliCreateHostRG', 'HostVMName', 'CliCreateHostVM', 'HostAdminName', 'HostAdminPassword') }

#Section 2 order: the type, the size and capacity rows, then the Azure-only rows. Reserve RAM is the last row of section 4.
function Get-ALFSuperHostRowOrder { @('SuperHostType', 'HostVMSize', 'HostAvailableVcpus', 'HostMemoryGB', 'HostResourceGroup', 'CliCreateHostRG', 'HostVMName', 'CliCreateHostVM', 'HostAdminName', 'HostAdminPassword') }

#Super Host row names (2.2.08); plans saved before keep their own until loaded
function Get-ALFSuperHostLabels { @{ HostAvailableVcpus = 'Super Host available CPUs (or vCPUS)'; HostMemoryGB = 'Super Host RAM (GB)'; HostMemoryReserveGB = 'Reserve RAM for Super Host (GB)' } }

#Plans saved before 2.2.08 have no Super Host type row and choose an on-premises host as the size
#"Custom (on-premises)". Add the row (Azure VM, or On-premises for that size, which then gets the default SKU),
#use the 2.2.08 wording, put section 2 in Get-ALFSuperHostRowOrder order and move Reserve RAM to the end of
#section 4 (the lab VMs, just above the sizing chart). Run after Initialize-ALFPlanSections.
function Initialize-ALFSuperHostPlan($Plan) {
    $sizeRow = @($Plan.Values | Where-Object Key -eq 'HostVMSize') | Select-Object -First 1
    if (-not $sizeRow) { return }
    $group = $sizeRow.Group
    $typeRow = @($Plan.Values | Where-Object Key -eq 'SuperHostType') | Select-Object -First 1
    $added = @()
    if (-not $typeRow) {
        $typeRow = Get-ALFSuperHostTypeRow $group
        $added = @($typeRow)
    }
    if ([string]$sizeRow.Value -eq 'Custom (on-premises)') {
        $typeRow.Value = 'OnPremises'
        $sizeRow.Value = 'Standard_D48als_v7'
    }
    $sizeRow.Pattern = '^Standard_[A-Za-z0-9_]+$'
    $sizeText = 'Azure VM size for the Super Host (Azure VM only - greyed out for an on-premises Super Host). Pick a built-in size, or Refresh Azure sizes for the sizes this subscription can use in the plan''s Region. Azure CPU-support metadata remains advisory.'
    foreach ($name in 'Description', 'Hint') {
        if ($sizeRow.PSObject.Properties[$name] -and ([string]$sizeRow.$name).Contains('Custom (on-premises)')) { $sizeRow.$name = $sizeText }
    }
    foreach ($row in @($Plan.Values | Where-Object Group -eq $group)) {
        foreach ($name in 'Description', 'Hint') {
            if ($row.PSObject.Properties[$name] -and $row.$name) {
                $row.$name = ([string]$row.$name).Replace('For Custom (on-premises), ', 'For an on-premises Super Host, ').Replace('Custom (on-premises) uses your manually entered capacity', 'An on-premises Super Host uses your manually entered capacity')
            }
        }
    }
    $labels = Get-ALFSuperHostLabels
    foreach ($row in @($added) + @($Plan.Values)) {
        if ($labels.ContainsKey([string]$row.Key) -and $row.PSObject.Properties['Label']) { $row.Label = $labels[[string]$row.Key] }
    }
    $order = @(Get-ALFSuperHostRowOrder)
    $index = 0
    $section = @(foreach ($row in @($added) + @($Plan.Values)) {
        $index++
        if ($row.Group -eq $group) {
            $rank = [array]::IndexOf($order, [string]$row.Key)
            [pscustomobject]@{ Row = $row; Rank = $(if ($rank -ge 0) { $rank } else { 1000 + $index }) }
        }
    }) | Sort-Object Rank | ForEach-Object { $_.Row }
    $placed = $false
    $Plan.Values = @(foreach ($row in @($Plan.Values)) {
        if ($row.Group -ne $group) { $row; continue }
        if (-not $placed) { $section; $placed = $true }
    })
    #Reserve RAM is the last row of section 4 (the lab VMs), right above the sizing chart
    $reserve = @($Plan.Values | Where-Object Key -eq 'HostMemoryReserveGB') | Select-Object -First 1
    $labVm = @($Plan.Values | Where-Object Key -eq 'NodeMemoryGB') | Select-Object -First 1
    if ($reserve -and $labVm) {
        $reserve.Group = $labVm.Group
        $rest = @($Plan.Values | Where-Object { -not [object]::ReferenceEquals($_, $reserve) })
        $last = -1
        for ($i = 0; $i -lt $rest.Count; $i++) { if ($rest[$i].Group -eq $labVm.Group) { $last = $i } }
        $Plan.Values = @($rest[0..$last]) + @($reserve) + @(if ($last -lt $rest.Count - 1) { $rest[($last + 1)..($rest.Count - 1)] })
    }
}

#Sizes the Planning Console lists and validates without an Azure query: maximum vCPUs and RAM (GiB),
#from the Microsoft Learn size-series pages (December 2026). Every size has no local temp disk,
#Premium SSD, Generation 2 and "Nested Virtualization: Supported". Intel sizes are 16-48 vCPUs and
#96-256 GiB. v6 and newer (and Ebsv5) use NVMe disks; Windows Server 2025 supports NVMe.
#Regional availability, quota and reduced vCPU counts are still checked by Azure at creation.
function Get-ALFKnownHostSizes {
    [ordered]@{
        'Standard_D48als_v7' = @{ Vcpus = 48; MemoryGB = 96 }    #lab default (AMD)
        'Standard_D32s_v4'   = @{ Vcpus = 32; MemoryGB = 128 }
        'Standard_D48s_v4'   = @{ Vcpus = 48; MemoryGB = 192 }
        'Standard_D32s_v5'   = @{ Vcpus = 32; MemoryGB = 128 }
        'Standard_D48s_v5'   = @{ Vcpus = 48; MemoryGB = 192 }
        'Standard_D32s_v6'   = @{ Vcpus = 32; MemoryGB = 128 }
        'Standard_D48s_v6'   = @{ Vcpus = 48; MemoryGB = 192 }
        'Standard_D32s_v7'   = @{ Vcpus = 32; MemoryGB = 128 }
        'Standard_D48s_v7'   = @{ Vcpus = 48; MemoryGB = 192 }
        'Standard_D48ls_v5'  = @{ Vcpus = 48; MemoryGB = 96 }
        'Standard_D48ls_v6'  = @{ Vcpus = 48; MemoryGB = 96 }
        'Standard_D48ls_v7'  = @{ Vcpus = 48; MemoryGB = 96 }
        'Standard_E16s_v4'   = @{ Vcpus = 16; MemoryGB = 128 }
        'Standard_E20s_v4'   = @{ Vcpus = 20; MemoryGB = 160 }
        'Standard_E32s_v4'   = @{ Vcpus = 32; MemoryGB = 256 }
        'Standard_E16s_v5'   = @{ Vcpus = 16; MemoryGB = 128 }
        'Standard_E20s_v5'   = @{ Vcpus = 20; MemoryGB = 160 }
        'Standard_E32s_v5'   = @{ Vcpus = 32; MemoryGB = 256 }
        'Standard_E16s_v6'   = @{ Vcpus = 16; MemoryGB = 128 }
        'Standard_E20s_v6'   = @{ Vcpus = 20; MemoryGB = 160 }
        'Standard_E32s_v6'   = @{ Vcpus = 32; MemoryGB = 256 }
        'Standard_E16s_v7'   = @{ Vcpus = 16; MemoryGB = 128 }
        'Standard_E20s_v7'   = @{ Vcpus = 20; MemoryGB = 160 }
        'Standard_E32s_v7'   = @{ Vcpus = 32; MemoryGB = 256 }
        'Standard_E16bs_v5'  = @{ Vcpus = 16; MemoryGB = 128 }
        'Standard_E32bs_v5'  = @{ Vcpus = 32; MemoryGB = 256 }
        'Standard_E16bs_v6'  = @{ Vcpus = 16; MemoryGB = 128 }
        'Standard_E32bs_v6'  = @{ Vcpus = 32; MemoryGB = 256 }
    }
}

#Exact (case-sensitive) name match, like the Azure metadata checks.
function Get-ALFKnownHostSize([string]$Size) {
    $sizes = Get-ALFKnownHostSizes
    foreach ($name in $sizes.Keys) { if ($name -ceq $Size) { return $sizes[$name] } }
}

#Maximum vCPUs and whole-GB RAM of an Azure size: from refreshed Azure metadata for that size, else the
#built-in list. Nothing for Custom (on-premises) or a size neither source knows.
function Get-ALFHostSizeSpec([string]$Size, $Sku) {
    if (-not $Size -or $Size -eq 'Custom (on-premises)') { return }
    if ($Sku -and $Sku.name -ceq $Size) {
        $vcpus = 0; [decimal]$memory = 0
        $vcpuText = [string]($Sku.capabilities | Where-Object name -eq 'vCPUs' | Select-Object -First 1).value
        $memoryText = [string]($Sku.capabilities | Where-Object name -eq 'MemoryGB' | Select-Object -First 1).value
        if ([int]::TryParse($vcpuText, [ref]$vcpus) -and $vcpus -gt 0 -and
            [decimal]::TryParse($memoryText, [Globalization.NumberStyles]::Number, [Globalization.CultureInfo]::InvariantCulture, [ref]$memory) -and
            $memory -gt 0 -and $memory -eq [decimal]::Truncate($memory)) {
            return @{ Vcpus = $vcpus; MemoryGB = [int]$memory }
        }
    }
    $known = Get-ALFKnownHostSize $Size
    if ($known) { return @{ Vcpus = [int]$known.Vcpus; MemoryGB = [int]$known.MemoryGB } }
}

function Get-ALFHostSizeChoices([string]$SelectedSize, $Skus) {
    $listed = @(@((Get-ALFKnownHostSizes).Keys) + @($Skus | ForEach-Object { $_.name }) |
        Where-Object { $_ -and $_ -cne 'Standard_D48als_v7' } | Sort-Object -Unique)
    @('Standard_D48als_v7', $SelectedSize) + $listed |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and $_ -ne 'Custom (on-premises)' } | Select-Object -Unique
}

function Get-ALFHostSkus([string]$SubscriptionId, [string]$Location) {
    if ($SubscriptionId -notmatch '^[0-9a-fA-F-]{36}$' -or $Location -notmatch '^[a-z0-9]+$') { throw 'Enter a valid subscription ID and Azure region first.' }
    $output = & az vm list-skus --subscription $SubscriptionId --location $Location --resource-type virtualMachines --output json
    if ($LASTEXITCODE -ne 0) { throw 'Azure SKU query failed. Sign in with az login and check subscription access.' }
    $skus = $output -join "`n" | ConvertFrom-Json -ErrorAction Stop
    return @($skus | Where-Object {
        $_.name -match '^Standard_[A-Za-z0-9_]+$' -and
        -not @($_.restrictions | Where-Object type -eq 'Location').Count -and
        @($_.capabilities | Where-Object { $_.name -eq 'NestedVirtualization' -and $_.value -eq 'True' }).Count -and
        @($_.capabilities | Where-Object { $_.name -eq 'PremiumIO' -and $_.value -eq 'True' }).Count -and
        @($_.capabilities | Where-Object { $_.name -eq 'MemoryGB' -and [double]$_.value -ge 96 }).Count -and
        @($_.capabilities | Where-Object { $_.name -eq 'vCPUs' -and [int]$_.value -ge 12 }).Count -and
        @($_.capabilities | Where-Object { $_.name -eq 'MaxResourceVolumeMB' -and [double]$_.value -eq 0 }).Count
    } | Sort-Object name)
}

function Test-ALFHostSizing([string]$Size, [string]$AvailableVcpus, $Sku) {
    if ($Size -notmatch '^(Standard_[A-Za-z0-9_]+|Custom \(on-premises\))$') { throw 'Select a valid Standard VM size or Custom (on-premises).' }
    $count = 0
    if ($AvailableVcpus -notmatch '^[1-9][0-9]*$' -or -not [int]::TryParse($AvailableVcpus, [ref]$count)) {
        throw 'Available vCPUs must be a positive whole number.'
    }
    # Custom capacity is declared by the student, not constrained by an Azure SKU.
    if ($Size -eq 'Custom (on-premises)') { return $count }
    if ($Sku -and $Sku.name -cne $Size) { throw 'SKU metadata does not match the selected VM size.' }
    $maximum = 0
    if ($Sku) {
        $maximumText = [string]($Sku.capabilities | Where-Object name -eq 'vCPUs' | Select-Object -First 1).value
        if ($maximumText -and (-not [int]::TryParse($maximumText, [ref]$maximum) -or $maximum -le 0)) {
            throw 'Azure returned an invalid maximum vCPU count for this SKU.'
        }
    }
    # Only sizes in Get-ALFKnownHostSizes (documented on Microsoft Learn) have an offline maximum; do not guess others.
    if ($maximum -eq 0) {
        $known = Get-ALFKnownHostSize $Size
        if ($known) { $maximum = [int]$known.Vcpus }
    }
    if ($maximum -le 0) { throw 'Maximum vCPUs unknown for this size. Refresh Azure sizes to read its maximum.' }
    if ($count -gt $maximum) { throw "Available vCPUs cannot exceed this SKU's maximum ($maximum)." }
    return $maximum
}

function Get-ALFHostSizingWarning([string]$Size, [string]$AvailableVcpus, $Sku) {
    $maximum = Test-ALFHostSizing $Size $AvailableVcpus $Sku
    if ($Size -eq 'Custom (on-premises)') { return '' }
    if (-not $Sku -or -not ($Sku.capabilities | Where-Object name -eq 'vCPUs' | Select-Object -First 1).value) {
        return "Using the documented $maximum-vCPU maximum for $Size. Regional availability and reduced-core support are unverified; Azure will validate the $AvailableVcpus-vCPU request during creation."
    }
    if ([int]$AvailableVcpus -lt $maximum) {
        $allowedText = [string]($Sku.capabilities | Where-Object name -eq 'vCPUsConstraintsAllowed' | Select-Object -First 1).value
        if ([string]::IsNullOrWhiteSpace($allowedText)) {
            return "Azure metadata does not provide supported reduced counts for $Size. The $AvailableVcpus-vCPU request is allowed locally; Azure will validate it during creation."
        }
        $allowed = @([regex]::Matches($allowedText, '\d+') | ForEach-Object { $_.Value })
        if ($AvailableVcpus -notin $allowed) {
            return "Azure metadata does not explicitly list $AvailableVcpus for $Size (reported: $allowedText). The request is allowed locally but Azure may reject it during creation."
        }
    }
    return ''
}
