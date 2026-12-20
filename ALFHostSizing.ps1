# Version: ALF Lab Builder 2.2.03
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
    @('Standard_D48als_v7', 'Custom (on-premises)', $SelectedSize) + $listed |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique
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
