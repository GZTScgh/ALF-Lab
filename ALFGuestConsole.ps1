# Version: ALF Lab Builder 2.2.15
# Shared DC/admin/node console. Completion is detected from this guest.
param([Parameter(Mandatory = $true)][ValidateSet('DC', 'Admin', 'Node')][string]$Role)

$ALFVersion = '2.2.15'
$Here = $PSScriptRoot
#Lab names shown on the cards - the admin station name and domain are filled in by the Planning Console's "Roll out scripts"
$DCName = 'ContosoDC1'
$AdminStationName = '{{AdminStationName}}'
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
                    Text="$bullet Install management tools (Hyper-V, Failover Cluster, AD, DNS, Group Policy)" }
                #The note after step 2 checks the domain on each refresh (yellow = not found yet, grey = found). It never blocks a step.
                [pscustomobject]@{ Id='Network'; Script='08adm.Admin-Configure.ps1'; Part='Network'; Needs=@('Tools')
                    Title='Configure Admin Station networking'
                    Text="$bullet Set static IP address, gateway, DNS"
                    NoteAfter="Wait until $DCName has been configured with AD and DNS before continuing."; NoteCheck='Domain' }
                [pscustomobject]@{ Id='Identity'; Script='08adm.Admin-Configure.ps1'; Part='Identity'; Needs=@('Network')
                    Title="Configure Admin Station identity - $AdminStationName"
                    Text="$bullet Change the computer name`n$bullet Join the domain: $DomainName`n$bullet Restart" }
                #Optional: shown as step 5, after the Windows Admin Center card (CardBefore); not counted in "x of y steps done"
                [pscustomobject]@{ Id='AzureCli'; Script='08adm.Admin-InstallAzureCli.ps1'; Needs=@('Network'); Optional=$true; CardBefore='Wac'
                    Title='Azure CLI'
                    Text='Azure CLI can optionally be used on an Admin station for issuing commands to Azure portal.' }
            )
        }
        'Node' {
            $bullet = [char]0x2022
            @(
                [pscustomobject]@{ Id='Configure'; Script='12.Node-Configure.ps1'; Needs=@(); Title='Configure this node'
                    Text="$bullet Apply network settings`n$bullet Create the 2nd local administrator account / set the password`n$bullet Confirm data disks are initialized and ready for S2D pool. Caution!"; Destructive=$true }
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
    #Microsoft Evaluation Center, "Download Windows Server 2025 ISO 64-bit (en-US)" - the same page as Host Console step 2's VHDX
    ServerIso     = 'https://go.microsoft.com/fwlink/?linkid=2345730&clcid=0x409&culture=en-us&country=us'
    ServerIsoPage = 'https://www.microsoft.com/en-us/evalcenter/download-windows-server-2025'
    #"Download Windows Server 2025 VHD 64-bit (en-US)" - the same link as Host Console step 2 ($ServerVhdUrl in 01)
    ServerVhd     = 'https://go.microsoft.com/fwlink/?linkid=2345826&clcid=0x409&culture=en-us&country=us'
    #Older versions (step 9), en-US, from the Evaluation Center pages download-windows-server-2022, -2019 and -2016
    Server2022Iso = 'https://go.microsoft.com/fwlink/p/?LinkID=2195280&clcid=0x409&culture=en-us&country=US'
    Server2022Vhd = 'https://go.microsoft.com/fwlink/p/?linkid=2195166&clcid=0x409&culture=en-us&country=us'
    Server2019Iso = 'https://go.microsoft.com/fwlink/p/?LinkID=2195167&clcid=0x409&culture=en-us&country=US'
    Server2019Vhd = 'https://go.microsoft.com/fwlink/p/?linkid=2195334&clcid=0x409&culture=en-us&country=us'
    Server2016Iso = 'https://go.microsoft.com/fwlink/p/?LinkID=2195174&clcid=0x409&culture=en-us&country=US'
}
function Open-GuestLink([string]$Name, [string]$Url) {
    try {
        Start-Process $Url -ErrorAction Stop
        Write-GuestLog "Opened $Name in the browser: $Url"
    }
    catch { Write-GuestLog "Could not open $Name ($($_.Exception.Message)). Copy this link into a browser: $Url" }
}

#========== ADMIN STEP 4: WINDOWS ADMIN CENTER INSTALLER (BITS) ==========
#LEARN: BITS (Background Intelligent Transfer Service) is Windows' built-in download engine. It resumes
#       after network drops and keeps going if this console is closed - open it again to see the progress.
#       The file downloads as <name>.download and is renamed when it is complete, so a half-finished file
#       is never mistaken for the installer.
$WacJobName  = 'ALF: Windows Admin Center installer'
$WacMinBytes = 50MB   #anything smaller is an error page, not the installer
$script:WacDownload = $null   #the running download: JobId, Temp, Dest, Started, Bytes, Total, State
$script:WacError = ''         #why the last download failed
$script:WacCard = $null

#Microsoft's file name for a download link (WindowsAdminCenter2611.exe for 2611), read from its redirects
function Resolve-GuestDownloadName([string]$Url, [string]$Fallback, [string[]]$Extensions = @('exe', 'msi')) {
    try {
        for ($hop = 0; $hop -lt 6; $hop++) {
            $request = [Net.HttpWebRequest]::Create($Url)
            $request.Method = 'HEAD'; $request.AllowAutoRedirect = $false; $request.Timeout = 15000
            try { $response = $request.GetResponse() } catch [Net.WebException] { $response = $_.Exception.Response; if (-not $response) { throw } }
            try {
                $next = $response.Headers['Location']
                $disposition = "$($response.Headers['Content-Disposition'])"
            }
            finally { $response.Close() }
            if (-not $next) {
                if ($disposition -match 'filename="?([^";]+)"?') { $Url = $Matches[1] }
                break
            }
            $Url = [Uri]::new([Uri]$Url, $next).AbsoluteUri
        }
        $leaf = [IO.Path]::GetFileName(([Uri]::new($Url, [UriKind]::RelativeOrAbsolute)).OriginalString.Split('?')[0])
        if ($leaf -match ('^[\w.\-]+\.(' + ($Extensions -join '|') + ')$')) { return $leaf }
    }
    catch { }
    return $Fallback
}
function Start-GuestWacDownload {
    $folder = Get-ALFDownloadsFolder
    $existing = Get-ALFGuestWacInstaller $folder $WacMinBytes
    if ($existing -and [Windows.MessageBox]::Show($window, "$($existing.FullName) is already there.`n`nDownload the installer again?", 'Windows Admin Center', 'YesNo', 'Question') -ne 'Yes') { return }
    if (-not (Get-Command Start-BitsTransfer -ErrorAction SilentlyContinue)) {
        Write-GuestLog "BITS is not available here. Download the installer in the browser instead: $($AdminLinks.WacDownload)"
        return
    }
    $name = Resolve-GuestDownloadName $AdminLinks.WacDownload 'WindowsAdminCenter.exe'
    $dest = Join-Path $folder $name
    $temp = "$dest.download"
    try {
        New-Item -ItemType Directory -Path $folder -Force -ErrorAction Stop | Out-Null
        Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
        $job = Start-BitsTransfer -Source $AdminLinks.WacDownload -Destination $temp -Asynchronous -Priority Foreground -DisplayName $WacJobName -ErrorAction Stop
    }
    catch {
        $script:WacError = "BITS could not start: $($_.Exception.Message)"
        Write-GuestLog "$script:WacError Download the installer in the browser instead: $($AdminLinks.WacDownload)"
        return
    }
    $script:WacError = ''
    $script:WacDownload = @{ JobId = $job.JobId; Temp = $temp; Dest = $dest; Started = Get-Date; Bytes = [int64]0; Total = [int64]0; State = 'Connecting' }
    Write-GuestLog "Downloading the Windows Admin Center installer with BITS to $dest"
}
function Stop-GuestWacDownload([string]$Reason) {
    $dl = $script:WacDownload
    if (-not $dl) { return }
    if (Get-Command Get-BitsTransfer -ErrorAction SilentlyContinue) { Get-BitsTransfer -JobId $dl.JobId -ErrorAction SilentlyContinue | Remove-BitsTransfer -ErrorAction SilentlyContinue }
    Remove-Item -LiteralPath $dl.Temp -Force -ErrorAction SilentlyContinue
    $script:WacDownload = $null
    Write-GuestLog "Windows Admin Center installer: $Reason"
}
#Checks the finished file and gives it its real name
function Complete-GuestWacDownload {
    $dl = $script:WacDownload
    $script:WacDownload = $null
    $bytes = (Get-Item -LiteralPath $dl.Temp -ErrorAction SilentlyContinue).Length
    if ($bytes -lt $WacMinBytes) {
        Remove-Item -LiteralPath $dl.Temp -Force -ErrorAction SilentlyContinue
        $script:WacError = "The download is only $([math]::Round($bytes / 1MB, 1)) MB, so it is a web page, not the installer."
        Write-GuestLog "Windows Admin Center installer: $script:WacError Download it in the browser instead: $($AdminLinks.WacDownload)"
        return
    }
    Move-Item -LiteralPath $dl.Temp -Destination $dl.Dest -Force
    $script:WacError = ''
    Write-GuestLog ("Windows Admin Center installer downloaded ({0:N0} MB in {1:N1} min): {2}" -f ($bytes / 1MB), ((Get-Date) - $dl.Started).TotalMinutes, $dl.Dest)
}
#Follows the BITS job: finishes it when transferred, reports errors, keeps the progress for the card
function Update-GuestWacDownload {
    $dl = $script:WacDownload
    if (-not $dl) { return }
    $job = Get-BitsTransfer -JobId $dl.JobId -ErrorAction SilentlyContinue
    if (-not $job) {
        $script:WacDownload = $null
        $script:WacError = 'The BITS download disappeared - start it again.'
        Write-GuestLog "Windows Admin Center installer: $script:WacError"
        return
    }
    $state = "$($job.JobState)"
    if ($state -eq 'Transferred') { Complete-BitsTransfer -BitsJob $job; Complete-GuestWacDownload; return }
    if ($state -eq 'Error') {
        $why = "$($job.ErrorDescription)".Trim()
        Remove-BitsTransfer -BitsJob $job -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $dl.Temp -Force -ErrorAction SilentlyContinue
        $script:WacDownload = $null
        $script:WacError = "BITS stopped: $why"
        Write-GuestLog "Windows Admin Center installer: $script:WacError Try again, or download it in the browser: $($AdminLinks.WacDownload)"
        return
    }
    if ($state -eq 'Suspended') { Resume-BitsTransfer -BitsJob $job -Asynchronous | Out-Null }
    $dl.State = $state
    $dl.Bytes = [int64]$job.BytesTransferred
    $dl.Total = if ($job.BytesTotal -ne [uint64]::MaxValue) { [int64]$job.BytesTotal } else { [int64]0 }
}
#A BITS download keeps going when the console is closed - pick it up again when it opens
function Resume-GuestWacDownload {
    if (-not (Get-Command Get-BitsTransfer -ErrorAction SilentlyContinue)) { return }
    $job = Get-BitsTransfer -ErrorAction SilentlyContinue | Where-Object DisplayName -eq $WacJobName | Select-Object -First 1
    if (-not $job) { return }
    $temp = "$(@($job.FileList)[0].LocalName)"
    if ($temp -notlike '*.download') { return }
    $script:WacDownload = @{ JobId = $job.JobId; Temp = $temp; Dest = $temp.Substring(0, $temp.Length - '.download'.Length); Started = $job.CreationTime; Bytes = [int64]0; Total = [int64]0; State = "$($job.JobState)" }
    Write-GuestLog 'Picked up the Windows Admin Center installer download that was already running.'
}
function Get-GuestWacCheck {
    $dl = $script:WacDownload
    if ($dl) {
        if ($dl.Total -gt 0) {
            return New-ALFGuestCheck 'Running' ("{0:N0} % ({1:N0} of {2:N0} MB)" -f (100.0 * $dl.Bytes / $dl.Total), ($dl.Bytes / 1MB), ($dl.Total / 1MB))
        }
        $detail = if ($dl.State -eq 'TransientError') { 'Network problem - BITS is retrying.' } else { 'Connecting...' }
        return New-ALFGuestCheck 'Running' $detail
    }
    $installer = Get-ALFGuestWacInstaller (Get-ALFDownloadsFolder) $WacMinBytes
    if ($installer) { return New-ALFGuestCheck 'Done' ("{0} ({1:N0} MB) in Downloads" -f $installer.Name, ($installer.Length / 1MB)) }
    if ($script:WacError) { return New-ALFGuestCheck 'Failed' $script:WacError }
    return New-ALFGuestCheck 'NotDone' 'Not downloaded (optional).'
}
#Paints card 4: status on the right, progress bar and button text; refreshes every second while downloading
function Update-GuestWacCard {
    if (-not $script:WacCard) { return }
    Update-GuestWacDownload
    $check = Get-GuestWacCheck
    Set-GuestCardState $script:WacCard $check
    $card = $script:WacCard
    if ($check.State -eq 'Running') { $card.status.Text = 'Downloading' }
    if ($script:WacDownload) {
        $card.download.Content = 'Stop download'
        $card.progress.Visibility = 'Visible'
        $card.progress.IsIndeterminate = $script:WacDownload.Total -le 0
        if ($script:WacDownload.Total -gt 0) { $card.progress.Value = 100.0 * $script:WacDownload.Bytes / $script:WacDownload.Total }
        if ($script:WacTimer -and -not $script:WacTimer.IsEnabled) { $script:WacTimer.Start() }
    }
    else {
        $card.download.Content = 'Download Windows Admin Center'
        $card.progress.Visibility = 'Collapsed'
        if ($script:WacTimer) { $script:WacTimer.Stop() }
    }
    if ($card.folder) { $card.folder.Visibility = if ($check.State -eq 'Done') { 'Visible' } else { 'Collapsed' } }
}
#Shown once the installer is in Downloads: File Explorer opens there with the installer selected
function Open-GuestWacFolder {
    $folder = Get-ALFDownloadsFolder
    $installer = Get-ALFGuestWacInstaller $folder $WacMinBytes
    try {
        if ($installer) { Start-Process explorer.exe -ArgumentList "/select,`"$($installer.FullName)`"" -ErrorAction Stop }
        else { Start-Process explorer.exe -ArgumentList "`"$folder`"" -ErrorAction Stop }
        Write-GuestLog "Opened the Downloads folder: $($folder)"
    }
    catch { Write-GuestLog "Could not open the Downloads folder $($folder): $($_.Exception.Message)" }
}
function Invoke-GuestWacButton {
    if ($script:WacDownload) {
        if ([Windows.MessageBox]::Show($window, 'Stop downloading the Windows Admin Center installer?', 'Windows Admin Center', 'YesNo', 'Question') -eq 'Yes') { Stop-GuestWacDownload 'download cancelled.' }
    }
    else { Start-GuestWacDownload }
    Update-GuestWacCard
}

#========== ADMIN STEPS 7, 8 AND 9: WINDOWS SERVER EVALUATION ISOS AND VIRTUAL DISKS (BITS) ==========
#Like Host Console step 2: each image downloads with BITS under Microsoft's file name. BITS keeps going if
#this console is closed; the file is <name>.download until it is complete.
#Step 7 saves the 2025 install ISO in C:\ISOimages. Step 8 checks for the 2025 VHDX in C:\VHDimages - Host Console
#step 8 copies it there when its box is ticked - downloads it if it isn't there, and shares the folder so it can be
#used to define an Azure Local VM image by hand. Step 9 downloads older versions into the same two folders.
#LEARN: The functions below take one of these tables, so all the cards work the same way. Download holds the
#       running download (JobId, Temp, Dest, Started, Bytes, Total, State, LastTime, LastBytes, Speed).
#       Fallback is the published file name, shown in the card's text until the folder has an image.
#       Patterns tell the versions apart in a shared folder (the 2022 ISO's name has no build number).
#       Windows Server 2022 and 2019 come as .vhd, the older virtual disk format; 2025 comes as .vhdx.
$GuestImages = [ordered]@{
    Iso = @{ Name = 'Windows Server 2025 evaluation ISO'; Label = 'Server 2025 ISO'; Kind = 'ISO'; Folder = 'C:\ISOimages'; Extension = 'iso'; Patterns = @('26100*'); HasShare = $false
             Url = $AdminLinks.ServerIso; Fallback = '26100.32230.260111-0550.lt_release_svc_refresh_SERVER_EVAL_x64FRE_en-us.iso'
             MinBytes = 5GB; FreeBytes = 9GB    #about 7.6 GB; anything smaller is an error page or an unfinished file
             JobName = 'ALF: Windows Server 2025 evaluation ISO'; Download = $null; Error = ''; Card = $null; Timer = $null }
    Vhd = @{ Name = 'Windows Server 2025 evaluation VHDX'; Label = 'Server 2025 VHDX'; Kind = 'VHDX'; Folder = 'C:\VHDimages'; Extension = 'vhdx'; Patterns = @('26100*'); HasShare = $true
             Url = $AdminLinks.ServerVhd; Fallback = '26100.1742.amd64fre.ge_release_svc_refresh.240906-0331_server_serverdatacentereval_en-us.vhdx'
             MinBytes = 5GB; FreeBytes = 13GB   #about 10.8 GB
             JobName = 'ALF: Windows Server 2025 evaluation VHDX'; Download = $null; Error = ''; Card = $null; Timer = $null }
}
#Step 9's images, one row per version (Row = the version shown on the card). Sizes: 2022 ISO 4.7 GB, VHD 9.5 GB;
#2019 ISO 5.3 GB, VHD 8.3 GB; 2016 ISO 6.5 GB (Microsoft publishes no virtual disk for 2016).
$PreviousImages = [ordered]@{
    Iso2022 = @{ Name = 'Windows Server 2022 evaluation ISO'; Label = 'Server 2022 ISO'; Row = '2022'; Kind = 'ISO'; Folder = 'C:\ISOimages'; Extension = 'iso'; Patterns = @('20348*', 'SERVER_EVAL_x64FRE_en-us.iso')
                 Url = $AdminLinks.Server2022Iso; Fallback = 'SERVER_EVAL_x64FRE_en-us.iso'; MinBytes = 3GB; FreeBytes = 6GB
                 JobName = 'ALF: Windows Server 2022 evaluation ISO'; Download = $null; Error = ''; Card = $null; Timer = $null }
    Vhd2022 = @{ Name = 'Windows Server 2022 evaluation VHD'; Label = 'Server 2022 VHD'; Row = '2022'; Kind = 'VHD'; Folder = 'C:\VHDimages'; Extension = 'vhd'; Patterns = @('20348*')
                 Url = $AdminLinks.Server2022Vhd; Fallback = '20348.169.amd64fre.fe_release_svc_refresh.210806-2348_server_serverdatacentereval_en-us.vhd'; MinBytes = 5GB; FreeBytes = 11GB
                 JobName = 'ALF: Windows Server 2022 evaluation VHD'; Download = $null; Error = ''; Card = $null; Timer = $null }
    Iso2019 = @{ Name = 'Windows Server 2019 evaluation ISO'; Label = 'Server 2019 ISO'; Row = '2019'; Kind = 'ISO'; Folder = 'C:\ISOimages'; Extension = 'iso'; Patterns = @('17763*')
                 Url = $AdminLinks.Server2019Iso; Fallback = '17763.3650.221105-1748.rs5_release_svc_refresh_SERVER_EVAL_x64FRE_en-us.iso'; MinBytes = 3GB; FreeBytes = 7GB
                 JobName = 'ALF: Windows Server 2019 evaluation ISO'; Download = $null; Error = ''; Card = $null; Timer = $null }
    Vhd2019 = @{ Name = 'Windows Server 2019 evaluation VHD'; Label = 'Server 2019 VHD'; Row = '2019'; Kind = 'VHD'; Folder = 'C:\VHDimages'; Extension = 'vhd'; Patterns = @('17763*')
                 Url = $AdminLinks.Server2019Vhd; Fallback = '17763.737.amd64fre.rs5_release_svc_refresh.190906-2324_server_serverdatacentereval_en-us_1.vhd'; MinBytes = 5GB; FreeBytes = 10GB
                 JobName = 'ALF: Windows Server 2019 evaluation VHD'; Download = $null; Error = ''; Card = $null; Timer = $null }
    Iso2016 = @{ Name = 'Windows Server 2016 evaluation ISO'; Label = 'Server 2016 ISO'; Row = '2016'; Kind = 'ISO'; Folder = 'C:\ISOimages'; Extension = 'iso'; Patterns = @('14393*', 'Windows_Server_2016*')
                 Url = $AdminLinks.Server2016Iso; Fallback = 'Windows_Server_2016_Datacenter_EVAL_en-us_14393_refresh.ISO'; MinBytes = 3GB; FreeBytes = 8GB
                 JobName = 'ALF: Windows Server 2016 evaluation ISO'; Download = $null; Error = ''; Card = $null; Timer = $null }
}
$script:PreviousCard = $null
$script:PreviousTimer = $null
$VhdShareName = 'VHDimages'
$script:VhdShareError = ''

function Format-GuestDuration([double]$Seconds) {
    if ($Seconds -lt 90) { return "$([math]::Max(1, [math]::Round($Seconds))) s" }
    if ($Seconds -lt 5400) { return "$([math]::Round($Seconds / 60)) min" }
    return "{0:N1} h" -f ($Seconds / 3600)
}
function Start-GuestImageDownload($Image) {
    $what = $Image.Name
    $existing = Get-ALFGuestImageFile $Image.Folder $Image.Extension $Image.MinBytes $Image.Patterns
    if ($existing -and [Windows.MessageBox]::Show($window, "$($existing.FullName) is already there.`n`nDownload the $what again?", $what, 'YesNo', 'Question') -ne 'Yes') { return }
    if (-not (Get-Command Start-BitsTransfer -ErrorAction SilentlyContinue)) {
        $Image.Error = 'BITS is not available here.'
        Write-GuestLog "${what}: $($Image.Error) Use 'Open page' to download it in the browser and save it in $($Image.Folder)."
        return
    }
    try {
        $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($Image.Folder))
        if ($drive.IsReady -and $drive.AvailableFreeSpace -lt $Image.FreeBytes) {
            $Image.Error = "Only $([math]::Round($drive.AvailableFreeSpace / 1GB, 1)) GB free on $($drive.Name); the $($Image.Kind) needs about $([math]::Round($Image.FreeBytes / 1GB)) GB."
            Write-GuestLog "${what}: $($Image.Error) Free up space and try again."
            return
        }
    }
    catch { }
    $name = Resolve-GuestDownloadName $Image.Url $Image.Fallback @($Image.Extension)
    $dest = Join-Path $Image.Folder $name
    $temp = "$dest.download"
    try {
        New-Item -ItemType Directory -Path $Image.Folder -Force -ErrorAction Stop | Out-Null
        Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
        $job = Start-BitsTransfer -Source $Image.Url -Destination $temp -Asynchronous -Priority Foreground -DisplayName $Image.JobName -ErrorAction Stop
    }
    catch {
        $Image.Error = "BITS could not start: $($_.Exception.Message)"
        Write-GuestLog "${what}: $($Image.Error) Use 'Open page' to download it in the browser."
        return
    }
    $Image.Error = ''
    $Image.Download = @{ JobId = $job.JobId; Temp = $temp; Dest = $dest; Started = Get-Date; Bytes = [int64]0; Total = [int64]0; State = 'Connecting'; LastTime = $null; LastBytes = [int64]0; Speed = 0.0 }
    Write-GuestLog "Downloading the $what with BITS to $dest"
}
function Stop-GuestImageDownload($Image, [string]$Reason) {
    $dl = $Image.Download
    if (-not $dl) { return }
    if (Get-Command Get-BitsTransfer -ErrorAction SilentlyContinue) { Get-BitsTransfer -JobId $dl.JobId -ErrorAction SilentlyContinue | Remove-BitsTransfer -ErrorAction SilentlyContinue }
    Remove-Item -LiteralPath $dl.Temp -Force -ErrorAction SilentlyContinue
    $Image.Download = $null
    Write-GuestLog "$($Image.Name): $Reason"
}
#Checks the finished file and gives it its real name
function Complete-GuestImageDownload($Image) {
    $dl = $Image.Download
    $Image.Download = $null
    $bytes = (Get-Item -LiteralPath $dl.Temp -ErrorAction SilentlyContinue).Length
    if ($bytes -lt $Image.MinBytes) {
        Remove-Item -LiteralPath $dl.Temp -Force -ErrorAction SilentlyContinue
        $Image.Error = "The download is only $([math]::Round($bytes / 1MB, 1)) MB, so it is a web page, not the $($Image.Kind)."
        Write-GuestLog "$($Image.Name): $($Image.Error) The link is probably out of date - use 'Open page' to download it in the browser and save it in $($Image.Folder)."
        return
    }
    Move-Item -LiteralPath $dl.Temp -Destination $dl.Dest -Force
    $Image.Error = ''
    Write-GuestLog ("{0} downloaded ({1:N2} GB in {2:N1} min): {3}" -f $Image.Name, ($bytes / 1GB), ((Get-Date) - $dl.Started).TotalMinutes, $dl.Dest)
}
#Follows the BITS job: finishes it when transferred, reports errors, keeps the progress and speed for the card
function Update-GuestImageDownload($Image) {
    $dl = $Image.Download
    if (-not $dl) { return }
    $job = Get-BitsTransfer -JobId $dl.JobId -ErrorAction SilentlyContinue
    if (-not $job) {
        $Image.Download = $null
        $Image.Error = 'The BITS download disappeared - start it again.'
        Write-GuestLog "$($Image.Name): $($Image.Error)"
        return
    }
    $state = "$($job.JobState)"
    if ($state -eq 'Transferred') { Complete-BitsTransfer -BitsJob $job; Complete-GuestImageDownload $Image; return }
    if ($state -eq 'Error') {
        $why = "$($job.ErrorDescription)".Trim()
        Remove-BitsTransfer -BitsJob $job -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $dl.Temp -Force -ErrorAction SilentlyContinue
        $Image.Download = $null
        $Image.Error = "BITS stopped: $why"
        Write-GuestLog "$($Image.Name): $($Image.Error) Try again, or use 'Open page' to download it in the browser."
        return
    }
    if ($state -eq 'Suspended') { Resume-BitsTransfer -BitsJob $job -Asynchronous | Out-Null }
    $dl.State = $state
    $dl.Bytes = [int64]$job.BytesTransferred
    $dl.Total = if ($job.BytesTotal -ne [uint64]::MaxValue) { [int64]$job.BytesTotal } else { [int64]0 }
    #Speed (smoothed), as in Host Console step 2
    $now = Get-Date
    if ($dl.LastTime) {
        $secs = ($now - $dl.LastTime).TotalSeconds
        if ($secs -gt 0 -and $dl.Bytes -ge $dl.LastBytes) {
            $instant = ($dl.Bytes - $dl.LastBytes) / $secs
            $dl.Speed = if ($dl.Speed -gt 0) { 0.7 * $dl.Speed + 0.3 * $instant } else { $instant }
        }
    }
    $dl.LastTime = $now; $dl.LastBytes = $dl.Bytes
}
#A BITS download keeps going when the console is closed - pick it up again when it opens
function Resume-GuestImageDownload($Image) {
    if (-not (Get-Command Get-BitsTransfer -ErrorAction SilentlyContinue)) { return }
    $job = Get-BitsTransfer -ErrorAction SilentlyContinue | Where-Object DisplayName -eq $Image.JobName | Select-Object -First 1
    if (-not $job) { return }
    $temp = "$(@($job.FileList)[0].LocalName)"
    if ($temp -notlike '*.download') { return }
    $Image.Download = @{ JobId = $job.JobId; Temp = $temp; Dest = $temp.Substring(0, $temp.Length - '.download'.Length); Started = $job.CreationTime; Bytes = [int64]0; Total = [int64]0; State = "$($job.JobState)"; LastTime = $null; LastBytes = [int64]0; Speed = 0.0 }
    Write-GuestLog "Picked up the $($Image.Name) download that was already running."
}
#Progress line under the bar, worded like Host Console step 2: 3.10 GB of 7.59 GB - about 4 min left - 18 MB/s
function Get-GuestImageProgressText($Download) {
    if ($Download.State -eq 'TransientError') { return 'Network problem - BITS is retrying.' }
    if ($Download.Total -le 0) { return 'Connecting...' }
    $text = "{0:N2} GB of {1:N2} GB" -f ($Download.Bytes / 1GB), ($Download.Total / 1GB)
    if ($Download.Speed -gt 0) {
        $text += "   -   about $(Format-GuestDuration (($Download.Total - $Download.Bytes) / $Download.Speed)) left"
        $text += "   -   {0:N0} MB/s" -f ($Download.Speed / 1MB)
    }
    return $text
}
#One image's state and status word: Running "downloading n %", Done "created", Failed "failed - see the log" or
#NotDone "missing". Also keeps the file found in $Image.File.
function Get-GuestImageFileState($Image) {
    $dl = $Image.Download
    $Image.File = if ($dl) { $null } else { Get-ALFGuestImageFile $Image.Folder $Image.Extension $Image.MinBytes $Image.Patterns }
    if ($dl) { return @{ State = 'Running'; Word = $(if ($dl.Total -gt 0) { "downloading {0:N0} %" -f (100.0 * $dl.Bytes / $dl.Total) } else { 'downloading' }) } }
    if ($Image.File) { return @{ State = 'Done'; Word = 'created' } }
    if ($Image.Error) { return @{ State = 'Failed'; Word = 'failed - see the log' } }
    return @{ State = 'NotDone'; Word = 'missing' }
}
#Status lines for card 7 or 8, the same on both: "Folder C:\ISOimages: created", "Server 2025 ISO: missing", and on
#card 8 "Share \\<admin station>\VHDimages: created". The file name is shown in the card's text, not here (it is long).
#On card 8 also keeps the share in $Image.Share.
function Get-GuestImageCheck($Image) {
    $fileState = Get-GuestImageFileState $Image
    $state = $fileState.State
    $folderWord = if (Test-Path -LiteralPath $Image.Folder -PathType Container) { 'created' } else { 'missing' }
    $lines = @("Folder $($Image.Folder): $folderWord", "$($Image.Label): $($fileState.Word)")
    if ($Image.HasShare) {
        $Image.Share = Get-GuestVhdShare
        $shareWord = if ($script:VhdShareError) { 'failed - see the log' } else { $Image.Share.Text }
        $lines += "Share $($Image.Share.Unc): $shareWord"
        if ($state -ne 'Running') {
            if ($script:VhdShareError) { $state = 'Failed' }
            elseif ($state -ne 'Failed' -and $Image.Share.State -in 'Access', 'Conflict') { $state = 'Attention' }
            elseif ($state -eq 'Done' -and $Image.Share.State -ne 'Ready') { $state = 'NotDone' }
        }
    }
    return New-ALFGuestCheck $state ($lines -join "`n")
}
#The file name shown in the card's text: the image in the folder, the one downloading, or the published name
function Get-GuestImageFileName($Image) {
    if ($Image.Download) { return Split-Path $Image.Download.Dest -Leaf }
    if ($Image.File) { return $Image.File.Name }
    return $Image.Fallback
}
function Open-GuestImageFolder($Image) {
    if (Test-Path -LiteralPath $Image.Folder -PathType Container) { Start-Process explorer.exe -ArgumentList "`"$($Image.Folder)`""; return }
    Write-GuestLog "$($Image.Folder) doesn't exist yet - Download creates it$(if ($Image.HasShare) { ', and so does Create C:\VHDimages share' })."
}

#Step 8's share of C:\VHDimages: Authenticated Users may read, Administrators have full control.
#LEARN: The accounts are found by their well-known SIDs, so the names are right on any Windows language.
#       Creating a share also opens SMB in Windows Firewall (the "File and Printer Sharing (Restrictive)" rules).
function Get-GuestAccountName([string]$Sid) {
    try { return ([Security.Principal.SecurityIdentifier]$Sid).Translate([Security.Principal.NTAccount]).Value } catch { return $Sid }
}
#State: Ready, Missing (no share), Access (share without the planned access - Missing lists it), Conflict (the name shares
#another folder, in Path) or Unavailable (no SMB cmdlets). Text is the short word for the status line.
function Get-GuestVhdShare {
    $folder = $GuestImages.Vhd.Folder
    $unc = "\\$env:COMPUTERNAME\$VhdShareName"
    $readers = Get-GuestAccountName 'S-1-5-11'; $admins = Get-GuestAccountName 'S-1-5-32-544'
    $result = @{ State = 'Missing'; Text = 'missing'; Unc = $unc; Path = ''; Readers = $readers; Admins = $admins; Missing = @('Read', 'Full') }
    if (-not (Get-Command Get-SmbShare -ErrorAction SilentlyContinue)) { $result.State = 'Unavailable'; $result.Text = 'unavailable (no SMB share commands)'; return $result }
    $share = Get-SmbShare -Name $VhdShareName -ErrorAction SilentlyContinue
    if (-not $share) { return $result }
    $result.Path = "$($share.Path)"
    if ($result.Path.TrimEnd('\') -ne $folder) { $result.State = 'Conflict'; $result.Text = "used for $($result.Path)"; return $result }
    $allowed = @(Get-SmbShareAccess -Name $VhdShareName -ErrorAction SilentlyContinue | Where-Object { "$($_.AccessControlType)" -eq 'Allow' })
    $result.Missing = @()
    if (-not ($allowed | Where-Object { $_.AccountName -in $readers, 'Everyone' })) { $result.Missing += 'Read' }
    if (-not ($allowed | Where-Object { $_.AccountName -eq $admins -and "$($_.AccessRight)" -eq 'Full' })) { $result.Missing += 'Full' }
    if ($result.Missing.Count) { $result.State = 'Access'; $result.Text = 'created, access incomplete'; return $result }
    $result.State = 'Ready'; $result.Text = 'created'
    return $result
}
function New-GuestVhdShare {
    $folder = $GuestImages.Vhd.Folder
    $share = Get-GuestVhdShare
    try {
        if ($share.State -eq 'Unavailable') { throw 'SMB share commands are not available here.' }
        if ($share.State -eq 'Conflict') { throw "A share named $VhdShareName already exists for another folder ($($share.Path)). Remove it with Remove-SmbShare -Name $VhdShareName and try again." }
        New-Item -ItemType Directory -Path $folder -Force -ErrorAction Stop | Out-Null
        if ($share.State -eq 'Missing') {
            New-SmbShare -Name $VhdShareName -Path $folder -ReadAccess $share.Readers -FullAccess $share.Admins -Description 'ALF: Windows Server 2025 evaluation VHDX for an Azure Local VM image' -ErrorAction Stop | Out-Null
            Write-GuestLog "Created the share $($share.Unc) for ${folder}: $($share.Readers) can read, $($share.Admins) have full control."
        }
        elseif ($share.State -eq 'Access') {
            if ('Read' -in $share.Missing) { Grant-SmbShareAccess -Name $VhdShareName -AccountName $share.Readers -AccessRight Read -Force -ErrorAction Stop | Out-Null }
            if ('Full' -in $share.Missing) { Grant-SmbShareAccess -Name $VhdShareName -AccountName $share.Admins -AccessRight Full -Force -ErrorAction Stop | Out-Null }
            Write-GuestLog "The share $($share.Unc) already existed; gave $($share.Readers) read access and $($share.Admins) full control."
        }
        else { Write-GuestLog "The share $($share.Unc) is already set up: $($share.Readers) can read, $($share.Admins) have full control." }
        $script:VhdShareError = ''
    }
    catch {
        $script:VhdShareError = "Could not create the share: $($_.Exception.Message)"
        Write-GuestLog $script:VhdShareError
    }
    Update-GuestImageCard $GuestImages.Vhd
}
#Paints card 7 or 8: status on the right, file name in the text, button text, progress bar and line; refreshes every
#second while downloading. The buttons stay available: Download asks before replacing an image that is already there.
function Update-GuestImageCard($Image) {
    if (-not $Image.Card) { return }
    Update-GuestImageDownload $Image
    $card = $Image.Card
    $check = Get-GuestImageCheck $Image
    Set-GuestCardState $card $check
    if ($check.State -eq 'Running') { $card.status.Text = 'Downloading' }
    $card.fileName.Text = Get-GuestImageFileName $Image
    Update-GuestImageProgress $Image $card 'Download' ''
    if ($Image.Timer) { if ($Image.Download) { if (-not $Image.Timer.IsEnabled) { $Image.Timer.Start() } } else { $Image.Timer.Stop() } }
}
#The download button (Cancel while downloading) and the progress bar and line of one image.
#Controls holds download, progress, bar and progText; Prefix starts the progress line (card 9 shows two bars per row).
function Update-GuestImageProgress($Image, $Controls, [string]$DownloadText, [string]$Prefix) {
    if ($Image.Download) {
        $Controls.download.Content = 'Cancel'
        $Controls.progress.Visibility = 'Visible'
        $Controls.bar.IsIndeterminate = $Image.Download.Total -le 0
        if ($Image.Download.Total -gt 0) { $Controls.bar.Value = [math]::Min(100, 100.0 * $Image.Download.Bytes / $Image.Download.Total) }
        $Controls.progText.Text = $Prefix + (Get-GuestImageProgressText $Image.Download)
    }
    else {
        $Controls.download.Content = $DownloadText
        $Controls.progress.Visibility = 'Collapsed'
    }
}
#Paints card 9 (older versions): each row's buttons and progress, and one status line per image on the right.
#The card is Done when all five are there, and otherwise says how many are; it refreshes every second while downloading.
function Update-GuestPreviousCard {
    $card = $script:PreviousCard
    if (-not $card) { return }
    $lines = @(); $states = @()
    foreach ($image in $PreviousImages.Values) {
        Update-GuestImageDownload $image
        $fileState = Get-GuestImageFileState $image
        $states += $fileState.State
        $lines += "$($image.Label): $($fileState.Word)"
        Update-GuestImageProgress $image $image.Controls "Download .$($image.Kind)" "$($image.Kind): "
    }
    $done = @($states | Where-Object { $_ -eq 'Done' }).Count
    $state = if ($states -contains 'Running') { 'Running' } elseif ($states -contains 'Failed') { 'Failed' } elseif ($done -eq $states.Count) { 'Done' } else { 'NotDone' }
    Set-GuestCardState $card (New-ALFGuestCheck $state ($lines -join "`n"))
    if ($state -eq 'Running') { $card.status.Text = 'Downloading' }
    elseif ($state -eq 'NotDone' -and $done) { $card.status.Text = "$done of $($states.Count) downloaded" }
    if ($script:PreviousTimer) { if ($state -eq 'Running') { if (-not $script:PreviousTimer.IsEnabled) { $script:PreviousTimer.Start() } } else { $script:PreviousTimer.Stop() } }
}
function Invoke-GuestImageButton($Image) {
    if ($Image.Download) {
        if ([Windows.MessageBox]::Show($window, "Stop downloading the $($Image.Name)?", $Image.Name, 'YesNo', 'Question') -eq 'Yes') { Stop-GuestImageDownload $Image 'download cancelled.' }
    }
    else { Start-GuestImageDownload $Image }
    if ($Image.Controls) { Update-GuestPreviousCard } else { Update-GuestImageCard $Image }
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
#Run buttons: while a step's PowerShell window is open, its Run button pulses blue with a spinning ring and says
#"Running..."; clicking it brings that window to the front. Identical in ALFHostConsole.ps1 and ALFGuestConsole.ps1.
function Set-ALFRunButtonRunning($Button, [bool]$Running, [string]$ToolTip = '') {
    $isRunning = [bool]$Button.Resources['ALFRunning']
    if ($Running -and $ToolTip) { $Button.ToolTip = $ToolTip }
    if ($Running -eq $isRunning) { return }
    if (-not $Running) {
        $Button.Resources.Remove('ALFRunning')
        foreach ($property in [Windows.Controls.Control]::TemplateProperty, [Windows.Controls.Control]::BackgroundProperty, [Windows.Controls.Control]::ForegroundProperty, [Windows.FrameworkElement]::CursorProperty, [Windows.FrameworkElement]::ToolTipProperty) { $Button.ClearValue($property) }
        $Button.Content = 'Run'
        return
    }
    $Button.Resources['ALFRunning'] = $true
    $Button.Template = [Windows.Markup.XamlReader]::Parse('<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="Button"><Border Background="{TemplateBinding Background}" BorderBrush="#073763" BorderThickness="1" CornerRadius="3"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border></ControlTemplate>')
    $content = [Windows.Markup.XamlReader]::Parse('<StackPanel xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Orientation="Horizontal"><Grid Width="14" Height="14" Margin="0,0,6,0" RenderTransformOrigin="0.5,0.5" VerticalAlignment="Center"><Ellipse Stroke="#59FFFFFF" StrokeThickness="2"/><Path Stroke="White" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M 7,1 A 6,6 0 0 1 13,7"/></Grid><TextBlock Text="Running..." Foreground="White" FontWeight="SemiBold" VerticalAlignment="Center"/></StackPanel>')
    $spin = New-Object Windows.Media.RotateTransform
    $content.Children[0].RenderTransform = $spin
    $turn = New-Object Windows.Media.Animation.DoubleAnimation 0, 360, ([Windows.Duration]::new([TimeSpan]::FromSeconds(1)))
    $turn.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
    $spin.BeginAnimation([Windows.Media.RotateTransform]::AngleProperty, $turn)
    $dark = [Windows.Media.Color]::FromRgb(0x0B, 0x53, 0x94); $light = [Windows.Media.Color]::FromRgb(0x3D, 0x85, 0xC6)
    $brush = New-Object Windows.Media.SolidColorBrush $dark
    $pulse = New-Object Windows.Media.Animation.ColorAnimation $dark, $light, ([Windows.Duration]::new([TimeSpan]::FromSeconds(0.9)))
    $pulse.AutoReverse = $true
    $pulse.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
    $brush.BeginAnimation([Windows.Media.SolidColorBrush]::ColorProperty, $pulse)
    $Button.Background = $brush
    $Button.Foreground = [Windows.Media.Brushes]::White
    $Button.Cursor = [Windows.Input.Cursors]::Hand
    $Button.Content = $content
    $Button.IsEnabled = $true
}

#Brings a running step's PowerShell window to the front. Windows Terminal hosts the window in another process,
#so without a window handle it is found by the title the step window sets ("ALF step - <script>").
function Show-ALFStepWindow($Process, [string]$Title) {
    if (-not ('ALF.StepWindow' -as [type])) {
        Add-Type -Namespace ALF -Name StepWindow -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd); [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow); [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);'
    }
    $handle = [IntPtr]::Zero
    try { $Process.Refresh(); $handle = [IntPtr]$Process.MainWindowHandle } catch { }
    if ($handle -ne [IntPtr]::Zero) {
        if ([ALF.StepWindow]::IsIconic($handle)) { [ALF.StepWindow]::ShowWindow($handle, 9) | Out-Null }   #9 = restore
        return [ALF.StepWindow]::SetForegroundWindow($handle)
    }
    if ($Title) { try { return [bool](New-Object -ComObject WScript.Shell).AppActivate($Title) } catch { } }
    return $false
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
        if ($check.State -eq 'Running' -and $script:Processes.ContainsKey($task.Id)) {
            $since = try { " since $($script:Processes[$task.Id].StartTime.ToString('HH:mm'))" } catch { '' }
            Set-ALFRunButtonRunning $card.run $true "Running in its own PowerShell window$since. Click to bring that window to the front."
        }
        else {
            Set-ALFRunButtonRunning $card.run $false
            $card.run.IsEnabled = -not $busy -and $check.RunAllowed
            $card.run.ToolTip = if ($check.RunAllowed) { 'Run this setup script.' } else { $check.Detail }
        }
        $card.open.IsEnabled = Test-Path -LiteralPath (Join-Path $Here $task.Script)
        if ($check.State -eq 'Done' -and -not $task.Optional) { $done++ }
    }
    foreach ($name in 'btnDisplay','btnDisplay1080','btnDisplayTimeout') { $ui[$name].IsEnabled = -not $busy }
    Update-GuestDisplayButtons
    $ui.txtProgress.Text = "$done of $(@($Tasks | Where-Object { -not $_.Optional }).Count) steps done"
    if ($Role -eq 'Node') {
        Refresh-GuestNodeDetails
        Update-GuestTargetVersionEditor
    }
    Update-GuestDomainNote
    Update-GuestWacCard
    foreach ($image in $GuestImages.Values) { Update-GuestImageCard $image }
    Update-GuestPreviousCard
}
#The Admin console's "Wait until ContosoDC1..." note: yellow until the planned domain answers on the DC, then grey.
#Only the colour and the status line change; it never enables or disables a step.
function Set-GuestDomainNote($Note, [bool]$Ready, [string]$Detail) {
    $palette = if ($Ready) { @{ Back='#EDEBE9'; Border='#C8C6C4'; Text='#605E5C' } } else { @{ Back='#FFF6D5'; Border='#DDBE5C'; Text='#5C4100' } }
    $Note.Background = $Brush.ConvertFromString($palette.Back)
    $Note.BorderBrush = $Brush.ConvertFromString($palette.Border)
    foreach ($name in 'text', 'detail') { $Note.FindName($name).Foreground = $Brush.ConvertFromString($palette.Text) }
    $Note.FindName('detail').Text = $Detail
}
function Update-GuestDomainNote {
    if (-not $script:DomainNote) { return }
    try {
        $c = Get-ALFGuestScriptConfig $Here '08adm.Admin-Configure.ps1' @('DNSServer', 'DomainName')
        $state = Get-ALFGuestDomainReady $DCName $c.DNSServer $c.DomainName
        Set-GuestDomainNote $script:DomainNote $state.Ready $state.Detail
    }
    catch { Set-GuestDomainNote $script:DomainNote $false "Cannot check the domain yet: $($_.Exception.Message)" }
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
            <TextBlock Name="txtHeading" Text="DESTRUCTIVE DISK OPERATIONS!" Foreground="White" FontSize="24" FontWeight="Bold" TextWrapping="Wrap"/>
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
    if ($script:Processes.ContainsKey($Id) -and -not $script:Processes[$Id].HasExited) {
        #The Running... button: bring the step's window to the front
        if (-not (Show-ALFStepWindow $script:Processes[$Id] "ALF step - $($task.Script)")) { Write-GuestLog "Could not bring the $($task.Script) window to the front - look for 'ALF step - $($task.Script)' on the taskbar." }
        return
    }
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
$script:DomainNote = $null
$script:WacTimer = $null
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
            <TextBlock FontFamily="Consolas" FontSize="13" Text="Azure Local solution version: Major.YYMM.Build.Revision&#x0a;  12   = major line (12 = OS 26100 / 24H2, new deployments)&#x0a;  2610 = release train, YYMM (2610 = October 2026)&#x0a;  1004 = build family; copy it from Microsoft, do not guess&#x0a;  59   = revision; a re-release gets a higher number and Arc rejects the old one&#x0a;Pick a supported version from the list (newest first), e.g. 12.2610.1004.59&#x0a;Newer release: type its full version from Microsoft Learn&#x0a;'Azure Local release information'.&#x0a;Apply saves it on this node only; it is used the next time Arc runs.&#x0a;Blank + Apply = the version planned in the Planning Console, or a list to pick from if none was planned.&#x0a;Remove = no target version on this node, even if one was planned; Arc offers a list to pick from."/>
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
                 Text="Pick from the list or type 12.YYMM.Build.Revision (e.g. 12.2610.1004.59). Arc rejects replaced revisions; find new ones in 'Azure Local release information'. Blank = planned version; Remove = pick from a list when Arc runs."/>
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
#Admin cards 4 (Windows Admin Center), 6 (deployment troubleshooter), 7 (Server 2025 ISO), 8 (Server 2025 VHDX and its share)
#and 9 (older versions): numbered in line with the steps. Cards 4, 7, 8 and 9 have a status on the right (Update-GuestWacCard,
#Update-GuestImageCard, Update-GuestPreviousCard); card 6 has none.
$AdminWacXaml = @'
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        BorderBrush="#DDDDDD" BorderThickness="1" Background="White" CornerRadius="4" Padding="10" Margin="0,0,0,6">
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="50"/><ColumnDefinition Width="*"/><ColumnDefinition Width="250"/></Grid.ColumnDefinitions>
    <Border Name="numBack" Width="34" Height="34" CornerRadius="17" Background="#0B5394" VerticalAlignment="Top">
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
      <StackPanel Name="wacButtons" Orientation="Horizontal">
        <Button Name="btnWacDownload" Content="Download Windows Admin Center" Width="250" Height="30" HorizontalAlignment="Left"
                ToolTip="Download the latest Windows Admin Center installer (https://aka.ms/DownloadWAC) with BITS into your Downloads folder. It keeps going if you close the console - open it again to see the progress."/>
        <Button Name="btnWacFolder" Content="Open Downloads Folder" Width="200" Height="30" Margin="8,0,0,0" Visibility="Collapsed"
                ToolTip="Open your Downloads folder in File Explorer with the Windows Admin Center installer selected, ready to run."/>
      </StackPanel>
      <ProgressBar Name="wacProgress" Height="18" Minimum="0" Maximum="100" Foreground="#0B5394" Margin="0,6,0,0" Visibility="Collapsed"/>
    </StackPanel>
    <StackPanel Grid.Column="2" VerticalAlignment="Center" Margin="0,0,8,0">
      <TextBlock Name="status" FontWeight="SemiBold" TextWrapping="Wrap"/>
      <TextBlock Name="statusDetail" Foreground="Gray" FontSize="13" TextWrapping="Wrap"/>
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
#Shown after the networking step of the Admin console. Yellow until the domain is detected, then grey (Set-GuestDomainNote).
#Admin card 7: the Windows Server 2025 evaluation ISO download (Update-GuestImageCard), like Host Console step 2.
$AdminIsoXaml = @'
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        BorderBrush="#DDDDDD" BorderThickness="1" Background="White" CornerRadius="4" Padding="10" Margin="0,0,0,6">
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="50"/><ColumnDefinition Width="*"/><ColumnDefinition Width="250"/></Grid.ColumnDefinitions>
    <Border Name="numBack" Width="34" Height="34" CornerRadius="17" Background="#0B5394" VerticalAlignment="Top">
      <TextBlock Name="num" Foreground="White" FontWeight="SemiBold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
    </Border>
    <StackPanel Grid.Column="1" Margin="4,0,12,0">
      <TextBlock Text="Download the Windows Server 2025 evaluation .ISO file" FontSize="16" FontWeight="SemiBold" TextWrapping="Wrap"/>
      <TextBlock Name="isoText" TextWrapping="Wrap" Foreground="#444444" Margin="0,2,0,6"><Run Text="The Windows Server 2025 evaluation install image (ISO, about 7.6 GB). Saved to C:\ISOimages with the published file name: "/><Run Name="isoFileName" FontWeight="SemiBold"/></TextBlock>
      <WrapPanel Orientation="Horizontal">
        <Button Name="btnIsoDownload" Content="Download" Width="125" Height="30" Margin="0,0,8,4"
                ToolTip="Download the Windows Server 2025 evaluation ISO (64-bit, English) with BITS into C:\ISOimages. If an ISO is already there, it asks first. It keeps going if you close the console - open it again to see the progress."/>
        <Button Name="btnIsoPage" Content="Open page" Width="125" Height="30" Margin="0,0,8,4"
                ToolTip="Open the Windows Server 2025 page of the Microsoft Evaluation Center, to download the ISO in the browser if the link has expired. Save it in C:\ISOimages."/>
        <Button Name="btnIsoFolder" Content="Open C:\ISOimages" Width="170" Height="30" Margin="0,0,0,4"
                ToolTip="Open C:\ISOimages in File Explorer."/>
      </WrapPanel>
      <StackPanel Name="isoProgress" Margin="0,2,0,0" Visibility="Collapsed">
        <ProgressBar Name="isoBar" Height="18" Minimum="0" Maximum="100" Foreground="#0B5394"/>
        <TextBlock Name="isoProgText" Foreground="Gray" FontSize="13" Margin="0,2,0,0" TextWrapping="Wrap"/>
      </StackPanel>
    </StackPanel>
    <StackPanel Grid.Column="2" VerticalAlignment="Center" Margin="0,0,8,0">
      <TextBlock Name="status" FontWeight="SemiBold" TextWrapping="Wrap"/>
      <TextBlock Name="statusDetail" Foreground="Gray" FontSize="13" TextWrapping="Wrap"/>
    </StackPanel>
  </Grid>
</Border>
'@
#Admin card 8: the Windows Server 2025 evaluation VHDX in C:\VHDimages and its share (Update-GuestImageCard, Get-GuestVhdCheck).
$AdminVhdXaml = @'
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        BorderBrush="#DDDDDD" BorderThickness="1" Background="White" CornerRadius="4" Padding="10" Margin="0,0,0,6">
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="50"/><ColumnDefinition Width="*"/><ColumnDefinition Width="250"/></Grid.ColumnDefinitions>
    <Border Name="numBack" Width="34" Height="34" CornerRadius="17" Background="#0B5394" VerticalAlignment="Top">
      <TextBlock Name="num" Foreground="White" FontWeight="SemiBold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
    </Border>
    <StackPanel Grid.Column="1" Margin="4,0,12,0">
      <TextBlock Text="Download/verify the Windows Server 2025 evaluation .VHDX file" FontSize="16" FontWeight="SemiBold" TextWrapping="Wrap"/>
      <TextBlock Name="vhdText" TextWrapping="Wrap" Foreground="#444444" Margin="0,2,0,6"><Run Text="The Windows Server 2025 evaluation install image (VHDX, about 10.8 GB). Saved to C:\VHDimages with the published file name: "/><Run Name="vhdFileName" FontWeight="SemiBold"/></TextBlock>
      <WrapPanel Orientation="Horizontal">
        <Button Name="btnVhdDownload" Content="Download" Width="125" Height="30" Margin="0,0,8,4"
                ToolTip="Download the Windows Server 2025 evaluation VHDX (64-bit, English) with BITS into C:\VHDimages. Host Console step 8 can copy it there instead; if a VHDX is already there, it asks first. It keeps going if you close the console - open it again to see the progress."/>
        <Button Name="btnVhdPage" Content="Open page" Width="125" Height="30" Margin="0,0,8,4"
                ToolTip="Open the Windows Server 2025 page of the Microsoft Evaluation Center, to download the VHDX in the browser if the link has expired. Save it in C:\VHDimages."/>
        <Button Name="btnVhdFolder" Content="Open C:\VHDimages" Width="170" Height="30" Margin="0,0,8,4"
                ToolTip="Open C:\VHDimages in File Explorer."/>
        <Button Name="btnVhdShare" Content="Create C:\VHDimages share" Width="210" Height="30" Margin="0,0,0,4"
                ToolTip="Share C:\VHDimages as VHDimages: Authenticated Users can read it, Administrators have full control. On an existing share it adds only the missing access."/>
      </WrapPanel>
      <StackPanel Name="vhdProgress" Margin="0,2,0,0" Visibility="Collapsed">
        <ProgressBar Name="vhdBar" Height="18" Minimum="0" Maximum="100" Foreground="#0B5394"/>
        <TextBlock Name="vhdProgText" Foreground="Gray" FontSize="13" Margin="0,2,0,0" TextWrapping="Wrap"/>
      </StackPanel>
    </StackPanel>
    <StackPanel Grid.Column="2" VerticalAlignment="Center" Margin="0,0,8,0">
      <TextBlock Name="status" FontWeight="SemiBold" TextWrapping="Wrap"/>
      <TextBlock Name="statusDetail" Foreground="Gray" FontSize="13" TextWrapping="Wrap"/>
    </StackPanel>
  </Grid>
</Border>
'@
#Admin card 9: older Windows Server evaluation images (Update-GuestPreviousCard). One row per version; each image has a
#Download .ISO / Download .VHD button and its own progress bar under the row. 2022 and 2019 publish .vhd disks
#(the older format), not .vhdx; 2016 publishes no virtual disk.
$AdminPreviousXaml = @'
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        BorderBrush="#DDDDDD" BorderThickness="1" Background="White" CornerRadius="4" Padding="10" Margin="0,0,0,6">
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="50"/><ColumnDefinition Width="*"/><ColumnDefinition Width="250"/></Grid.ColumnDefinitions>
    <Border Name="numBack" Width="34" Height="34" CornerRadius="17" Background="#0B5394" VerticalAlignment="Top">
      <TextBlock Name="num" Foreground="White" FontWeight="SemiBold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
    </Border>
    <StackPanel Grid.Column="1" Margin="4,0,12,0">
      <TextBlock Text="Download previous versions of Windows Server evaluation images" FontSize="16" FontWeight="SemiBold" TextWrapping="Wrap"/>
      <StackPanel Name="row2022" Orientation="Horizontal" Margin="0,6,0,0">
        <TextBlock Text="Windows Server 2022" Width="170" VerticalAlignment="Center" Foreground="#444444"/>
        <Button Name="btnPrevIso2022" Content="Download .ISO" Width="140" Height="30" Margin="0,0,8,0"
                ToolTip="Download the Windows Server 2022 evaluation ISO (64-bit, English, about 4.7 GB) with BITS into C:\ISOimages. If it is already there, it asks first."/>
        <Button Name="btnPrevVhd2022" Content="Download .VHD" Width="140" Height="30"
                ToolTip="Download the Windows Server 2022 evaluation virtual disk with BITS into C:\VHDimages. Microsoft publishes it as a .vhd (the older format), not a .vhdx (64-bit, English, about 9.5 GB). If it is already there, it asks first."/>
      </StackPanel>
      <StackPanel Name="progIso2022" Margin="170,4,0,0" Visibility="Collapsed">
        <ProgressBar Name="barIso2022" Height="14" Minimum="0" Maximum="100" Foreground="#0B5394"/>
        <TextBlock Name="progTextIso2022" Foreground="Gray" FontSize="13" TextWrapping="Wrap"/>
      </StackPanel>
      <StackPanel Name="progVhd2022" Margin="170,4,0,0" Visibility="Collapsed">
        <ProgressBar Name="barVhd2022" Height="14" Minimum="0" Maximum="100" Foreground="#0B5394"/>
        <TextBlock Name="progTextVhd2022" Foreground="Gray" FontSize="13" TextWrapping="Wrap"/>
      </StackPanel>
      <StackPanel Name="row2019" Orientation="Horizontal" Margin="0,6,0,0">
        <TextBlock Text="Windows Server 2019" Width="170" VerticalAlignment="Center" Foreground="#444444"/>
        <Button Name="btnPrevIso2019" Content="Download .ISO" Width="140" Height="30" Margin="0,0,8,0"
                ToolTip="Download the Windows Server 2019 evaluation ISO (64-bit, English, about 5.3 GB) with BITS into C:\ISOimages. If it is already there, it asks first."/>
        <Button Name="btnPrevVhd2019" Content="Download .VHD" Width="140" Height="30"
                ToolTip="Download the Windows Server 2019 evaluation virtual disk with BITS into C:\VHDimages. Microsoft publishes it as a .vhd (the older format), not a .vhdx (64-bit, English, about 8.3 GB). If it is already there, it asks first."/>
      </StackPanel>
      <StackPanel Name="progIso2019" Margin="170,4,0,0" Visibility="Collapsed">
        <ProgressBar Name="barIso2019" Height="14" Minimum="0" Maximum="100" Foreground="#0B5394"/>
        <TextBlock Name="progTextIso2019" Foreground="Gray" FontSize="13" TextWrapping="Wrap"/>
      </StackPanel>
      <StackPanel Name="progVhd2019" Margin="170,4,0,0" Visibility="Collapsed">
        <ProgressBar Name="barVhd2019" Height="14" Minimum="0" Maximum="100" Foreground="#0B5394"/>
        <TextBlock Name="progTextVhd2019" Foreground="Gray" FontSize="13" TextWrapping="Wrap"/>
      </StackPanel>
      <StackPanel Name="row2016" Orientation="Horizontal" Margin="0,6,0,0">
        <TextBlock Text="Windows Server 2016" Width="170" VerticalAlignment="Center" Foreground="#444444"/>
        <Button Name="btnPrevIso2016" Content="Download .ISO" Width="140" Height="30"
                ToolTip="Download the Windows Server 2016 evaluation ISO (64-bit, English, about 6.5 GB) with BITS into C:\ISOimages. If it is already there, it asks first. Microsoft publishes no virtual disk for 2016."/>
      </StackPanel>
      <StackPanel Name="progIso2016" Margin="170,4,0,0" Visibility="Collapsed">
        <ProgressBar Name="barIso2016" Height="14" Minimum="0" Maximum="100" Foreground="#0B5394"/>
        <TextBlock Name="progTextIso2016" Foreground="Gray" FontSize="13" TextWrapping="Wrap"/>
      </StackPanel>
    </StackPanel>
    <StackPanel Grid.Column="2" VerticalAlignment="Center" Margin="0,0,8,0">
      <TextBlock Name="status" FontWeight="SemiBold" TextWrapping="Wrap"/>
      <TextBlock Name="statusDetail" Foreground="Gray" FontSize="13" TextWrapping="Wrap"/>
    </StackPanel>
  </Grid>
</Border>
'@
$AdminWaitXaml = @'
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        BorderBrush="#DDBE5C" BorderThickness="1" Background="#FFF6D5" CornerRadius="4" Padding="10,6" Margin="0,0,0,6">
  <StackPanel>
    <TextBlock Name="text" TextWrapping="Wrap" FontWeight="SemiBold" Foreground="#5C4100"/>
    <TextBlock Name="detail" TextWrapping="Wrap" FontSize="13" Foreground="#5C4100" Margin="0,2,0,0"/>
  </StackPanel>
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
#Optional Admin cards (Windows Admin Center, deployment troubleshooter) are numbered in line with the steps
function Add-GuestInfoCard([string]$Xaml) {
    $script:count++
    $info = [Windows.Markup.XamlReader]::Parse($Xaml)
    $info.FindName('num').Text = "$script:count"
    $ui.panelTasks.Children.Add($info) | Out-Null
    return $info
}
$script:count = 0
foreach ($task in $Tasks) {
    if ($task.CardBefore -eq 'Wac') {
        $adminWac = Add-GuestInfoCard $AdminWacXaml
        $ui.btnWacWhatsNew = $adminWac.FindName('btnWacWhatsNew')
        $ui.btnWacDownload = $adminWac.FindName('btnWacDownload')
        $ui.btnWacWhatsNew.Add_Click({ Open-GuestLink "the Windows Admin Center 2611 announcement" $AdminLinks.WacWhatsNew })
        $ui.btnWacDownload.Add_Click({ Invoke-GuestWacButton })
        $ui.btnWacFolder = $adminWac.FindName('btnWacFolder')
        $ui.btnWacFolder.Add_Click({ Open-GuestWacFolder })
        $script:WacCard = @{ numBack = $adminWac.FindName('numBack'); status = $adminWac.FindName('status'); statusDetail = $adminWac.FindName('statusDetail')
                             download = $ui.btnWacDownload; folder = $ui.btnWacFolder; progress = $adminWac.FindName('wacProgress') }
        $script:WacTimer = New-Object Windows.Threading.DispatcherTimer
        $script:WacTimer.Interval = [TimeSpan]::FromSeconds(1)
        $script:WacTimer.Add_Tick({ Update-GuestWacCard })
    }
    $script:count++
    $row = [Windows.Markup.XamlReader]::Parse($RowXaml)
    $card = @{}
    foreach ($name in 'numBack','num','title','desc','script','run','open','status','statusDetail') { $card[$name]=$row.FindName($name) }
    $card.num.Text = "$script:count"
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
        if ($task.NoteCheck -eq 'Domain') { $script:DomainNote = $note }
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
    $adminDeploy = Add-GuestInfoCard $AdminDeployXaml
    $ui.btnDeployTroubleshooter = $adminDeploy.FindName('btnDeployTroubleshooter')
    $ui.btnDeployTroubleshooter.Add_Click({ Start-GuestDeploymentTroubleshooter })
    $adminIso = Add-GuestInfoCard $AdminIsoXaml
    foreach ($name in 'btnIsoDownload', 'btnIsoPage', 'btnIsoFolder') { $ui[$name] = $adminIso.FindName($name) }
    $ui.btnIsoDownload.Add_Click({ Invoke-GuestImageButton $GuestImages.Iso })
    $ui.btnIsoPage.Add_Click({ Open-GuestLink 'the Windows Server 2025 evaluation page' $AdminLinks.ServerIsoPage })
    $ui.btnIsoFolder.Add_Click({ Open-GuestImageFolder $GuestImages.Iso })
    $adminVhd = Add-GuestInfoCard $AdminVhdXaml
    foreach ($name in 'btnVhdDownload', 'btnVhdPage', 'btnVhdFolder', 'btnVhdShare') { $ui[$name] = $adminVhd.FindName($name) }
    $ui.btnVhdDownload.Add_Click({ Invoke-GuestImageButton $GuestImages.Vhd })
    $ui.btnVhdPage.Add_Click({ Open-GuestLink 'the Windows Server 2025 evaluation page' $AdminLinks.ServerIsoPage })
    $ui.btnVhdFolder.Add_Click({ Open-GuestImageFolder $GuestImages.Vhd })
    $ui.btnVhdShare.Add_Click({ New-GuestVhdShare })
    foreach ($pair in @(@($GuestImages.Iso, $adminIso, 'iso', $ui.btnIsoDownload), @($GuestImages.Vhd, $adminVhd, 'vhd', $ui.btnVhdDownload))) {
        $image = $pair[0]; $cardRoot = $pair[1]; $prefix = $pair[2]
        $image.Card = @{ numBack = $cardRoot.FindName('numBack'); status = $cardRoot.FindName('status'); statusDetail = $cardRoot.FindName('statusDetail'); download = $pair[3]
                         fileName = $cardRoot.FindName("${prefix}FileName"); progress = $cardRoot.FindName("${prefix}Progress"); bar = $cardRoot.FindName("${prefix}Bar"); progText = $cardRoot.FindName("${prefix}ProgText") }
        $image.Timer = New-Object Windows.Threading.DispatcherTimer
        $image.Timer.Interval = [TimeSpan]::FromSeconds(1)
        $image.Timer.Add_Tick({ Update-GuestImageCard $image }.GetNewClosure())
    }
    $adminPrevious = Add-GuestInfoCard $AdminPreviousXaml
    $script:PreviousCard = @{ numBack = $adminPrevious.FindName('numBack'); status = $adminPrevious.FindName('status'); statusDetail = $adminPrevious.FindName('statusDetail') }
    foreach ($key in $PreviousImages.Keys) {
        $image = $PreviousImages[$key]
        $ui["btnPrev$key"] = $adminPrevious.FindName("btnPrev$key")
        $image.Controls = @{ download = $ui["btnPrev$key"]; progress = $adminPrevious.FindName("prog$key"); bar = $adminPrevious.FindName("bar$key"); progText = $adminPrevious.FindName("progText$key") }
        $ui["btnPrev$key"].Add_Click({ Invoke-GuestImageButton $image }.GetNewClosure())
    }
    $script:PreviousTimer = New-Object Windows.Threading.DispatcherTimer
    $script:PreviousTimer.Interval = [TimeSpan]::FromSeconds(1)
    $script:PreviousTimer.Add_Tick({ Update-GuestPreviousCard })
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
if ($Role -eq 'Admin') {
    Import-Module BitsTransfer -ErrorAction SilentlyContinue
    Resume-GuestWacDownload
    foreach ($image in @($GuestImages.Values) + @($PreviousImages.Values)) { Resume-GuestImageDownload $image }
}
$work = [Windows.SystemParameters]::WorkArea
$window.Width = [Math]::Min($window.Width, $work.Width)
$window.Height = [Math]::Min($window.Height, $work.Height)
Refresh-GuestStatus
$timer.Start()
try { $window.ShowDialog() | Out-Null } finally { $timer.Stop(); if ($script:WacTimer) { $script:WacTimer.Stop() }; foreach ($image in $GuestImages.Values) { if ($image.Timer) { $image.Timer.Stop() } }; if ($script:PreviousTimer) { $script:PreviousTimer.Stop() } }
