# Changelog

The version is shown at the top of the Lab Builder window, in `VERSION.txt` and in the zip file name
(`ALF-LabBuilder-v<version>.zip`). Up to 2.1.13 it went up with every change; from 2.2.00 each version
collects a set of changes and stays the same until the next version is started (now 2.2.16).

Versions use a two-digit last part: 2.1.01 to 2.1.09 (written 2.1.1 to 2.1.9 before this rule),
then 2.1.10 to 2.1.13, then 2.2.00 to 2.2.16. The bundled cluster identifier is always the four digits
(2.1.11 is 2111, 2.2.16 is 2216). The release first published as 2.2.0 (identifier 2200) is 2.1.10;
it is a different release from 2.2.00.

## 2.2.16
- **Host Console banner between steps 9 and 10, new text on three lines:** *Once the node VMs are created, open the console of each node with VM connect and complete the Azure Stack HCI OS installation steps.* / *Set the "Administrator" account password - minimum 14 characters with complexity.* / *Then proceed to next step.*

## 2.2.15
- **InternalSwitchNAT trunk mode.** Host Console step 5 (script 03) puts the host's adapter on the NAT switch in trunk mode with VLANs 0-750 allowed and native VLAN 0: `Set-VMNetworkAdapterVlan -ManagementOS -VMNetworkAdapterName "InternalSwitchNAT" -Trunk -AllowedVlanIdList "0-750" -NativeVlanId 0`. It runs right after the switch is created (or found), leaves the setting alone when it is already right, and the verify section shows the adapter's VLAN mode. The values are `$NATTrunkVlans` and `$NATNativeVlan` at the top of the script. On a host where step 5 already ran, running it again applies the trunk setting and skips everything else. The step 5 card mentions it. (The node VMs' adapters keep their own trunk setting, VLANs 0-1000, from scripts 10 and 11.)

## 2.2.14
- **The admin station gets a 100 GB C: drive.** Host Console step 7 (script 04adm) still copies the evaluation VHDX, then enlarges the copy to 100 GB (`$SystemDiskSize`, only if it is smaller) and, with the copy mounted on the host without a drive letter, extends the Windows partition into the new space before the VM first starts. The C: drive was the size of the evaluation image (about 60 GB), too small for the downloads of Admin Console steps 7-9. If a partition after C: (such as a recovery partition) blocks the extension, the script shows a warning instead of failing, and C: can be extended later in Disk Management. The step 7 card says *and a 100 GB C: drive*. An admin station created by an earlier version is not changed; recreate it, or enlarge its disk with `Resize-VHD` and extend C: in the VM.

## 2.2.13
- **Admin Station Console step 9: Download previous versions of Windows Server evaluation images.** One row per version with its buttons: **Windows Server 2022** - **Download .ISO** / **Download .VHD**, **Windows Server 2019** - **Download .ISO** / **Download .VHD**, **Windows Server 2016** - **Download .ISO** (Microsoft publishes no virtual disk for 2016). The links are the English (US) 64-bit downloads from the Evaluation Center pages for each version. The 2022 and 2019 virtual disks are published as `.vhd`, not `.vhdx`, and keep that extension; the README explains the difference. ISOs go to `C:\ISOimages`, virtual disks to `C:\VHDimages`, under Microsoft's file names. Each download works like steps 7 and 8 (BITS, Cancel, its own progress bar under the row, resumed after reopening, asks before replacing). The status on the right has one line per image (*missing*, *created*, *downloading n %*, *failed - see the log*), and the card reads *n of 5 downloaded* until all five are there (*Done*).
- Steps 7 and 8 now recognize only their own version's files by name (`26100*`), so an older ISO in `C:\ISOimages` no longer counts as the 2025 ISO. `Get-ALFGuestImageFile` takes the name patterns.

## 2.2.12
- **Admin Station Console step 8: Download/verify the Windows Server 2025 evaluation .VHDX file.** A new optional card after step 7 that looks and works like it, for the VHDX in `C:\VHDimages` (where Host Console step 8 copies it): *The Windows Server 2025 evaluation install image (VHDX, about 10.8 GB). Saved to C:\VHDimages with the published file name:* followed by the file name. Its buttons are **Download**, **Open page**, **Open C:\VHDimages** and **Create C:\VHDimages share**. **Download** downloads the VHDX with BITS (the same link as Host Console step 2, Microsoft's file name, progress bar, Cancel, picked up again after the console is reopened) and asks before replacing one that is already there. **Create C:\VHDimages share** shares the folder as `VHDimages` with read access for Authenticated Users and full control for Administrators. On an existing share it adds only the missing access, and it never takes over a `VHDimages` share of another folder. The status on the right has three short lines: *Folder C:\VHDimages*, *Server 2025 VHDX* and *Share \\<admin station>\VHDimages*, each *missing* or *created*. It turns *Done* when the VHDX and the share are both there, *Needs attention* for a share with the wrong folder or access, and *Failed* when a download or the share fails (the log has the reason).
- **Admin Station Console step 7 matches step 8.** It is now titled *Download the Windows Server 2025 evaluation .ISO file*. Its text now ends with the file name (*Saved to C:\ISOimages with the published file name:* followed by the ISO's name), a new **Open C:\ISOimages** button opens the folder, and the status on the right shows two short lines, *Folder C:\ISOimages* and *Server 2025 ISO*, each *missing* or *created*, instead of the long file name, which wrapped. Download, Open page and the Open folder buttons are never greyed out on either card.
- Steps 7 and 8 share the same download code (`Get-ALFGuestImageFile` replaces `Get-ALFGuestServerIso`).

## 2.2.11
- Version bump only (no changes).

## 2.2.10
- **Admin Station Console step 7: Download the Windows Server 2025 evaluation ISO.** A new optional card, like Host Console step 2 but for the install ISO (about 7.6 GB) instead of the VHDX. **Download** starts a BITS job from the Evaluation Center's en-US ISO link (`https://go.microsoft.com/fwlink/?linkid=2345730`) into `C:\ISOimages` (created if needed) under Microsoft's file name, and becomes **Cancel** while it runs. A progress bar and line show *x GB of y GB - about n min left - n MB/s*; the status shows *Downloading* with a percentage, *Done* with the file name and size, or *Failed* with the reason. It needs about 9 GB free on `C:`; the file is written as `.download` and renamed when complete, and under 5 GB counts as failed. The job keeps going if the console is closed and is picked up when it opens again. If an ISO is already there, **Download** asks first. **Open page** opens the Evaluation Center page.
- **Host Console step 8 copies the evaluation VHDX into `C:\VHDimages`** in the admin station (it was `C:\ISO`). The checkbox now reads *Copy the Windows Server 2025 evaluation VHDX (from step 2) into C:\VHDimages in ContosoADM1*. A VHDX already copied into `C:\ISO` by an earlier version is not moved; delete it there if it is no longer needed.
- **The Azure Local ISO link is checked before downloading.** Release 2611's link (`https://aka.ms/hcireleaseimage/2611`) isn't published yet: aka.ms sends it to a Bing page, so step 3's BITS download sat at 0.00 GB with *network problem - BITS is retrying*. Host Console step 3 and scripts 01 and 10 now follow the link first (headers only; if the server refuses that, a one-byte request) and download only when it ends at that release's ISO. Otherwise step 3 turns *Failed* and the log (or the script) says so - *Microsoft hasn't published the Azure Local image for release 2611 yet ... Choose an earlier release* - or, when the link can't be reached after two tries, gives the reason. **Roll out scripts** checks the chosen release too and logs a warning. The step 3 help text in plans saved before 2.2.10 is refreshed.
- **The Azure Local ISO is always saved under Microsoft's file name.** The name was read with a single silent 15-second request; when that failed (as on one host for 2610), the download went ahead as `AzureLocal-<release>.iso`. Since the download now starts only after the link check succeeds, the card shows Microsoft's name (for example `AzureLocal24H2.26100.32230.LCM.12.2610.0.3098.x64.en-us.iso`) from the start, and a failed check is logged with its reason. An ISO already saved as `AzureLocal-<release>.iso` is still used.

## 2.2.09
- **Running... button (Host Console, Node, DC and Admin Station consoles).** While a step's PowerShell window is open, that step's **Run** button turns into a pulsing blue **Running...** button with a spinning ring, so it is obvious that a step is still going even when its window is hidden behind others. Click it to bring the step's window to the front (restored if minimized). Its tooltip says when it started. The other Run buttons still wait, greyed out, and the button is a plain **Run** again when the window closes. Guest step windows are now titled *ALF step - <script>*, like the Host Console's, which is how the window is found when Windows Terminal hosts it; if it can't be brought forward, the log says what to look for on the taskbar. The Planning Console's Azure buttons are unchanged.
- **Fast Track and starter template use only `SizingPresets.json`.** The buttons used the values read when the plan loaded, so editing `SizingPresets.json` with the Planning Console open had no effect until **Reload**. Now the file is read again every time Fast Track or starter template is clicked (and when a plan loads, or a Fast Track plan switches back to Azure VM). The built-in values are gone, along with the right-click **Reset ... to the built-in values** entry. If the file can't be read, or an option is missing a value or fails the checks, that button does nothing and a message box and the log say what is wrong (it used to fall back to the built-in values quietly). If the file is missing, it is created from the current plan's sizing (both options). Saving one option keeps the other option in the file.

## 2.2.08
- **Planning Console section 2: Super Host type.** The first row of section 2 is *Super Host type* with two option buttons, **On-premises Windows Server with Hyper-V** and **Azure VM** (new plans start as Azure VM). It replaces *Custom (on-premises)*, which is no longer in the Host VM size (SKU) list.
  - **On-premises Windows Server with Hyper-V** greys out every Azure-only row: Host VM size (SKU) with its Refresh Azure sizes button, Resource group for host VM, both Azure CLI rows, Azure VM name, and the Azure VM administrator account and password. They show *Not applicable*, can't be edited or copied, and keep their values, so choosing **Azure VM** again restores them. The vCPUs and RAM are the server's, with no SKU maximum or SKU RAM match.
  - **Azure VM** makes the SKU drop-down and the Azure rows usable again; the starter template fills in the SKU's RAM as before.
  - The sizing options don't lock the Super Host type. For an on-premises Super Host, **Super Host available CPUs (or vCPUS)**, **Super Host RAM (GB)** and **Reserve RAM for Super Host (GB)** can always be typed in, even with Fast Track or no option chosen yet: Fast Track's recorded Azure values don't overwrite them (it still sets and locks the section 4 guest sizing). Choosing Azure VM again under Fast Track sets its host values and locks them.
- **Super Host sizing chart after section 4.** The live sizing summary moved from the top of the window to right after the last row of section 4, so the effect of changing the CPU and RAM assignments shows next to them. Below it, two stacked bars show how much of the SuperHost is assigned: **RAM (GB)** with a segment each for the domain controller, admin station, all nodes and the SuperHost reserve, and **vCPUs** with the domain controller, admin station and nodes; the white rest is free. When the VMs need more than the SuperHost has, a marker shows its capacity and the part past it is tinted red (RAM - guest creation stops) or amber (vCPUs - shared). A legend gives each VM type's RAM and vCPUs, and each segment has a tooltip.
- **Section 2 order:** Super Host type, Host VM size (SKU), Super Host available CPUs (or vCPUS), Super Host RAM (GB), then Resource group for host VM, Azure CLI - create host VM resource group, Azure VM name, Azure CLI - create host VM, and the administrator account and password.
- **Reserve RAM for Super Host (GB)** moved from section 2 to the last row of section 4, just above the sizing chart.
- **Renamed rows:** *SuperHost available vCPUs (min 12, 20 recommended)* is now **Super Host available CPUs (or vCPUS)**, *SuperHost RAM (GB, minimum 96)* is **Super Host RAM (GB)** and *Reserve RAM for SuperHost (GB)* is **Reserve RAM for Super Host (GB)**. The minimums (12 vCPUs, 20 recommended; 96 GB) are unchanged and still checked; they are in the help panel and the sizing messages.
- **Older plans:** loading or saving a plan from 2.2.07 or earlier adds the Super Host type, gives the CPU, RAM and reserve rows their new names, puts section 2 in the new order and moves Reserve RAM to the end of section 4. A plan whose size was *Custom (on-premises)* becomes **On-premises Windows Server with Hyper-V**, keeping its vCPUs and RAM, with Standard_D48als_v7 kept (greyed out) for switching to Azure VM. Values saved in `SizingPresets.json` with *Custom (on-premises)* still work: applying them chooses on-premises and keeps the plan's SKU, and saving the sizing of an on-premises plan records it that way.
- **Scripts:** the Super Host type is rolled out as `{{SuperHostType}}` (`AzureVM` or `OnPremises`). Script 00 stops before Azure sign-in for an on-premises Super Host; scripts 04dc, 04adm and 10 don't match on-premises RAM to the greyed-out SKU; **Azure Prep** (resource groups) skips the host VM resource group; `AzurePrep-Commands.txt` notes that its host resource group line is for an Azure VM only. The Azure buttons also start for an on-premises Super Host (its host resource group is *Not applicable*, which no longer counts as a value to fix).
- **Planning Console Azure buttons: new "4. Register providers".** **1. Create resource groups** now only creates (or finds) the resource groups; it no longer checks and registers the 13 resource providers every time. They have their own button, **4. Register providers**, since registering is needed once per subscription. It reads every provider's state with one `az provider list` call (it used to make 13 separate checks, about a minute even when all were registered), prints *already registered* (was *registered*) for those that are, registers only the rest (*registered now*), and warns if one can't be registered. **All 3** is now **All 4** and runs the steps in order 1-4.

## 2.2.07
- **Host Console guidance banner between steps 9 and 10** (yellow, no number, no buttons): *Once the node VMs are created, open the Hyper-V console of each node and complete the Azure Stack HCI OS installation. Set a password for the "Administrator" account that is long and complex - min 14 characters with complexity. Then proceed to the next step.* It is the step's `NoteAfter` text in `ALFHostConsole.ps1`, so other steps can get a banner the same way.
- **Node Console step 1 (Configure this node)** has three bullets: *Apply network settings*, *Create the 2nd local administrator account / set the password*, *Confirm data disks are initialized and ready for S2D pool. Caution!* (it was one sentence). Script 12 is unchanged.
- **Node Console disk warning window** is headed **DESTRUCTIVE DISK OPERATIONS!** (was *DESTRUCTIVE DISK CLEANUP*). The rest of the window is unchanged.
- **Script 12 checks the computer name before renaming.** Rerunning it on a node that already has its name no longer shows the red *Rename-Computer: ... the new name is the same as the current name* error; it prints *Computer name is already AzL2207Node1 - skipping the rename*. A rename still waiting for a restart is not repeated either. The closing line says what the restart is for (*the computer name change*, *the domain join*, or both), or *No restart is needed*. The optional domain join uses `JoinWithNewName` only when a rename is waiting for a restart.
- **Node Console Arc values: new *Current version* line** right above *Target version*, read from the installed OS so it is clear what is actually running: *Current version: Azure Stack HCI 24H2, OS build 26100.33822*, then the Azure Local solution versions that ship that OS build (*= 12.2611.1004.9/.10 or 12.2610.1004.54/.55/.57/.59*). The node does not store its solution version before deployment, and one OS build can belong to several versions, so every match is listed. The build table (`Get-ALFOsBuildSolutionVersions` in `ALFGuestStatus.ps1`) covers 12.2504 to 12.2611.1004.13 from Microsoft Learn *Azure Local release information*; an unknown build says so instead of guessing.
- **Target version list updated from Microsoft Learn *Azure Local release information* (checked 2026-12-22).** The Planning Console **Target solution version** and Node Console **Target version (next Arc run)** drop-downs now offer `12.2611.1004.13` (2026-12-17, December out-of-band security update) and `12.2610.1004.59` (2026-12-17) instead of `12.2611.1004.10` and `12.2610.1004.57`; the rest of the list (`12.2609.1003.7` down to `12.2605.1003.1003`) is still the newest revision of each release. The replaced revisions `12.2611.1004.12`, `.10` and `.9` now point to `12.2611.1004.13`, and `12.2610.1004.57`, `.55`, `.54`, `.50` and `.41` point to `12.2610.1004.59`, so **Check values**, Node Console **Apply**, the Arc values WARNING line and the Arc **Run** prompt name the newest revision. The help text, examples and script 14 comments use `12.2610.1004.59`; plans whose help text cites `12.2610.1004.57` get the new text when loaded (their saved value is kept, for Check values to flag).

## 2.2.06
- **Host Console step 10 says why a node is Not Synchronized.** When the scripts in the host's `C:\ISO` changed after the node's last verified delivery (for example after copying in a newer release), a third line names them: *Changed since: ALFGuestConsole.ps1 - run step 10*, or *Changed since: 8 files - run step 10* when more than two changed. The check is unchanged: Synchronized still means every delivered file matches the current host copy, so after any update run step 10 again. A node with no VM shows only *Absent*.

## 2.2.05
- **Admin Station Console step 4: Open Downloads Folder** appears to the right of **Download Windows Admin Center** once the installer is in Downloads (status *Done*). It opens File Explorer in the Downloads folder with the installer selected, ready to run. It stays hidden before and during the download.
- **Host Console step 10 (Prepare the nodes)** has four bullets: *Targets the VM names applied in step 9: ...*, *Confirm Hyper-V Time Synchronization is disabled*, *Copy configuration script files into C:\ISO of each VM*, *Use "C:\ISO\Launch-ALFNodeConsole.cmd" in each node VM (SConfig option 15 to get PowerShell prompt)*. The long list of copied files is gone from the card.
- **Host Console step 10 status is shorter:** two lines per node, *AzL2205Node1: Synchronized* (or *Not Synchronized*) and *Copies last verified: 2026-12-21 at 18:51*. The time is now the host's local time (it was the raw UTC timestamp). A node whose copies are out of date after a script update shows Not Synchronized with the time of the older copies; a node never verified (or a recreated VM) shows *never*; a node whose VM does not exist yet shows a single line, *AzL2205Node3: Absent*, as in step 9. The check itself is unchanged.
- **Host Console step 9 status lists every planned node**, like step 10: *AzL2205Node1: Running*, *AzL2205Node3: Absent*, one line per node with its Hyper-V state (Running, Off, Saved...) or Absent. It used to show only a count (*2 of 4 node VMs found*) until all the VMs existed. Needs attention while some are absent, Done when all exist.

## 2.2.04
- **Admin Station Console step 3** is titled *Configure Admin Station identity - ContosoADM1*, with the planned admin station name filled in by **Roll out scripts**.
- **Admin Station Console step 5 (Azure CLI) is a step card like steps 1-3:** **Run** and **Open script** on the right, and a status that detects whether the Azure CLI is installed and shows its version (*Azure CLI 2.x.y installed*, or *Not installed (optional)*). Run starts the new `08adm.Admin-InstallAzureCli.ps1` (delivered by Host Console step 8 with the other `*.Admin-*.ps1` scripts), which installs the Azure CLI with winget, stops with the version if it is already installed, and fails with the MSI link if winget is not available. The status check does not start `az`: it looks for `az.cmd` in the standard install folders or the machine PATH and reads the version from the Windows installed-programs entry. Step 5 is optional, so the header still counts only steps 1-3. The inline **Install Azure CLI (winget)** button is gone.
- **Admin Station Console step 4 downloads Windows Admin Center with BITS**, like the Host Console's VHDX and ISO downloads. **Download Windows Admin Center** starts a background BITS job from `https://aka.ms/DownloadWAC` into the user's Downloads folder, keeping Microsoft's file name (`WindowsAdminCenter2611.exe`). A status on the right shows *Not downloaded*, *Downloading* with the percentage and a progress bar, *Done* with the file name, or *Failed*. While the job runs the button reads **Stop download**. The job survives closing the console and is picked up again on the next start. The file is saved as `.download` and renamed when complete; anything under 50 MB counts as a failed download. If an installer is already in Downloads, the button asks before downloading again. There is no direct-download fallback: on failure the log shows the link to open in a browser.
- **Admin Station Console domain note:** *Wait until ContosoDC1 has been configured with AD and DNS before continuing.* now follows step 2 (it followed step 1) and checks the domain on every status refresh. It asks ContosoDC1 at its planned IP whether LDAP (389) and DNS (53) answer and whether its DNS has the planned domain's domain controller record. Yellow until then, grey once the domain is detected, with a second line saying what was found or what is missing. It never blocks a step. A DC that does not answer costs at most 0.3 seconds per check.
- **Microsoft NDIS Capture off on the lab switches:** script 03 (Host Console step 5) turns the Microsoft NDIS Capture switch extension off on InternalSwitchNAT and StorageSwitch. Hyper-V turns it on for every new switch, but the lab only needs it for packet captures. Running step 5 again also turns it off on switches created by an earlier release. To capture lab traffic later, set `$NdisCapture = $true` at the top of script 03 and run it again.
- **Host Console step 3 Open page** now opens Microsoft's [OS image tracking table](https://github.com/Azure-Samples/AzureLocal/blob/main/os-image/os-image-tracking-table.md) (every Azure Local solution version with its OS image download link) instead of the Azure portal's Azure Local *Get started* page. The link is `$AzureLocalPage` in script 01, which also opens it if `$AzureLocalIsoUrl` is ever blank.

## 2.2.03
- **Admin Station Console: three setup steps instead of one** (replaces the 2.2.02 step 1 card):
  - **1. Configure Admin Station tools** - *Install management tools (Hyper-V, Failover Cluster, AD, DNS, Group Policy)*. Followed by a yellow note: *Wait until ContosoDC1 has been configured with AD and DNS before continuing.*
  - **2. Configure Admin Station networking** - *Set static IP address, gateway, DNS*.
  - **3. Configure Admin Station identity** - *Change the computer name*, *Join the domain: contosolab.local* (the planned domain, filled in by **Roll out scripts**), *Restart*.
  - Each step runs one part of `08adm.Admin-Configure.ps1`, which gains `-Part Tools|Network|Identity` (the card shows it; the step runner accepts `-Part` only for 08adm). Without `-Part` the script still does all three, now in the order tools, networking, identity. The tools part does not need the domain controller.
  - Status is detected per step: installed features; IP, gateway and DNS (checked before the rename); computer name and domain membership, with *Restart required* after the join. Saved progress for the old single *Configure* step is not carried over; the new steps detect their state from the admin station.
- **Admin Station Console optional cards 4-6**, numbered after the setup steps and with no status: **4. Windows Admin Center** (A-mode and V-mode in one installer, only A-mode for Azure Local; **WAC 2611: what's new** and **Download Windows Admin Center**), **5. Azure CLI** (**Install Azure CLI (winget)**) and **6. Monitor the Azure Local deployment** (**Open deployment troubleshooter**). They replace the *Windows Admin Center and Azure CLI* panel and the *Watch the Azure Local deployment* card. The panel's box of copyable links is gone; when a browser cannot open, the log still shows the link.
- Script 04adm's closing message says the tools step can run before the domain controller is ready.

## 2.2.02
- **Admin Station Console step 1** is now titled *Configure this admin station - ContosoADM1 - (wait until the domain on ContosoDC1 has been created)*, with the planned admin station name filled in by **Roll out scripts**. Its text is three bullets: *Set networking*, *Install management tools (Hyper-V, Failover Cluster, AD, DNS, Group Policy)*, *Change the name, join the domain - Restart.* Script 08adm is unchanged.

## 2.2.01
- **Host Console step 1 text** is now three bullets: *Attempt optional time zone change (fall back to Eastern Standard Time if any failure)*, *Confirm Hyper-V capable - stops unless you type YES*, *Bring the 1 TB data disk online as F: and create F:\VMs*.
- **Host Console desktop shortcut:** step 1 (script 01) puts **ALF Host Console** on the desktop of the signed-in account. It opens `Launch-ALFHostConsole.cmd` in `C:\ISO` (which asks for administrator rights), so the console is easy to reopen, for example after the Hyper-V restart. It is made before the Hyper-V check and refreshed each time step 1 runs; if it can't be made, step 1 warns and carries on.
- **Host time-zone fallback:** script 01 now tries Eastern Standard Time when the planned time zone can't be set for any reason (an unknown ID, a lookup failure or a Set-TimeZone failure), not only for an unknown ID. If Eastern can't be set either, it warns and carries on. The guest scripts (06dc, 08adm, 12) are unchanged.
- **Host Console step 8** is now titled *Copy files into ContosoDC1 and ContosoADM1 virtual machine folders* (the planned VM names) and its text is three bullets: *Confirm Hyper-V time sync disabled*, *Copy consoles and files into C:\ISO*, *Add ALF DC Console & ALF Admin Console shortcuts to all users' desktops*. Messages that pointed to "step 8 (Copy scripts)" now say "step 8 (Copy files)".
- **Optional evaluation VHDX on the admin station:** step 8 has a checkbox, unticked each time the console opens, *Copy the Windows Server 2025 evaluation VHDX (from step 2) into C:\ISO in ContosoADM1*. Ticked, **Run** passes `-CopyServerVhd` to script 05 (the card's script line shows it), which copies the VHDX into the admin station's `C:\ISO` after its scripts and shortcut. The checkbox is locked while a step runs. Script 05 run by hand copies it only with `-CopyServerVhd`. `Copy-VMFile` runs without `-Force`, so a VHDX already in the VM is skipped instead of copied again; a missing VHDX on the host or a failed copy warns and step 8 carries on.

## 2.2.00
- **Planning Console sections:** section 2 is now only the Super Host and is titled *2. Super Host - Azure VM or on-premises Hyper-V host. This will host the VMs used in this lab* (host size, resource group, VM name, available vCPUs, RAM, RAM reserve, create-VM command, administrator account). The DC, admin station and node vCPUs/RAM and the number of nodes moved to a new section *4. Lab VMs - domain controller, admin station and Azure Local nodes* (blue, building the lab). The old sections 4-8 are now 5-9: Azure Local cluster, Active Directory, Nodes, Azure portal deployment wizard, Admin station. Plans saved by older versions are moved into the new layout when loaded, with their values kept and help text that names a section renumbered.
- **Sizing options:** three buttons beside the cluster identifier. **2-Node Azure Local Fast Track - no customization** (green) sets its recorded values (as shipped Standard_D32s_v5, 32 vCPUs, 128 GB, 8 GB reserve, DC 2/2 GB, admin 4/8 GB, 2 nodes at 24 vCPUs/36 GB) and locks the 11 sizing rows, asking first if it would change your values; its title follows the recorded number of nodes. **Azure Local starter template - guided customization** (yellow) sets its recorded values (as shipped, the new-plan defaults on Standard_D48als_v7; asking first, No keeps yours) and leaves them editable with the lab minimums and recommendations, and picking a built-in or refreshed Azure size fills in its SuperHost RAM and caps Available vCPUs at its maximum. **Let's get crazy!! - no guardrails** (red) drops the lab minimums, recommendations and SKU RAM match in the Planning Console and in scripts 00, 04dc, 04adm and 10; guests must still fit the SuperHost RAM and vCPUs, and the real host is still checked before VMs are created. A new plan opens with no option chosen: all three buttons show a light tint (pale green, yellow, red), the Fast Track values are filled in and locked, and the sizing summary asks you to choose. The chosen button is a strong shade of its color (dark green, amber, dark red) with white text and the other two turn grey. The choice is saved as `SizingMode` in `LabValues.json` (blank until chosen; the scripts then use the starter-template checks) and rolled out as `{{SizingMode}}` in `ALFGuestSizing.ps1`. Plans saved before 2.2.00 open with the starter template and keep their values.
- **Recording the Fast Track and starter values:** right-click either button and choose **Save current sizing as the ... values**, **Reset the ... values to the built-in values** or **Open SizingPresets.json**. The values are kept in the new `SizingPresets.json` beside the Planning Console (shipped in the zip, not rolled out) and apply to every plan opened with it. They must pass the starter-template checks and use a built-in size or Custom (on-premises); a missing file, or an option that fails the checks, uses the built-in values with a warning in the log.
- **Host size and Region:** the Planning Console's **Refresh Azure sizes** and the **Azure CLI - create host VM** command now use the plan's **Region** (section 5), like script 00. Before, both were fixed to southcentralus, so a plan for another region could list sizes that region doesn't offer, and the copyable command created the host in southcentralus while script 00 used the Region. Sizes read for one subscription and region are not reused after either changes. Plans saved by older versions get `--location "{{ArcRegion}}"` in the command when loaded.
- **Built-in host sizes:** the Host VM size list now includes 27 Intel sizes with 16-48 vCPUs and 96-256 GiB RAM, without signing in to Azure: Dsv4-Dsv7 D32s/D48s, Dlsv5-Dlsv7 D48ls, Esv4-Esv7 E16s/E20s/E32s, and Ebsv5/Ebsv6 E16bs/E32bs. Microsoft Learn documents each with nested virtualization supported, Premium SSD, Generation 2 and no local temp disk. Their documented maximum vCPUs and RAM are checked offline like the D48als_v7 default (for example Standard_E32s_v5 requires SuperHost RAM 256). Refreshed sizes are added to the list. Regional availability, quota and reduced vCPU counts are still checked by Azure.
- **Node Console:** removed **Open scripts folder** (Azure Local nodes have no File Explorer) and **Deployment troubleshooter**. The DC and Admin consoles keep **Open scripts folder**, and ADM1 keeps its deployment troubleshooter, which runs its checks on the nodes remotely.
- Host Console step 10 no longer copies `AzureLocal-DeploymentTroubleshooter.ps1` to the nodes (seven verified files instead of eight). On a node prepared by an older release it deletes that leftover copy from `C:\ISO` before copying (never a NodeFiles extra of the same name).
- Bundled cluster identifier 2200; retain same-role v2.1.13 progress and node overrides.

## 2.1.13
- `12.Node-Configure.ps1` is now safe to run by hand (without the Node Console). Before it changes anything, it lists the data disks and old storage pools and marks each disk *already empty* or *HAS DATA - will be erased*. If anything would be erased, it plays a warning sound, shows a red **STOP** banner naming this computer and the node, and asks you to type `ERASE`. Anything else cancels with nothing changed. A fresh node whose data disks are all empty continues without asking.
- Script 12 always refuses to run on a node that already belongs to a cluster (or when cluster membership can't be checked), even from the console, so a deployed cluster's storage can't be erased by a rerun.
- The Node Console passes its red STOP-window confirmation to script 12 (`-DiskEraseConfirmed`, accepted only for script 12), so you are not asked twice. Disks or pools that appear after the safety check are left alone.
- Bundled cluster identifier 2113; retain same-role v2.1.12 progress and node overrides.

## 2.1.12
- ADM1 deployment troubleshooter: the **Monitor progress** status box is taller (190 instead of 150), and so is the summary next to it. The heading, reason and advice of **Deployment completed**, **Possibly stalled**, **Quiet - keep watching** and **Not started on this node** now fit without a scrollbar. Each new check also scrolls the box back to its heading, so a longer message (for example a stall right after a node restart) never hides the heading. The file list and log tail below give up the 40 pixels.
- Bundled cluster identifier 2112; retain same-role v2.1.11 progress and node overrides.

## 2.1.11
- ALF Admin Console (adm1) and DC console: new **1920 x 1080 display** button next to **1600 x 900 display**. Both test the mode with Windows before applying it and only change the current desktop session; RDP/VMConnect enhanced sessions still show the *choose it in the connection client* warning.
- The display button that matches the current desktop size turns **blue** (white text); the other one goes back to normal. The highlight follows the real desktop size, so it also updates when the size is changed some other way and is not blue when neither size is in use.
- New **Turn off display: 2 hours** button: sets *Turn off the display* in the active power plan to 2 hours, plugged in and on battery (`powercfg /change monitor-timeout-ac 120` and `monitor-timeout-dc 120`), so the screen no longer goes dark after a few minutes. It reads the value back, logs the old value, and turns blue while the timeout is 2 hours. It does not change the screen saver, the lock-screen policy or RDP idle limits. The three buttons are hidden on nodes.
- Versioning: from now on the last part has two digits (see the top of this file). The release first published as 2.2.0 is listed below as 2.1.10.
- Bundled cluster identifier 2111; retain same-role v2.2.0 (2.1.10) progress and node overrides.

## 2.1.10 (first published as 2.2.0)
- ADM1 deployment troubleshooter: the **Node** box is about 10 characters wider (290 instead of 210), so a planned name and IP address such as `AzL2200Node1 - 192.168.44.51` is no longer cut off. The window now opens 1080 wide (still shrunk to fit the screen) so the connection bar stays on one row.
- **Connect by** now defaults to **Name** instead of IP address. Before the nodes join the domain, click **Trust nodes...** once (it already adds both names and IPs) and sign in as the node's local administrator; if this admin station cannot find a node by name, pick **IP address**. The tooltips, remoting hints and **Where are the logs?** say the same.
- **Check every 60 seconds** is now on by default. Automatic checks wait for the first **Connect and check** and pause if the sign-in is missing, so the window never asks for a password on its own; the box stays ticked.
- Shipped as version 2.2.0 with bundled cluster identifier 2200 before the two-digit versioning rule; it is the release between 2.1.9 and 2.1.11. Same-role v2.1.9 progress and node overrides are retained.

## 2.1.9
- Planning Console: **Each Azure Local node RAM** is now *recommended* 36 GB instead of a hard minimum. A lower value is allowed for testing: the row shows **Below recommended**, the live sizing summary turns amber with a *below the recommended 36 GB* warning, and **Check values**, saving, host-command copying and rollout are no longer blocked. Below 32 GB the warning also says this is under Microsoft's documented Azure Local minimum of 32 GB per machine. Script 10 shows the same warning when it creates the node VMs. RAM must still be a positive whole number and fit the SuperHost budget.
- The row label is now *Each Azure Local node RAM (GB, recommended 36)*. Plans saved by older versions get the new label and help text when loaded and keep their RAM value.
- Bundled cluster identifier 2109; retain same-role v2.1.8 progress and node overrides.

## 2.1.8
- ADM1 deployment troubleshooter: realigned the **Monitor progress** status colors. **Progressing** is now light green (`#90EE90`) with dark green text, because white text is hard to read on light green. **Deployment completed** is now dark green (`#107C10`, the old Progressing color) with white text, and the whole window turns green (`#6BBF59`, pale green tabs) instead of orange. Gray (not checked, could not connect, not started on this node), amber **Quiet - keep watching** and red **Possibly stalled** are unchanged. **Where are the logs?** now says the window turns green.
- Bundled cluster identifier 2108; retain same-role v2.1.7 progress and node overrides.

## 2.1.7
- ADM1 deployment troubleshooter: **Monitor progress** now recognizes a deployment that has finished successfully. When the newest `CloudDeployment*.log` reports `Status of 'FullCloudDeployment' is 'Success'` (or `Status of step '0 - Deploy Azure Stack HCI' is 'Success'`) and then `Action plan 'CloudDeployment' completed.`, the verdict becomes orange **Deployment completed** and the whole window turns orange, instead of amber **Quiet - keep watching** or red **Possibly stalled** while the logs stay quiet for good. The verdict says to confirm Succeeded on the Deployments page in the Azure portal and that **Check every 60 seconds** can be turned off. The summary and saved report quote the success line. A non-Success status, `completed with errors`, a validation-only action plan or anything that starts after it keeps the normal verdict. The window returns to its normal colors when another node is checked or the connection fails.
- The node snapshot now reads the last 400 lines of the newest CloudDeployment log and keeps the last 30 status lines, so the success is still found after summary lines have pushed it out of the last 60 lines shown. It still only reads.
- **Where are the logs?** has a new **How a finished deployment looks** section with the success lines to look for.
- Bundled cluster identifier 2107; retain same-role v2.1.6 progress and node overrides.

## 2.1.6
- Deployment troubleshooter: new **Node context** check **Time synchronization (w32tm)** in `AzureLocal-DeploymentTroubleshooter.ps1`, so it appears in the node's own troubleshooter window and in the ADM1 troubleshooter's **Guided checks** (where **Run on node** can run it remotely). It shows the Windows Time service, `w32tm /query /source`, `w32tm /query /status /verbose`, `w32tm /query /peers` and the configured type/NTP servers, then compares the node clock with every domain controller using `w32tm /monitor` (with a fallback to `w32tm /monitor /computers:<source>` when the domain controllers can't be listed from a remote session, or for a node that is not in the domain yet) and takes three `w32tm /stripchart` samples against the time source. The explanation says what healthy looks like (source ContosoDC1 once joined, Leap Indicator 0, a recent last sync, offsets under one second) and what the common errors mean. The check only reads; it never resyncs or changes Windows Time settings.
- ADM1 troubleshooter **Where are the logs?** has a new **Clock and time sync** section that explains why clock drift breaks Azure sign-in and Arc and points to the new check, `w32tm /query /status /verbose` and `w32tm /monitor`.
- Bundled cluster identifier 2106; retain same-role v2.1.5 progress and node overrides.

## 2.1.5
- Fix for Arc registration failing with `Given TargetSolutionVersion : 12.2610.1004.55 is not valid`. Microsoft re-released the October 2026 build as `12.2610.1004.57` (and November as `12.2611.1004.10`), and Arc only accepts the newest revision of a release. The target-version drop-downs in the Planning Console and Node Console now list only the newest revision of each supported release: `12.2611.1004.10`, `12.2610.1004.57`, `12.2609.1003.7`, `12.2608.1003.9`, `12.2607.1003.73`, `12.2606.1003.205` and `12.2605.1003.1003`.
- Known replaced revisions (for example `12.2610.1004.55`, `.54`, `.50`, `12.2611.1004.9`) are now caught before Arc runs. **Check values** in the Planning Console marks them as a problem and names the newer revision. In the Node Console, **Apply** offers to switch to the newer revision, the Arc values panel shows a WARNING line, and **Run** for Arc asks before it uses a replaced version.
- Script 14 explains the error when Arc rejects the target version: it tells you to pick the newest revision in the Node Console (or fix it in the Planning Console and roll out again) and run the script again. The help text and examples now use `12.2610.1004.57`; plans saved by older versions get the updated help text when loaded.
- New **Remove** button next to **Apply** under **Target version (next Arc run)** in the Node Console. It removes the target version on that node only, on the fly: the next Arc run sends no version and script 14 shows the list of available versions to pick from, even when the Planning Console pinned one (no need to change the plan and roll out again). The Arc values panel shows `(removed on this node - choose when the script runs)`. **Apply** (blank or a version) undoes it. It is saved in that node's state and is disabled while a step is running.
- Bundled cluster identifier 2105; retain same-role v2.1.4 progress and node overrides.

## 2.1.4
- Node Console: **Configure this node** (step 12, which removes storage pools and clears eligible data disks) now opens a much louder warning than the old yellow-exclamation box: a **STOP** window with a red frame and banner that flashes about once a second, a stop sign, the name of the node that will be erased and a warning sound. The safe choice is now the default: **Cancel - keep my disks** is selected, and Enter, Esc or closing the window cancel without running anything (the console log says no disks were changed). Only the red **Erase disks and configure** button starts the step. If the red window can't open, a standard Stop-icon warning with **No** as the default is shown instead.
- Bundled cluster identifier 2104; retain same-role v2.1.3 progress and node overrides.

## 2.1.3
- Admin Console (ADM1): new **Watch the Azure Local deployment** card with an **Open deployment troubleshooter** button. It opens `ALFDeploymentTroubleshooter.ps1`, a new window that connects to a node with PowerShell remoting (by IP, as the node's local administrator) and helps you find the deployment logs and tell whether the deployment is progressing or stalled. **Monitor progress** lists the newest files in `C:\CloudDeployment\Logs`, shows the end of the newest one, and gives a green/amber/red verdict (Progressing, Quiet - keep watching, Possibly stalled) that compares checks over time; it can re-check every 60 seconds, open the log folder and save a report. **Where are the logs?** explains each log location and the signs of a real stall. **Guided checks** reuses the checks from `AzureLocal-DeploymentTroubleshooter.ps1` with their explanations; only checks that read and finish on their own can be run remotely, and any check can be copied. **Trust nodes...** adds the planned node IPs to the admin station's WinRM TrustedHosts after asking. Nothing on the nodes is started, stopped or changed.
- Host Console step 8 (script 05) now also copies `ALFDeploymentTroubleshooter.ps1` and `AzureLocal-DeploymentTroubleshooter.ps1` to `C:\ISO` on the admin station and stops if either is missing from the rollout.
- Bundled cluster identifier 2103; retain same-role v2.1.2 progress and node overrides.

## 2.1.2
- Host Console: the line under the title now shows a **Hyper-V capable** badge between the free space and the scripts folder, so you can see straight away whether this SuperHost can run the lab. Green **Yes** means the VM size offers nested virtualization (or Hyper-V is already installed); red **No** means the Azure VM size can't run Hyper-V and must be resized before building anything; amber **Unknown** means the settings couldn't be read (for example virtualization-based security is running). Hover over the badge for the reason. **Refresh status** runs the check again.
- Host Console: opening the console and **Refresh status** no longer flash a blue "Collecting data..." progress bar in the PowerShell window behind it. The step 2 (Hyper-V) status now checks the Hyper-V service first and skips the slow Windows feature lookup once Hyper-V is running, so the console opens faster on a built SuperHost. Before Hyper-V is running the lookup still happens, without the bar.
- **Target solution version** (Planning Console) and **Target version (next Arc run)** (Node Console) are now drop-down lists of the supported Azure Local versions, newest first (`12.2611.1004.9` down to `12.2605.1003.1003`, from the Microsoft Learn page *Azure Local release information*). The boxes stay editable, so a newer version can still be typed; the blank item keeps the old behavior (pick from a list on the node when Arc runs). A typed or saved version that isn't in the list is added to it. The help text now cites supported versions instead of the out-of-support `12.2604.1003.1006` and `12.2602.1002.501`; older plans get the updated text when loaded.
- Bundled cluster identifier 2102; retain same-role v2.1.1 progress and node overrides.

## 2.1.1
- Planning Console: new **Number of Azure Local nodes** row (2 to 16, default 2) just above the node rows, so SuperHost RAM and vCPUs are budgeted for the planned nodes at the start. The live summary starts with the count (for example *3 nodes: ...*); at the default sizes, 3 or more nodes show INVALID LAB SIZING on the default 96 GB host, and the message points to this row or Host Console step 9. Plans from 2.1.0 and older gain the row (value 2) before the node vCPUs.
- **Check values** requires the node IP range to hold one address per planned node.
- Host Console step 9 and scripts 10 and 11 start with the planned count until a step 9 selection is applied; names after NodeName2 continue the numbering (for example `AzL2101Node3`). A saved step 9 selection still wins, and script 10 still checks the budget for the count actually chosen.
- **SuperHost available vCPUs** may now be 12 to 19 for testing (for example a 16-vCPU host). It shows an amber *below the recommended 20* performance warning in the Planning Console, script 00 and scripts 04dc, 04adm and 10 instead of blocking. 20 stays the default and recommended value; 11 or fewer is still blocked, and **Refresh Azure sizes** lists sizes with at least 12 vCPUs. Older plans get the updated "(min 12, 20 recommended)" label and keep their value.
- **Roll out scripts** now always uses this release's scripts. If a saved plan's **Template folder** holds scripts from another release (for example a plan copied from a 2.1.0 folder), the Planning Console switches to its own folder and `Rollout` subfolder when it loads and logs a note; a custom rollout folder is kept. A rollout from a folder with mixed-release scripts is blocked with the file name and version instead of only warning, so older scripts (such as the 2.1.0 20-vCPU minimum) can't be rolled out by a newer Planning Console.
- Domain controller step 2 (script 07dc) no longer asks for a DSRM password. The lab never uses Directory Services Restore Mode, so the script sets a random 32-character password (upper, lower, digit and symbol) that is never shown or saved. It can be reset later with `ntdsutil` if ever needed.
- The Azure Local ISO download now keeps Microsoft's file name (for example `AzureLocal24H2.26100.32230.LCM.12.2609.0.3009.x64.en-us.iso`) instead of renaming it to `AzureLocal-<release>.iso`. Scripts 01 and 10 and Host Console step 3 read the name from the `aka.ms/hcireleaseimage/<release>` link before downloading; a browser download into `C:\ISO` keeps its name too. If the name can't be read, `C:\ISO\AzureLocal-<release>.iso` is used as before, and an ISO already saved under either name is still reused. Plans saved by 2.1.0 get the updated help text for **Azure Local image release**.
- Host Console step 1 (script 01) now first checks that the SuperHost can run Hyper-V, i.e. that its Azure VM size offers nested virtualization. If the CPU clearly has no virtualization extensions, it says so, suggests resizing the VM (**Refresh Azure sizes** lists suitable sizes) and stops before touching the disk unless you type YES. When the settings can't be read (for example virtualization-based security is running) it warns and continues; once Hyper-V is installed the check passes. The Host Console flags the step 1 card and logs a warning on start, and script 02 uses the same check instead of `Get-ComputerInfo`, whose Hyper-V requirement fields are always blank inside an Azure VM.
- Bundled cluster identifier 2101; retain same-role v2.1.0 progress and node overrides.

## 2.1.0
- Planning Console: new **Azure Local image release** row (2601 to 2611, default 2608). Scripts 01 and 10 and the Host Console download `https://aka.ms/hcireleaseimage/<release>` to `C:\ISO\AzureLocal-<release>.iso`, and reuse an ISO already in `C:\ISO` for the same release. A release that is not published yet (such as 2611) fails the download visibly instead of being used.
- Planning Console: new optional **Target solution version** row, passed to Arc registration (script 14) so a lab can roll forward without a different ISO. Blank keeps the pick list on each node; the Node Console **Target version (next Arc run)** box still overrides it per node. Plans from 2.0.23 and older gain both rows after the cluster name.
- Nodes: Host Console step 10 delivers `AzureLocal-DeploymentTroubleshooter.ps1` (eight verified files), and the Node Console has a **Deployment troubleshooter** button that opens it in its own window. The troubleshooter has a version stamp, ASCII-only text, and a window that fits a 1024 x 768 node display.
- Admin station: the ALF Admin Console has an optional **Windows Admin Center and Azure CLI** panel with **WAC 2611: what's new**, **Download Windows Admin Center** (`https://aka.ms/DownloadWAC`) and **Install Azure CLI (winget)**. If winget is missing, the Azure CLI MSI link is shown instead; if a link cannot open, it is shown for copying. 08adm points to the panel when it finishes. The admin setup status is unchanged.
- Host Console step 9: new **Number of nodes** list (2 to 16, default 2) with one name box per node; new boxes are pre-filled with the next free node number. Scripts 10 and 11 create and prepare every applied node, and node N gets the Nth address of the planned node IP range. **Apply node names** refuses more nodes than that range holds (9 with the default `.51 - .59`), and script 10 checks the host RAM/vCPU budget for the chosen count before creating any VM (the default 96 GB host fits 2 nodes). Saved 2-node selections keep working unchanged.
- Bundled cluster identifier 2100; retain same-role v2.0.23 progress and node overrides.

## 2.0.23
- Rename the Node Console **Next run** box to **Target version (next Arc run)**. Behavior is unchanged: Apply saves the override only on that node, and it is used the next time Arc runs.
- Show the Azure Local version format under the box (`12.YYMM.Build.Revision`, e.g. `12.2610.1004.50`, `12.2602.1002.501`) and a part-by-part tooltip, with a pointer to the Microsoft Learn page *Azure Local release information* for releases newer than the examples. The details panel stays visible without scrolling at 1024 x 768.
- Explain the same convention in script 14's LEARN notes, the README and the invalid-version message, replacing the unpublished example `12.2602.1002.10` with published versions.
- Bundled cluster identifier 2023; retain same-role v2.0.22 progress and node overrides.

## 2.0.22
- Roll out the planned domain: 07dc, 08dc, 08adm, 09dc and 12 now use **Management - Domain** and a new **Domain NetBIOS name** value instead of fixed `contosolab.local` / `CONTOSOLAB`. Older plans gain the NetBIOS row from the domain's first label; **Check values** flags an OU path outside the planned domain.
- Fix applying Host Console node names a second time: pass a typed .NET null backup path to `File.Replace` in `ALFNodeSettings.ps1`, matching the 2.0.20 guest-state fix.
- Script 15 accepts only listed policy numbers once each; `0` no longer selects the last policy.
- Stop marking DC/Admin Public Desktop shortcuts as Internet-zone files; rename a guest-console variable that shadowed PowerShell's automatic `$args`.
- Block rollout when a password contains a single quote, which would break the generated script string.
- Reset the starter plan to the shipped defaults (D48als_v7, 20 vCPUs/96 GB, identifier 2022); correct the guest-sizing comments in scripts 00/01.
- Make the time-zone, launcher-encoding and node-selection tests run from a clean checkout without a `Rollout` folder; retain same-role v2.0.21 progress and node overrides.

## 2.0.21
- Remove automatic DC/Admin resolution changes when opening the console. Keep the optional 1600 x 900 display button, supported-mode checks and manual-request warnings.
- Add a manual-only invocation regression, retain same-role v2.0.20 progress and node overrides, and refresh the matching rollout without changing private planning values or Public Desktop shortcuts.

## 2.0.20
- Fix guest-console state saves when a state file already exists: pass a typed .NET null backup path instead of ordinary PowerShell `$null`. This removes the "Replace ... path is not of a legal form" launch/recording failure, including DC step 2.
- Retain atomic replacement, prior progress, node-local target overrides, Public Desktop shortcuts and display behavior. Add an existing-DC-state regression, accept same-role v2.0.19 state and refresh matching rollout without changing private planning values.

## 2.0.19
- Add a compact just-in-time target-version override in each Node console. Apply saves locally beside progress for the next Arc run; blank restores the delivered script default. Validate numeric version syntax, block unapplied/busy edits, pass a named argument only to Arc, and retain same-role v2.0.18 state with atomic writes.
- Put DC/Admin launcher shortcuts on Public Desktop so local and domain accounts share them, while retaining elevation prompts and existing personal links.
- Try 1600 x 900 when a DC/Admin console opens, reusing supported-mode/verification and client-controlled-session safeguards. Startup failures are logged without repeated dialogs; nodes, logon behavior and time settings remain unchanged.
- Update focused persistence/forwarding/public-shortcut/display cases and refresh the matching rollout without changing private planning values or publishing.

## 2.0.18
- Show copyable Arc registration inputs below the Node Arc card, read from the delivered script: actual machine, tenant, subscription, resource group, region and target solution version.
- Show current NTP/domain time source and synchronization status beside the Arc values using only `w32tm /query /status`. Refresh both panels with status; report inspection/query failures without changing registration, time configuration or step completion.
- Retain compact DC/Admin/Node flow and same-role v2.0.17 execution metadata; add focused read-only input/query/layout cases and refresh the matching rollout without changing private settings.

## 2.0.17
- Fix garbage before `@echo off` by removing UTF-8 BOMs from all CMD launchers and writing future CMD rollout as ASCII; retain UTF-8 for PowerShell/text and reject non-ASCII CMD templates instead of corrupting them.
- Treat absence of a non-primordial storage pool as the expected pre-deployment state. Prepared RAW disks now report ready for cluster pooling; actual existing pools, unready disks and genuine storage-query failures retain their safeguards.
- Add focused encoding/storage regressions, retain same-role v2.0.16 execution metadata and refresh matching rollout without changing saved/private settings.

## 2.0.16
- Simplify guest consoles to runnable setup cards (DC 4, Admin 1, Node 2), short descriptions and a handoff note, using the Host Console layout and green/blue status theme.
- Replace student confirmation with read-only configuration detection; keep restart/error indicators, process identity and execution receipts. Old confirmations are ignored, and incomplete prerequisites warn rather than gate progress.
- Detect generated node name/IP overrides and Arc bootstrap plus connected-agent target. Protect existing cluster storage from destructive setup reruns; optional AD OU/account creation is not claimed complete.
- Add an optional 1600 x 900 current-session display button on DC/Admin with supported-mode testing and client-controlled/unsupported warnings.
- Deliver/hash-check the new status/display helpers, add focused mock/layout cases and refresh matching rollout while preserving saved/private values and both desktop shortcuts.

## 2.0.15
- Add ALF Admin Console.lnk to the local Administrator desktop inside the planned admin station during host script 05 delivery, targeting C:\ISO\Launch-ALFAdminConsole.cmd.
- Reuse a shared shortcut helper for DC/admin while preserving the existing DC destination, launcher and description. Retry refreshes shortcuts without guest configuration; failures warn and temporary host shortcuts are cleaned up.
- Add focused DC/admin delivery and cleanup cases; preserve saved planning values, sanitized starter settings and compatible guest progress while refreshing matching rollout files.

## 2.0.14
- Make the host script 01 time-zone change optional, including Host Console step 1 with -DiskOnly. Any unavailable requested ID falls back to Eastern Standard Time; missing Eastern or lookup/set failures warn and continue. Actual disk/folder errors still fail normally.
- Apply the same general fallback to DC, admin-station and node configuration, replacing the Manitoba-only rule. Preserve the requested plan value, time-synchronization settings and student progress.
- Add mocked host/guest fallback cases and host -DiskOnly continuation checks; update guidance and matching rollout files.

## 2.0.13
- Place Host VM size (SKU) first in Planning Console section 2, including after plan migration/reload. Preserve the other fields' relative order and all selected values.
- Include the Custom (on-premises) option from the update below; retain manual CPU/RAM planning and safe Azure-host creation guards.

## 2.0.12
- Add Custom (on-premises) to the host-size selector, retaining it through Azure-size refreshes and plan reloads. Custom CPU/RAM is entered manually without Azure SKU ceilings or memory matching; existing minimums, guest budgets, reserve and actual host checks remain enforced.
- Mark the Azure host-creation command not applicable and prevent copying it for custom hosts; script 00 refuses this mode before Azure sign-in or resource creation. Other Azure cluster prerequisites and Azure-host behavior are unchanged.
- Preserve saved selections and guest progress, add focused custom-sizing cases and refresh matching rollout files.

## 2.0.11
- Move both Node IP range bounds and both Cluster resources range bounds from Planning Console section 3 (Lab network) to section 6 (Nodes), placed together after the node names.
- Preserve saved addresses, placeholder keys and subnet/range checks. Refresh matching release/rollout files without retargeting student settings; keep existing guest progress compatible.

## 2.0.10
- Add editable SuperHost RAM (96-GB minimum/default), host RAM reserve (16-GB default), and guest CPU/static-RAM allocations: DC 2/2 GB, admin 2/4 GB, each of two identically sized nodes 12/36 GB. Increase allocations within the host budget; missing fields migrate without retargeting saved plans.
- Show a live planning budget. Default 28 guest vCPUs share 20 host vCPUs with a warning; default guests use 78 GB and leave 18 GB for the host. Enforce guest minimums, individual guest CPU limits, RAM reserve and known Azure SKU-memory consistency while keeping CPU-support metadata advisory.
- Apply selected sizing in scripts 04dc, 04adm and 10; check actual host capacity before provisioning. Script 00 validates the whole budget before creating resources. Existing VMs are not resized automatically; Azure Local node creation now defaults to 12 instead of 8 CPUs.
- Add focused budget/migration/host-capacity cases, preserve prior guest-console state compatibility and refresh v2.0.10 rollout.

## 2.0.9
- Add a local Administrator desktop shortcut inside ContosoDC1 during host script 05 delivery, pointing to C:\ISO\Launch-ALFDCConsole.cmd. Repeat delivery refreshes it without running DC configuration; shortcut failures warn and temporary host files are cleaned up.
- Include the guest-theme update below, preserve same-role v2.0.7/v2.0.8 progress and retain all student values while refreshing matching release/rollout files.

## 2.0.8
- Match DC, Admin Station and Azure Local Node consoles to the Host Console: blue headings/version badge, white step cards, numbered blue indicators turning green only after student confirmation, a separate status column and aligned action buttons.
- Use the Host Console's blue running, green confirmed, amber check-result and red failure status colors. Keep result labels, learning/check instructions, explicit confirmation, prerequisite gating and restart-aware execution unchanged.
- Retain the v2.0.7 progress schema for the appearance-only update. This update is included with the v2.0.9 shortcut change rather than published separately.

## 2.0.7
- Fix overstrict host CPU validation: allow the requested 20 vCPUs on Standard_D48als_v7 using its documented 48-vCPU maximum, without requiring a live SKU refresh. Missing or unlisted reduced-core metadata now produces a warning rather than blocking planning, command copy or rollout.
- Retain positive whole-number and maximum checks. Nondefault SKUs need metadata to establish their maximum; never silently replace 20 with the full count. Script 00 follows the same policy and Azure remains authoritative for CPU-option support, capacity and quota during creation.
- Invalidate stale discovery context after failed refreshes; show requested/max counts separately from support warnings. Add focused regression cases and preserve student selections while incrementing release metadata.

## 2.0.6
- Disable Hyper-V Time Synchronization when creating the DC, admin station and both Azure Local nodes; keep Guest Service Interface enabled. Windows Time guest settings are not replaced: unjoined guests retain their configured source and domain members follow the domain hierarchy unless overridden by policy.
- Apply the same setting to existing DC/admin VMs during host step 8 and selected nodes during host step 10. Existing nodes encountered by creation script 10 also receive the integration setting without recreation.
- Correct time-source guidance; distinguish optional display time zones from synchronization and note the DC's upstream source still needs verification. Preserve student names/settings and increment release stamps to 2.0.6.

## 2.0.5
- Make time-zone changes optional in DC, admin-station and Azure Local node configuration. Unavailable Manitoba Standard Time falls back to Eastern Standard Time; if lookup or setting fails, print a warning and continue configuring the guest.
- Empty/unfilled values are skipped and already-selected zones are left alone. Other configuration errors still fail normally. Update guest guidance and add mocked regression cases for all three roles.
- Retain the requested time-zone value and other student settings; increment release metadata and refresh rollout.

## 2.0.4
- Fix Host Console step 10 falsely detecting duplicate destinations in the normal five-file node delivery with zero extra files. The copy list contains hashtables: group by each entry's Dest value explicitly, not by a named property.
- Real destination collisions remain blocked, case-insensitively, and now identify the conflicting guest path and source files. Add regression cases for normal delivery, unique extras and actual launcher collisions.
- Preserve student selections, IPs and sizing settings; increment all release stamps and regenerate rollout.

## 2.0.3
- Add section 2 **Host VM size (SKU)** selector with **Refresh Azure sizes**, plus **Available vCPUs**, defaulting to Standard_D48als_v7 and 20. Validate maximum and supported reduced counts against subscription/region SKU metadata before rollout or copying the create command.
- Parameterize the section 2 CLI command and script 00 with these selections. Script 00 retains the plan's ArcRegion and validates that region independently; the copyable command remains in South Central US.
- Azure discovery filters for nested virtualization, Premium SSD, at least 80 GiB RAM and no temporary local disk. Quota/capacity remain separate checks and the base VM price is unchanged by constrained cores.
- Preserve saved student identifiers and values on upgrade; older plans receive missing sizing fields. Update release metadata to 2.0.3.

## 2.0.2
- Clarify step 10 with the applied destination VM names, guest folder and exact node console filenames. The launcher uses the shared `ALFGuestConsole.ps1` in Node mode.
- Fail node preparation on missing/stopped VMs, guest sign-in/adapter/copy errors or failed guest hash verification; summarize success/failure by VM. Mark Prepare done only from verified-delivery receipts, not host-side generated files. Invalidate receipts for recreated VMs or changed source scripts.
- Add two editable node-name fields and **Apply node names** to Host Console step 9. The host-local selection persists across console restarts and is shared by creation, preparation, status checks and generated per-node configure scripts.
- Keep the original Planning Console plan, cluster identifier and node IP ordering unchanged. Applying names does not rename/delete existing VMs or add nodes to an existing cluster.
- Validate distinct Windows-compatible names, block unapplied edits and changes during a host step, and prevent old node-run history from completing a different selected pair.
- Update release stamps to 2.0.2 and include `ALFNodeSettings.ps1` in rollout. Preserve saved student values when upgrading.

## 2.0.1
- Add graphical **Domain Controller**, **Admin Station** and **Azure Local Node** guest consoles with educational ordered steps, prerequisite checkpoints, explicit run/confirmation actions and persistent restart-aware progress. All roles attempt WPF; Server Core compatibility remains a guest-VM trial, with a clear error if GUI components are absent.
- Rollout includes the shared guest console/step runner and three launchers. Host steps 05 and 11 deliver the correct role launcher and scripts; host console handoff text is updated. Guest delivery no longer unblocks node files or recommends an execution-policy bypass.
- Add **Azure CLI - create host VM** immediately after **Azure VM name** in Planning Console section 2: Standard_D48als_v7 in southcentralus, using the plan's subscription, host resource group, VM name and admin account. Password is prompted; no inbound RDP rule is opened. Existing script 00 remains unchanged.
- Start the 2.0.1 development release from v1.0.24; update console versions, script stamps, configuration metadata and release documentation.
- Add a four-digit **Cluster identifier** field and explicit **Apply identifier** button to the Planning Console. Apply updates all eleven numbered lab names and command previews; Save values and Roll out scripts persist/generate the plan afterward.
- Bundle default identifier **2001** (2.0.01); students choose their own four digits, including leading zeros. Save/reload and shareable export retain the identifier and naming templates; older plans retain their existing names on load.
- Reject invalid or unapplied identifiers before saving or generating/copying commands. Only numbered naming fields change; unrelated IDs, IPs, passwords and disk sizes are preserved. Existing Azure resources are not renamed.
- Relocate template and rollout paths to the writable project and regenerate bundled rollout for 2001.
- Carry forward the v1.0.24 build guide; its matching 2.0.1 update is pending.

## 1.0.24
- **Planning Console section headers** are now coloured bands with larger text: **blue** for building the lab (sections 1, 2, 3 and 8) and **purple** for building the cluster (sections 4-7), with a "Building the lab" / "Building the cluster" tag so colour isn't the only cue
- **Admin station moved to the end:** it's now section 8, and the Azure portal deployment wizard is section 7
- README, release checklist and lab build guide updated for the new section numbers
- Default numbering **1024** to match the version

## 1.0.23
- The **lab build guide** now ships with the release: `ALF-Lab-Build-Guide-v1.0.23.docx` (guide version 1.0.23, shown on the title page, in the page header and in its Appendix D history)
- README has a Lab build guide section; the release checklist checks the guide version
- Default numbering **1023** to match the version

## 1.0.22
- **Script numbering:** every script that runs on the domain controller now ends in `dc`, and every script that runs on the admin station ends in `adm`:
  `06.DC-SetNameAndIP.ps1` -> `06dc.DC-SetNameAndIP.ps1`, `07.DC-CreateForest.ps1` -> `07dc.DC-CreateForest.ps1`,
  `09.DC-PrepareADForAzureLocal.ps1` -> `09dc.DC-PrepareADForAzureLocal.ps1` (08dc and 08adm already followed this)
- Every reference updated: scripts' "Next" and "run ... first" messages, value "Used in" lists and descriptions, README
- Default numbering **1022** to match the version

## 1.0.21
- **Script numbering:** where the domain controller and the admin station have matching scripts, the suffix now says which machine it's for instead of a/b:
  `04.Host-CreateDCVM.ps1` -> `04dc.Host-CreateDCVM.ps1`, `04b.Host-CreateAdminStationVM.ps1` -> `04adm.Host-CreateAdminStationVM.ps1`,
  `08.DC-PostConfig.ps1` -> `08dc.DC-PostConfig.ps1`, `08b.Admin-Configure.ps1` -> `08adm.Admin-Configure.ps1`
- Every reference updated: scripts' "Next" messages, the Host Console steps, value "Used in" lists, README
- Default numbering **1021** to match the version

## 1.0.20
- **Time configuration is left at the defaults.** The lab no longer turns off Hyper-V time synchronization (04, 04b, 10) or sets NTP sources (08 on the DC, 12 on the nodes). Every VM takes its clock from the host; only the time zone is set
- README, LEARN notes and the domain controller IP description updated to match
- Default numbering **1020** to match the version

## 1.0.19
- Console titles: **1. ALF Lab Builder - Planning Console** (was "ALF Lab Builder") and **2. ALF Lab Builder - Host Console** (was "ALF Host Console") - window title, heading and message boxes
- Scripts, README and launchers refer to the Planning Console and Host Console by these names
- Default numbering **1019** to match the version

## 1.0.18
- New **ALF Host Console** (`ALFHostConsole.ps1` + `Launch-ALFHostConsole.cmd`): a window on the lab host that runs the host-side steps (01, 02, 03, 04, 04b, 05, 10, 11) and shows which are done
- The two image downloads are separate steps in the Host Console, with a progress bar, size, speed and time left (BITS, with a direct-download fallback)
- `01.Host-PrepareDataDisk.ps1` has a new `-DiskOnly` switch (time zone, data disk and folders only)
- Roll out now includes the Host Console and its launcher
- Default numbering **1018** to match the version

## 1.0.17
- **Lab time zone** renamed **Your time zone** and moved to group 1 (Getting started), after the Subscription ID
- Default numbering **1017** to match the version

## 1.0.16
- Every script (and the launcher and command template) now has a **version stamp** in its header: `# Version: ALF Lab Builder 1.0.16`. If one file is replaced on its own, its version is known
- **Roll out scripts** warns when a script is from a different version, or has no stamp
- Default numbering **1016** to match the version

## 1.0.15
- **Lab time zone** now defaults to the time zone of the PC running the Lab Builder (filled in when the value is empty; Save to keep it). Export for sharing clears it, so each user gets their own
- 01 now sets the **Azure host VM** to the lab time zone too (Azure VMs start in UTC)
- Default numbering **1015** to match the version

## 1.0.14
- New **Lab time zone** value (group 3, Lab network), default `Central Standard Time`. Used by 06 (DC), 08b (admin station) and now 12 (nodes, which also set their time zone). Check values confirms it is a valid Windows time zone ID
- Default numbering **1014** to match the version

## 1.0.13
- Default numbering now matches the release version: **1013** = v1.0.13 (`LABHOST1013`, `LABHOST1013-rg`, `LABCLUSTER1013-rg`, `LABcluster1013`, `LCMaccount1013`, `AzL1013Node1/2`, Key vault and witness storage names)

## 1.0.12
- Lab Builder: **Azure CLI - create host VM resource group** moved to group 2 (Azure host VM), right after "Resource group for host VM"

## 1.0.11
- Lab Builder: **Azure CLI - create host VM resource group** moved to group 1, "Getting started"

## 1.0.10
- Lab Builder: the cluster resource group, region, the Azure CLI rows (create host VM resource group, assign deployment roles) and the Azure prep commands file moved to group 4, Azure Local cluster. Group 1, "Getting started", now holds the tenant and subscription only

## 1.0.9
- Lab Builder: **Azure subscription and Arc registration** is now group 1, "Getting started"; Azure host VM is group 2 and Lab network group 3

## 1.0.8
- Lab Builder group 3: new **Azure CLI - assign deployment roles on the cluster resource group** row (after the resource group command). One line, double-click to copy; assigns only the 6 resource group roles

## 1.0.7
- Lab Builder: **Cluster resources first/last IP** renamed **Cluster resources range**; default is now 192.168.44.61 - 192.168.44.69 (9 addresses)

## 1.0.6
- Lab Builder: **Node 1 IP** and **Node 2 IP** replaced by a **Node IP range** (192.168.44.51 - 192.168.44.59) in group 2 (Lab network); node 1 gets the first address, node 2 the next
- Network checks cover every range: big enough, nothing else inside it, and no two ranges overlap
- `11.Host-PrepareNodes.ps1` works out each node's IP from the range

## 1.0.5
- Lab Builder: **Node 1 IP** and **Node 2 IP** moved from group 2 (Lab network) to group 4 (Azure Local cluster)

## 1.0.4
- Version number shown at the top of the Lab Builder window; `VERSION.txt` added; zip and folder named with the version
- Lab Builder notes when `LabValues.json` comes from a different version

## 1.0.3
- Lab Builder: **Lab network** moved to group 2; later groups renumbered (Azure subscription 3, cluster 4, Active Directory 5, Nodes 6)

## 1.0.2
- Second local admin password can be entered in the Lab Builder, saved in `LabValues.json` (plain text, with a warning) and injected into `12.Node-Configure.ps1`; left empty, script 12 asks for it
- Export for sharing empties it

## 1.0.1
- Default numbering changed to **1055** (10 = version 1.0, 55 = release): `LABHOST1055`, `LABcluster1055`, `LCMaccount1055`, `AzL1055Node1`...

## 1.0.0 - first public release

**ALF Lab Builder**
- Window for tracking and checking every lab value: names, Azure settings, network, accounts
  and Azure portal deployment wizard settings
- Rule, duplicate and network checks (lab subnet, cluster resources pool, DHCP range)
- Roll out: fills `{{Placeholders}}` into the scripts and command files
- Azure buttons: create resource groups, assign deployment roles, review Azure Policy
- One-line Azure CLI rows (double-click to copy)
- Password reminder rows; the second local admin password can optionally be stored (plain text, with a warning) and injected into script 12
- Export for sharing - removes private values and folder paths
- Saving keeps the descriptions and rules from the newest values file

**Lab scripts (00 - 15)**
- Host VM, data disk and automatic image downloads
- Hyper-V, NAT and storage switches
- Domain controller (ContosoDC1) and admin station (ContosoADM1)
- Active Directory preparation for Azure Local (OU and LCM account per cluster)
- Node VMs with vTPM, nested virtualization, MAC spoofing, VLAN trunking and 4 data disks
- Per-node configuration generated from one template and copied in over VMBus
- Arc registration with pre-flight checks
- Azure Policy review before and after registration, with optional time-limited exemptions

**Security changes for the public release**
- Removed every hard-coded or displayed password; scripts prompt, except the optional second local admin password set in the Lab Builder
- Removed tenant and subscription IDs and personal folder paths from the defaults
