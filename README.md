# ALF Lab Builder v2.1.4

A guided, script-based way to build a **nested Azure Local lab inside a single Azure VM**:
a domain controller, an admin station and an Azure Local cluster (2 nodes by default, up to 16), all running as
Hyper-V VMs on one Azure "super-host".

It has consoles at each level of the lab:

- **1. ALF Lab Builder - Planning Console** (on your PC) keeps track of every name, IP address and Azure
  setting the lab needs, checks them, and "rolls out" the lab scripts with those values filled in.
- **2. ALF Lab Builder - Host Console** (on the lab host VM) runs the host-side steps for you and
  downloads the two install images with a progress bar.
- **3. ALF Lab Builder - Guest Consoles** (inside the DC, admin station and each node) guide
  role-specific setup and detect configuration progress automatically.

Every
script explains what it's doing and why (look for the `LEARN:` notes), so the lab doubles
as a training exercise.

> **Lab use only.** A virtual (nested) deployment of Azure Local is for education and
> demonstration. It isn't supported by Microsoft Support and isn't suitable for production.

---

## Lab build guide

The local development folder contains `ALF-Lab-Build-Guide-v1.0.24.docx`, covering the lab platform,
cluster deployment, challenges and troubleshooting. The guide is not included in this repository
pending privacy review. A matching 2.1.4 guide remains pending.

## What you get

```
Azure VM (super-host, Hyper-V)
 |
 |-- InternalSwitchNAT  192.168.44.0/24  (NAT to the internet)
 |     |-- ContosoDC1     .101  domain controller, DNS, optional DHCP
 |     |-- ContosoADM1    .102  admin station: Failover Cluster Manager, Hyper-V Manager, RSAT
 |     |-- Nodes          .51 - .59   Azure Local nodes (node 1 = .51, node 2 = .52...)
 |     `-- .61 - .69            cluster resources range (infrastructure IPs)
 |
 `-- StorageSwitch (private) - node-to-node storage traffic only
```

## Requirements

| Where | What |
|---|---|
| **Your PC** (runs the Planning Console) | Windows 10/11 or Windows Server, Windows PowerShell 5.1 (built in). The Azure CLI for the Azure buttons: `winget install -e --id Microsoft.AzureCLI` |
| **Azure** | A subscription you can create resources in, and **Owner** or **User Access Administrator** to assign the deployment roles |
| **Host VM** | A size that supports nested virtualization, with **at least 96 GB RAM and 20 available vCPUs** (recommended; 12 to 19 is allowed for testing with a performance warning) for 2 nodes, DC, admin station and host reserve, and a **1 TB data disk**. Each extra node needs its own node RAM and vCPUs (36 GB and 12 vCPUs by default); set **Number of Azure Local nodes** in the Planning Console to budget them before choosing the host size. Avoid sizes with local temporary disks (a "d" in the name) - they're wiped when the VM stops. |
| **Images** (downloaded by script 01) | Windows Server 2025 evaluation VHDX, and the Azure Local ISO for the chosen image release (2601 to 2611, default 2608) |

## Quick start

1. **Download** this folder to your PC and unblock it once (PowerShell, in the folder):
   ```powershell
   Get-ChildItem *.ps1, *.cmd | Unblock-File
   ```
   For a repository checkout, create your local planning file without replacing an existing plan:
   ```powershell
   if (-not (Test-Path -LiteralPath .\LabValues.json)) {
       Copy-Item -LiteralPath .\LabValues.example.json -Destination .\LabValues.json
   }
   ```
   The committed starter has private values and machine-specific folder paths cleared. Your live
   `LabValues.json`, generated `Rollout` files and console progress are ignored by Git; keep them local.
2. **Open the Planning Console:** double-click `Launch-ALFLabBuilder.cmd`.
3. **Choose your Cluster identifier** at the top of the Planning Console, then click **Apply identifier**.
   Saved plans retain their chosen identifier when upgrading; version changes do not rename the lab. If a plan has no identifier, the release-derived default is `2104` for 2.1.4. Choose exactly four digits meaningful to you; leading zeros such as `0042` are kept.
   **Apply identifier** updates all eleven numbered lab names and refreshes the commands; typing alone does not apply a change.
   Fill in at least your **Tenant ID** and **Subscription ID** (group 1, "Getting started"). Key vault and storage account names must still be globally unique across Azure; a four-digit identifier alone does not guarantee availability.
   In group 5, **Azure Local image release** picks the ISO the host downloads (2601 to 2611 as YYMM, default 2608). Script 01, script 10 and the Host Console download `https://aka.ms/hcireleaseimage/<release>` into `C:\ISO` and keep Microsoft's file name (for example `AzureLocal24H2.26100.32230.LCM.12.2609.0.3009.x64.en-us.iso`); an ISO already in `C:\ISO` for the same release is reused. Before downloading they check the link: if it doesn't lead to that release's ISO (Microsoft hasn't published it yet - for 2611, aka.ms sends the link to a Bing page) or can't be reached, they stop and say why instead of downloading, so the ISO is never saved under a made-up name. **Roll out scripts** checks the chosen release's link too and logs a warning if it isn't published; choose an earlier release or download the ISO from the Azure portal. To roll forward without a different ISO, pick the optional **Target solution version** from its drop-down of supported versions (newest first) or type one (for example `12.2610.1004.59`); it is passed to Arc registration (script 14). Use the newest revision of a release: Arc rejects a revision Microsoft has replaced (`Given TargetSolutionVersion : <version> is not valid`), and **Check values** flags known replaced ones. Leave it blank to pick from a list on each node. Plans saved by older versions gain both rows with these defaults.
   Select **Check values** until everything shows OK, then **Save values** to keep your identifier and plan.
4. **Prepare Azure** (group 5 has the resource group, region and copyable CLI commands) or use the Azure buttons:
   **1. Create resource groups**, **2. Assign roles on RG**, **3. Review Azure Policy**, **4. Register providers** (or **All 4**).
   Step 1 only creates (or finds) the resource groups. Step 4 registers the Azure resource providers Azure Local needs; that is needed once per subscription, so run it the first time and again only if a deployment reports a missing provider. It reads every provider's state with one call, prints *already registered* for those that are, and registers only the rest (a few minutes the first time).
5. **Roll out scripts.** The filled-in scripts are written to the `Rollout` folder.
   Rollout always uses the scripts from the same release as the Planning Console. If your saved **Template folder** points at an older or newer release's files (for example a `LabValues.json` copied from a previous version's folder), the Planning Console uses its own folder and `Rollout` subfolder instead and logs a note; a rollout from a folder with mixed-release scripts is blocked and names the file to replace.
6. **Create the host VM** with `00.Workstation-CreateHostVM.ps1`, then copy everything in the `Rollout` folder to `C:\ISO` on the host VM.
7. **On the host, start the Host Console** (`Launch-ALFHostConsole.cmd` in `C:\ISO`) and work down its steps. Or run the scripts in order (below) yourself.

## Build order

| # | Script | Runs on | What it does |
|---|---|---|---|
| 00 | `00.Workstation-CreateHostVM.ps1` | Your PC / Cloud Shell | Creates the Azure host VM with a 1 TB data disk; RDP open to your IP only |
| 01 | `01.Host-PrepareDataDisk.ps1` | Host VM | Optional time zone (falls back to Eastern Standard Time), adds an **ALF Host Console** desktop shortcut, checks the VM can run Hyper-V (stops unless you type YES), creates `C:\ISO`, formats the data disk as `F:`, downloads both images |
| 02 | `02.Host-InstallHyperV.ps1` | Host VM | Repeats the step 1 Hyper-V check, installs Hyper-V and its tools (asks before restarting) |
| 03 | `03.Host-CreateVMSwitches.ps1` | Host VM | Creates the NAT switch, the storage switch and the gateway firewall rule, and turns Microsoft NDIS Capture off on both switches (`$NdisCapture = $true` at the top turns it back on for packet captures) |
| 04dc | `04dc.Host-CreateDCVM.ps1` | Host VM | Creates ContosoDC1 from the evaluation VHDX |
| 04adm | `04adm.Host-CreateAdminStationVM.ps1` | Host VM | Creates the admin station VM |
| 05 | `05.Host-CopyScriptsToVM.ps1` | Host VM | Copies the DC and admin station scripts and consoles into those VMs (no network needed) and adds their desktop shortcuts. With `-CopyServerVhd` it also copies the Windows Server 2025 evaluation VHDX into the admin station's `C:\VHDimages` |
| 06dc | `06dc.DC-SetNameAndIP.ps1` | ContosoDC1 | Static IP, time zone, computer name |
| 07dc | `07dc.DC-CreateForest.ps1` | ContosoDC1 | Installs AD DS and DNS, creates the lab forest (**Management - Domain** and **Domain NetBIOS name**; default `contosolab.local` / `CONTOSOLAB`) |
| 08dc | `08dc.DC-PostConfig.ps1` | ContosoDC1 | DNS forwarders, reverse zone, optional DHCP |
| 08adm | `08adm.Admin-Configure.ps1` | Admin station | Management tools, then IP and DNS, then rename and domain join. `-Part Tools`, `-Part Network` or `-Part Identity` runs one part (the Admin Console's steps 1-3) |
| 08adm | `08adm.Admin-InstallAzureCli.ps1` | Admin station | Optional: installs the Azure CLI with winget (the Admin Console's step 5); if it is already installed, shows the version and stops |
| 09dc | `09dc.DC-PrepareADForAzureLocal.ps1` | ContosoDC1 | Installs the AD preparation module; optionally creates the cluster OU and LCM account |
| 10 | `10.Host-CreateNodeVMs.ps1` | Host VM | Creates the node VMs (vTPM, nested virtualization, 4 data disks, 4 NICs) and boots the ISO |
| - | *Install the Azure Local OS on each node and set the Administrator password* | Node console | |
| 11 | `11.Host-PrepareNodes.ps1` | Host VM | Renames the NICs inside each node and copies each node its own filled-in scripts |
| 12 | `12.Node-Configure.ps1` | Each node | IP, DNS, time zone, second local admin, cleans the data disks (run by hand: type ERASE first), RDP, name |
| 13 | `13.Workstation-AzurePrereqs.ps1` | Your PC / Cloud Shell | Resource providers, roles, and a policy review (same as the Azure buttons) |
| 14 | `14.Node-ArcRegister.ps1` | Each node | Registers the node with Azure Arc (device code sign-in) |
| 15 | `15.Workstation-PolicyReview.ps1` | Your PC / Cloud Shell | Shows which Azure Policies act on the registered nodes; optional approved exemptions |
| - | *Deploy Azure Local from the Azure portal* | Browser | Values are in Planning Console section 8 |

**Script names:** the suffix after the number says where a script runs or what it's for - `dc` for
the domain controller (ContosoDC1: 06dc, 07dc, 08dc, 09dc, plus 04dc, which creates it on the host)
and `adm` for the admin station (08adm, plus 04adm, which creates it on the host). In File Explorer
`08adm` sorts above `08dc`; run 08dc first, because 08adm needs the domain controller finished.

Revisit setup only when needed. **Node configuration clears data disks; do not rerun it on deployed nodes.**

### Sections 2 and 4: Super Host and lab VM sizing

Section 2, **Super Host - Azure VM or on-premises Hyper-V host**, holds only the host: the **Super Host type** (on-premises or Azure VM), its size, available vCPUs, RAM and RAM reserve, then the Azure-only rows (resource group, VM name, both Azure CLI commands and the administrator account). Section 4, **Lab VMs**, holds the vCPUs and RAM of the domain controller, admin station and Azure Local nodes, and the number of nodes. Plans saved before 2.2.00 (guest sizing in section 2, cluster sections numbered 4-8) are moved into this layout when they are loaded; values are not changed.

**Sizing options.** Three buttons at the top of the Planning Console set how sections 2 and 4 can be changed. A new plan opens with none chosen: all three show a light tint of their own color (green, yellow, red), the Fast Track values are filled in and locked, and the sizing summary asks you to choose. Once you choose, that button turns a strong shade of its color (dark green, amber, dark red) with white text and the other two turn grey. The choice is saved in `LabValues.json` (`SizingMode`; blank until you choose), so the plan reopens with it; plans saved before 2.2.00 open with the starter template and keep their values. Until you choose, the scripts apply the starter-template checks, which are the same as Fast Track's.

| Button | What it does |
|---|---|
| **2-Node Azure Local Fast Track** - no customization | Sets its recorded values and locks the 11 sizing rows. As shipped: Standard_D32s_v5, 32 vCPUs, 128 GB RAM, 8 GB reserve, DC 2 vCPUs/2 GB, admin station 4/8 GB, 2 nodes at 24 vCPUs/36 GB. If your values differ, it lists the changes and asks first. A plan saved with this option is reset to these values when loaded. The title follows the recorded number of nodes (for example *3-Node Azure Local Fast Track*). |
| **Azure Local starter template** - guided customization | Sets its recorded values (as shipped, the new-plan defaults: Standard_D48als_v7, 20 vCPUs, 96 GB RAM, 16 GB reserve, DC 2/2 GB, admin station 2/4 GB, 2 nodes at 12 vCPUs/36 GB) and unlocks the sizing rows. If they would change yours, it asks: **Yes** uses them, **No** keeps your values, **Cancel** keeps the current option. The lab minimums and recommendations below apply. Picking a built-in or refreshed Azure size fills in its SuperHost RAM and lowers **Available vCPUs** to the size's maximum, and logs both. |
| **Let's get crazy!!** - no guardrails | Unlocks the sizing rows with no lab minimums, recommendations or SKU RAM match, in the Planning Console and in scripts 00, 04dc, 04adm and 10 (any positive whole number). Still enforced: guests plus the reserve must fit the SuperHost RAM, no guest can have more vCPUs than the SuperHost, 2-16 nodes, the Azure size's maximum vCPUs, and the real host's vCPUs and RAM before VMs are created. The row labels still show the starter-template minimums. |

**Recording the Fast Track and starter values.** The two buttons apply the values in `SizingPresets.json`, beside the Planning Console (it ships in the release zip and is not rolled out to the host). To change them:

1. Choose **Azure Local starter template** (Fast Track rows are locked) and set the sizing rows in sections 2 and 4 the way you want.
2. Right-click **Fast Track** or **starter template** and choose **Save current sizing as the ... values**. The Planning Console shows the values and asks before saving them.

The same menu has **Open SizingPresets.json** (edit it in Notepad and save; no Reload is needed). There are **no built-in values**: the buttons use only this file, and read it again each time Fast Track or starter template is clicked (and when a plan loads, or when a plan on Fast Track switches back to **Azure VM**), so an edit takes effect on the next click. The values must pass the starter-template checks, and **HostVMSize** must be Standard_D48als_v7, another built-in size or Custom (on-premises) (values saved for an on-premises Super Host; applying them chooses **On-premises Windows Server with Hyper-V** and keeps the plan's SKU), so a locked Fast Track plan never needs an Azure refresh. If the file can't be read, or an option is missing a value or fails those checks, that button does nothing: a message box and the log say what is wrong and nothing is changed (the tooltip shows the problem too). A plan on Fast Track then keeps its own values. If the file is **missing**, the Planning Console creates it from the current plan's sizing, for both options, when the plan loads or a button is clicked (if that sizing passes the checks; **Open SizingPresets.json** creates it either way, so it can be edited). The values apply to every plan opened with that copy of the Planning Console; a plan already on Fast Track, or with no option chosen yet, takes new Fast Track values when it is next loaded.

Start with **Super Host RAM (GB)** (default/minimum **96 GB**) and **Super Host available CPUs (or vCPUS)** (default/recommended **20**, minimum **12**). 12 to 19 vCPUs is allowed for testing: the live summary turns amber with a *below the recommended 20* warning, and script 00 and the guest-creation scripts show the same warning; expect slower deployment, updates and validation. 11 or fewer is INVALID LAB SIZING. Keep **Reserve RAM for Super Host (GB)** (the last row of section 4, just above the sizing chart) at **16 GB** by default, or adjust the reserve. CPU/RAM values are positive whole numbers; GB here means the binary unit used by PowerShell/Hyper-V. The lab VM defaults and minimums (section 4) are:

| Guest | Default/minimum vCPUs | Default/minimum static RAM |
|---|---:|---:|
| ContosoDC1 | 2 | 2 GB |
| Planned admin station (ContosoADM1) | 2 | 4 GB |
| Each Azure Local node | 12 | 36 GB recommended (less allowed with a warning) |

All allocations can increase when the host can accommodate them. All nodes share one sizing choice. **Each Azure Local node RAM** is recommended at **36 GB**; less is allowed for testing: the row shows *Below recommended*, the live summary turns amber with a *below the recommended 36 GB* warning (below 32 GB it also says this is under Microsoft's documented Azure Local minimum of 32 GB per machine), and script 10 shows the same warning. Azure Local deployment and updates may be slow or fail with less RAM. 0 or a non-number is INVALID LAB SIZING. **Number of Azure Local nodes** (2 to 16, default 2, just above the node rows) sets how many nodes the Planning Console budgets, so SuperHost RAM and vCPUs are planned at the start: node RAM and vCPUs count once per node, and the live summary starts with the count. At the default sizes, 3 nodes need 114 GB guest RAM, so at least **130 GB** SuperHost RAM with the 16 GB reserve; the default 96 GB host shows INVALID LAB SIZING. Names after NodeName2 continue the numbering (for example `AzL2210Node3`), and **Check values** requires the node IP range to hold one address per planned node. Host Console step 9 starts with the planned count and can still change it; script 10 re-checks the budget for the number of nodes chosen there and stops before creating VMs if they don't fit. The live summary shows guest RAM, allocatable RAM after reserve, RAM left for the host and combined guest CPUs. The defaults use **78 GB guest RAM**, leave **18 GB** for the host and assign **28 shared guest vCPUs** on **20 host vCPUs**. CPU overcommit warns rather than blocking; a single guest cannot exceed the host CPU count. Guest RAM plus reserve exceeding host RAM is an error and blocks host-command copying and rollout. Saving an unfinished plan is still allowed.

**Super Host sizing chart (after section 4).** The live summary sits right after the last row of section 4, so you see the effect as you change the CPU and RAM assignments. Below it are two stacked bars: **RAM (GB)** has a segment each for the domain controller, admin station, all Azure Local nodes and the SuperHost reserve, out of the SuperHost RAM; **vCPUs** has the domain controller, admin station and nodes, out of the SuperHost's available vCPUs. The white rest of a bar is free, and the text beside it gives the totals (for example *78 GB to VMs + 16 GB reserve of 96 GB; 2 GB free*). When the VMs need more than the SuperHost has, the bar is scaled to the need, a black marker shows the SuperHost's capacity and the part past it is tinted: red for RAM (*... GB over* - guest creation stops) and amber for vCPUs (*shared (1.4x)* - allowed). The legend gives each VM type's RAM and vCPUs; hover a segment for its value.

**SuperHost RAM is a planning declaration, not an Azure memory setting.** For the default D48als_v7, RAM must remain 96 GB; to use more RAM, select a matching larger SKU and enter its memory. Refreshed metadata checks other known SKUs. Unknown SKU RAM produces a warning; the declared RAM is used for budgeting until verified. Changing available vCPUs does not change a SKU's memory.

Rollout includes `ALFGuestSizing.ps1`; keep it beside the Planning Console, script 00 and the guest-creation scripts. Scripts **04dc**, **04adm** and **10** use the planned CPU/RAM at VM creation and check actual SuperHost capacity before creating disks/VMs. Script 00 checks the whole budget and known SKU memory before creating Azure resources. **Existing VMs are not resized automatically**; the planning choices apply to new guest creation. Upgrades add missing sizing fields without changing existing student values, names or paths. The node default is now **12 vCPUs**, not the previous hard-coded 8.

### Super Host type, SKU and Azure CPU options

The first row of section 2, **Super Host type**, has two option buttons: **On-premises Windows Server with Hyper-V** and **Azure VM** (the default for new plans). Below it come **Host VM size (SKU)**, **Super Host available CPUs (or vCPUS)** and **Super Host RAM (GB)**, then the Azure-only rows: **Resource group for host VM**, **Azure CLI - create host VM resource group**, **Azure VM name**, **Azure CLI - create host VM** and the Azure VM administrator account and password. **Reserve RAM for Super Host (GB)** is the last row of section 4. The sizing options at the top do not lock the Super Host type. For an on-premises Super Host, **Super Host available CPUs (or vCPUS)**, **Super Host RAM (GB)** and **Reserve RAM for Super Host (GB)** are always typed in, even with Fast Track (or no option chosen yet): Fast Track's recorded Azure values don't overwrite them, and it still sets and locks the section 4 guest sizing. Choosing **Azure VM** again under Fast Track sets its host values and locks them.

**On-premises SuperHost:** choose **On-premises Windows Server with Hyper-V**, then enter the host's available logical processors in **Super Host available CPUs (or vCPUS)** and memory in **Super Host RAM (GB)**. **Host VM size (SKU)** with its **Refresh Azure sizes** button and the other Azure-only rows are greyed out and show **Not applicable**; their values are kept, so choosing **Azure VM** again restores them. No Azure SKU refresh, 48-vCPU ceiling or SKU-memory matching is applied. The 12-CPU (20 recommended)/96-GB lab minimums, guest minimums, CPU-sharing warning, RAM reserve and actual host-capacity checks still apply. Save and roll out normally. Plans saved before 2.2.08 that chose **Custom (on-premises)** as the size load as **On-premises Windows Server with Hyper-V** with the default SKU kept for switching back; **Custom (on-premises)** is no longer in the SKU list.

Use an existing Windows/Hyper-V SuperHost with the lab's required storage and virtual switches. Copy the rollout to its `C:\ISO` and use the host-side steps; **skip script 00**. Both Azure CLI rows show **Not applicable** and cannot be copied; script 00 stops before Azure sign-in or resource creation, and **Azure Prep** (resource groups) creates only the cluster resource group. This option does not provision or resize an on-premises host. Azure prerequisites for Arc and cluster deployment remain unchanged.

The **Host VM size (SKU)** row has an editable selector and **Refresh Azure sizes** button. The initial choice is **Standard_D48als_v7** (48 maximum vCPUs, 96 GiB RAM); **Available vCPUs** initially requests **20**. A saved selection is retained when refreshing or upgrading.

**Built-in sizes:** without signing in to Azure, the selector also lists 27 Intel sizes with 16-48 vCPUs and 96-256 GiB RAM. Each one is documented on Microsoft Learn with nested virtualization supported, Premium SSD, Generation 2 and no local temp disk. Their documented maximum vCPUs and RAM are checked offline, just like the default:

| Family | Sizes (vCPUs / GiB) |
|---|---|
| Dsv4, Dsv5, Dsv6, Dsv7 | D32s (32 / 128), D48s (48 / 192) |
| Dlsv5, Dlsv6, Dlsv7 | D48ls (48 / 96) |
| Esv4, Esv5, Esv6, Esv7 | E16s (16 / 128), E20s (20 / 160), E32s (32 / 256) |
| Ebsv5, Ebsv6 | E16bs (16 / 128), E32bs (32 / 256) |

Set **SuperHost RAM** to the size's RAM (for example 256 for E32s_v5) and **Available vCPUs** to no more than its vCPUs (16 for an E16 size). v6 and newer sizes, and Ebsv5, use NVMe disks; the Windows Server 2025 host image supports NVMe. Regional availability, quota and reduced vCPU counts aren't known offline: Azure checks them when the host is created, and **Refresh Azure sizes** confirms them for your subscription and Region.

1. Sign in to Azure CLI using your organization's approved process and enter the subscription ID in section 1.
2. Optionally click **Refresh Azure sizes** in section 2. This read-only query lists the sizes your subscription can use in the plan's **Region** (section 5, the region where script 00 and the copyable command create the host) that advertise nested virtualization, Premium SSD, at least 96 GiB RAM and 12 maximum vCPUs and no temporary local disk. They are added to the built-in sizes. It does not guarantee capacity or quota. Sizes read for one subscription and region are not reused after either changes. The default and built-in sizes can be planned offline using their documented maximums; other sizes need metadata to establish their maximum.
3. Choose a size, edit **Available vCPUs**, then **Check values**. Positive whole-number requests up to the known SKU maximum pass local validation. Default **20 / 48 max** remains allowed even without an Azure refresh or a reduced-count list. Missing or unlisted CPU-option metadata shows **Check Azure** and a warning; it is not a planning error. Azure may still reject that count during creation.
4. **Save values**, then copy the create command or **Roll out scripts**. Metadata warnings do not block either action or substitute 48 for your requested 20. Invalid/nonpositive counts, counts above the maximum, and unknown maxima for sizes that are neither built in nor refreshed still block copy/rollout. Azure capability results are not persisted as a permanent availability guarantee.

Both the copyable command and script 00 pass `--size` and `--v-cpus-available`, and both create the host in the plan's **Region** (`ArcRegion`, section 5). Script 00 checks the maximum, reports metadata warnings and lets Azure enforce CPU-option support during creation. A failed SKU query can fall back to the documented maximum of the default or a built-in size, but it cannot guess another size's maximum. Use one creation method, not both. Keep `ALFHostSizing.ps1` beside script 00 and the Planning Console.

Constrained vCPUs retain the base SKU's memory/I/O and **do not reduce its base VM price**. Do not assume the requested available count equals regional/family quota usage; verify usage/limits with Azure's Quotas page or `az vm list-usage --subscription <subscription> --location <Region> -o table`. Azure may reject a deployment despite valid SKU metadata because quota or capacity is insufficient. See [VM vCore customization](https://learn.microsoft.com/en-us/azure/virtual-machines/vm-customization) and [vCPU quotas](https://learn.microsoft.com/en-us/azure/virtual-machines/quotas).

## 1. ALF Lab Builder - Planning Console (on your PC)

| Area | What it does |
|---|---|
| **Cluster identifier + Apply identifier** | Enter four digits, then apply them across the host/cluster resource groups, host VM, cluster, OU, LCM account, both nodes, key vault, custom location and witness storage account. Commands refresh immediately; Save values and Roll out scripts afterward | 
| **Sizing options** | Three buttons beside the identifier: **Azure Local Fast Track** (recorded values, locked, green), **Azure Local starter template** (recorded values, guided, yellow) and **Let's get crazy!!** (no lab minimums, red). A new plan starts with none chosen and the Fast Track values locked; the chosen button turns dark and the others grey. Right-click Fast Track or starter template to record their values in `SizingPresets.json`. See *Sections 2 and 4* above |
| **Coloured sections** | Blue sections (1-4 and 9) are for building the lab; purple sections (5-8) are for building the Azure Local cluster |
| **Values table** | Every lab value, grouped, with a help panel explaining what it is, its rules and where it's used |
| **Status column** | `OK`, `Missing`, `Check rule`, `Duplicate`, `Not in network`, `In a range`, `Too small`... |
| **Network checks** | Every IP inside the lab network, no duplicates, nothing inside the node, cluster resources or DHCP ranges, no overlapping ranges, a node IP range with one address per planned node, cluster resources range of at least 6 addresses |
| **Password rows** | Reminders only - except the optional second local admin password, saved in plain text if you enter it |
| **Azure CLI rows** | Double-click to copy resource-group commands or the host VM creation command in section 2 |
| **Azure buttons** | Create the resource groups, assign the deployment roles, review Azure Policy, register the resource providers (once per subscription) - each in its own PowerShell window; **All 4** runs them in order |
| **Roll out scripts** | Copies every script to the rollout folder with `{{Placeholders}}` replaced by your values |
| **Export for sharing** | Writes `LabValues.shareable.json` with private values (tenant ID, subscription ID) and folder paths removed |

**Section 2 host VM command:** the **Azure CLI - create host VM** row (in section 2, after **Azure VM name**) creates a Windows Server 2025 Gen2 VM with the selected **Host VM size** (default **Standard_D48als_v7**) in the plan's **Region** (section 5). It uses the selected subscription, the host resource group created above, VM name and administrator account. Double-click to copy, then run in interactive PowerShell after signing in with `az login --tenant <tenant ID>`, or Azure Cloud Shell (PowerShell). The administrator password is prompted, not recorded in the plan. The command includes a 256 GB OS disk and 1024 GB data disk on Premium SSD. Check SKU availability, quota and nested-virtualization support in your subscription before deploying.

Use that command **or** script 00 to create the host. The new command leaves inbound RDP closed and does not configure nightly shutdown; those are additional steps in script 00, which uses the same selected Host VM size and the same **Region**. Before connecting, add an approved RDP rule restricted to your source address or use your organization's approved access method. Plans saved before 2.2.00 had the command fixed to southcentralus; loading them in 2.2.00 switches it to the plan's Region.

**Section 7 - Nodes ranges:** the first/last **Node IP range** and first/last **Cluster resources range** fields are grouped under **7. Nodes**, not **3. Lab network**. Their placeholders, saved IP values and subnet/range-overlap validation are unchanged.

**Applying an identifier changes the plan, not existing Azure resources.** Regenerate the rollout before using it for a new cluster. Invalid or unapplied identifiers block saving, command copying/generation, Azure preparation and rollout so an old identifier is not used accidentally. Prefixes, suffixes and OU parent paths containing the previous identifier are retained. If you remove the identifier from a numbered name manually, applying a new identifier regenerates that name from its stored naming template. Other values, including IDs, IP addresses, passwords and disk sizes, are not changed.

The chosen identifier and naming templates are saved in `LabValues.json` and retained by **Export for sharing**. Older plans without this metadata keep their existing names on load; the identifier is inferred from a four-digit cluster-name suffix when available.

To add a value: add an entry to `LabValues.json`, then put `{{YourKey}}` in the scripts.

## 3. ALF Lab Builder - Guest consoles (inside the nested VMs)

After **Roll out scripts**, copy the complete rollout to the host's `C:\ISO`. Host step **05** delivers the DC/admin consoles with their scripts; host step **11** delivers the node console to each node alongside its own generated configure script.

| Guest | Launcher in `C:\ISO` | Runnable setup steps |
|---|---|---|
| Domain controller | `Launch-ALFDCConsole.cmd` | 06dc name/network -> 07dc domain -> 08dc DNS/optional DHCP -> 09dc AD preparation module |
| Admin station | `Launch-ALFAdminConsole.cmd` | Three setup steps, each running one part of 08adm: **1. Configure Admin Station tools** (`-Part Tools`, management tools: Hyper-V, Failover Cluster, AD, DNS, Group Policy), **2. Configure Admin Station networking** (`-Part Network`, static IP, gateway, DNS), then a note to wait until ContosoDC1 has AD and DNS (yellow until the domain is detected, then grey), and **3. Configure Admin Station identity - ContosoADM1** (`-Part Identity`, computer name, domain join, restart; the planned admin station name). Then **4. Windows Admin Center** (information and links), **5. Azure CLI** (an optional step with **Run**, **Open script** and a status that shows the installed version) and **6. Monitor the Azure Local deployment** |
| Each Azure Local node | `Launch-ALFNodeConsole.cmd` | 12 node configuration -> 14 Arc registration |

These are compact role-specific views of `ALFGuestConsole.ps1`: a short description, detected status, **Run** and **Open script**. The DC and admin consoles also have **Open scripts folder** and the display buttons; the Node Console does not, because Azure Local nodes have no desktop. `ALFGuestStepRunner.ps1` runs the selected script in its own PowerShell window. No setup script runs automatically; existing credential prompts and configuration stages are unchanged. **Node step 12 clears eligible data disks and removes storage pools**, so it first opens a flashing red **STOP** window headed **DESTRUCTIVE DISK OPERATIONS!** that names this node and plays a warning sound. Node step 1, *Configure this node*, lists three bullets: *Apply network settings*, *Create the 2nd local administrator account / set the password*, *Confirm data disks are initialized and ready for S2D pool. Caution!* **Cancel - keep my disks** is the default (Enter and Esc both cancel); only **Erase disks and configure** runs the step. Its Run button is disabled when existing cluster membership is detected.

**Running script 12 by hand (without the console)** is protected too. Before changing anything, it lists the data disks (and any old storage pools) and marks each one *already empty* or *HAS DATA - will be erased*. If anything would be erased, it plays a warning sound, shows a red **STOP** banner and asks you to type `ERASE`; anything else cancels and nothing on the node is changed. A brand-new node whose data disks are all empty continues without asking. The script always refuses to run on a node that already belongs to a cluster. When the console runs it, the red STOP window is the only question - you are not asked twice. Rerunning script 12 is safe for the name too: it skips the rename when the node already has its name (or a rename is waiting for a restart), and only asks for a restart when something needs one.

The Host Console theme is retained: blue headers, white cards, green detected completion, blue running status, amber attention and red failures. **No student confirmation is needed.** Read-only checks inspect this guest's actual name/network, domain/services, DNS/optional DHCP, management tools, node preparation or Arc bootstrap/agent connection. Successful script exit and old confirmations are not completion proof. The AD tools card checks module installation only; optional OU/account creation is not claimed complete.

**Refreshing an existing guest:** close the console, replace the host's `C:\ISO` with the complete matching rollout and retain `ALFHostConsole-Nodes.json`. Rerun **Host Console step 8** (script 05) for DC/admin and **step 10** (script 11) for nodes. Keep guest state/receipts; same-role v2.0.7 through v2.1.0 execution metadata is retained, but old confirmations are ignored. Deliver `ALFGuestStatus.ps1` and `ALFGuestDisplay.ps1` with the console/runner and role scripts. Node delivery verifies seven required files; from 2.2.00 it no longer copies `AzureLocal-DeploymentTroubleshooter.ps1` to the nodes and deletes the copy older releases left in each node's `C:\ISO`. Admin station delivery (step 8) also adds `ALFDeploymentTroubleshooter.ps1` and `AzureLocal-DeploymentTroubleshooter.ps1`. Never copy another node's configure script or rerun destructive guest setup merely to refresh the UI.

**Node registration details:** below the Arc card, copyable read-only panels show the actual machine, tenant ID, subscription ID, resource group, region and target solution version from the delivered `14.Node-ArcRegister.ps1`. A blank target version means selection when the script runs. Beside them, `w32tm /query /status` shows the current time source, last successful synchronization, stratum and other Windows Time status, whether NTP or domain hierarchy is in use. Both refresh with status; inspection/query failures are visible. No sign-in, registration, resynchronization or time-policy changes run from these panels.

**Just-in-time node target version:** pick a supported Azure Local solution version from the **Target version (next Arc run)** drop-down (newest first) or type a four-part version, then select **Apply**. The format is `Major.YYMM.Build.Revision`: for `12.2610.1004.59`, `12` is the major line (OS 26100 / 24H2), `2610` is the October 2026 release train, `1004` is Microsoft's build family and `59` is the revision (re-releases get a higher number). The list holds the supported releases from `12.2611.1004.13` down to `12.2605.1003.1003`, newest revision only (checked against Microsoft Learn on 2026-12-22); the Planning Console's **Target solution version** row offers the same list. When Microsoft re-releases a build, Arc registration rejects the older revision with `Given TargetSolutionVersion : <version> is not valid`: applying a known replaced revision offers the newer one, **Run** for Arc asks before using it, the Arc values panel shows a warning, and script 14 prints how to fix it. For a release newer than the list, copy the full version from the Microsoft Learn page *Azure Local release information*; do not guess the build or revision. The format help is shown under the box and in its tooltip. It is saved only in this node's `ALFGuestConsole-Node-State.json`, survives restart, and is passed to script 14 only when you choose **Run** for Arc. The planning values, host settings and delivered script's default are not edited. Apply blank to use that script default again (including its version-selection prompt if unpinned). Select **Remove** to send no target version on this node even when the Planning Console pinned one: the Arc values panel shows `(removed on this node - choose when the script runs)` and script 14 offers its list of available versions when you run Arc. Remove is saved in the same node state; Apply (blank or a version) undoes it. Unapplied edits block Arc Run; editing is disabled during a running step. Applying a target never starts an update or claims that the requested version is installed; Done still describes detected Arc registration. State writes preserve execution metadata and are replaced atomically.

**Current version (Arc values panel):** right above *Target version*, the panel shows what the node is actually running, read from the installed OS on every refresh: `Current version: Azure Stack HCI 24H2, OS build 26100.33822`, and on the next line the Azure Local solution versions that ship that OS build, newest first (`= 12.2611.1004.9/.10 or 12.2610.1004.54/.55/.57/.59`). Before deployment a node does not store its solution version (Microsoft reads it from the ISO name), and one OS build can belong to several solution versions, so all matches are listed. The build-to-version table is `Get-ALFOsBuildSolutionVersions` in `ALFGuestStatus.ps1`, copied from Microsoft Learn *Azure Local release information*; add each new release at the top. A build that is not in the table (a newer release, or updates installed on the node) says so instead of guessing.

**Admin deployment troubleshooter:** Host Console step 8 (script 05) also copies `ALFDeploymentTroubleshooter.ps1` and `AzureLocal-DeploymentTroubleshooter.ps1` to `C:\ISO` on the admin station. In the ALF Admin Console, step **6. Monitor the Azure Local deployment** has the **Open deployment troubleshooter** button, which opens it in its own window. Use it after starting the deployment in the Azure portal:
- **Connect:** pick a node (node 1 is usually the seed node that writes the main logs), sign in as the node's local administrator (filled in as `NODE\<local admin>`), and select **Connect and check**. **Connect by** defaults to **Name**. The nodes are not domain members before deployment, so click **Trust nodes...** once first: it adds the planned node names and IPs to this computer's WinRM TrustedHosts list after asking (it never starts or reconfigures services). If this computer cannot find a node by name, set **Connect by** to **IP address**.
- **Monitor progress:** shows the files in `C:\CloudDeployment\Logs` newest first, the end of the newest file, and a verdict: light green **Progressing** (written in the last 10 minutes or changed since the last check), amber **Quiet - keep watching** (10-30 minutes, or up to 90 while the deployment task is running) or red **Possibly stalled** (quiet longer). Long quiet periods are normal during restarts and updates, so the verdict always points to the Azure portal first. When the newest CloudDeployment log reports that the whole deployment finished with **Success** and the `CloudDeployment` action plan completed, the verdict is dark green **Deployment completed** and the whole window turns green, because quiet logs then mean there is nothing left to do. **Check every 60 seconds** is on by default and keeps watching after the first **Connect and check** (it never asks for a password on its own), **Show end of selected file** reads another log, **Open log folder** opens `\\<node>\C$\CloudDeployment\Logs`, and **Save report** writes a text report next to the script.
- **Where are the logs?** explains where the logs are (`C:\CloudDeployment\Logs` on the seed node, `C:\MASLogs`, the Arc extension and agent logs, cluster reports and the portal's Deployments page), the signs of a real stall, clock and time sync, and the commands to read them yourself.
- **Guided checks:** the read-only checks of `AzureLocal-DeploymentTroubleshooter.ps1` (orchestrator service, deployment task, failure scan, OpenSSH/servicing, time synchronization and more), each with an explanation. **Run on node** runs only checks that read and finish on their own; **Copy command** copies any check to run on the node yourself.
- **Time synchronization (w32tm)** (Guided checks, **Node context**): shows the node's Windows Time service, time source, last successful sync, peers and configured NTP servers (`w32tm /query /source`, `/status /verbose`, `/peers`, `/configuration`), then the clock offset from every domain controller with `w32tm /monitor` (or `w32tm /monitor /computers:<source>` when the domain controllers can't be listed remotely or the node is not joined yet) and three `w32tm /stripchart` samples. Healthy: source ContosoDC1 once the node is in the domain, Leap Indicator 0, a recent last sync and offsets under one second; minutes of drift break Azure sign-in and Arc. It never resyncs; to correct the clock, fix the source and run `w32tm /resync` on the node yourself.
Nothing on the node is started, stopped or changed, and the admin setup status is unchanged. If a file is missing, rerun Host Console step 8.

**Admin station tools (optional):** after the three setup steps, the ALF Admin Console shows **4. Windows Admin Center** and **5. Azure CLI**. Step 4 explains that Windows Admin Center 2611 has A-mode and V-mode in one installer and that only A-mode is for Azure Local; **WAC 2611: what's new** opens the Windows Admin Center virtualization mode announcement and **Download Windows Admin Center** downloads the installer from `https://aka.ms/DownloadWAC` with BITS (like the Host Console's VHDX and ISO) into the user's Downloads folder, keeping Microsoft's file name (for example `WindowsAdminCenter2611.exe`). The status on the right shows *Not downloaded*, *Downloading* with a percentage and progress bar, *Done* with the file name, or *Failed*; while the download runs the button reads **Stop download**. The BITS job keeps running if the console is closed and is picked up when it opens again. The file is written as `.download` and renamed when complete; a file under 50 MB counts as failed. If an installer is already in Downloads, the button asks before downloading again. Once the installer is there, **Open Downloads Folder** appears next to the download button and opens File Explorer with the installer selected. There is no direct-download fallback: if BITS fails, the log shows the link to open in a browser. Run the installer and choose A-mode. If a browser cannot open for **WAC 2611: what's new**, the log shows the link so it can be copied. Step 5 is a step card like 1-3: **Run** starts `08adm.Admin-InstallAzureCli.ps1` in its own window, which runs `winget install --exact --id Microsoft.AzureCLI` (needs internet, so after step 2) and stops with the version if the Azure CLI is already installed; **Open script** opens it in Notepad. Its status is *Done - Azure CLI <version> installed* or *Not installed (optional)*. The check does not start `az` (that takes seconds): it looks for `az.cmd` in `C:\Program Files\Microsoft SDKs\Azure\CLI2\wbin`, the 32-bit folder or the machine PATH, and reads the version from the Windows installed-programs entry *Microsoft Azure CLI...*. If winget is not available yet (sign out and back in after the first logon so App Installer registers), the step fails with the Azure CLI MSI link `https://aka.ms/installazurecliwindowsx64`. After installing, open a new PowerShell window and run `az login`. Step 5 is optional, so the header counts only steps 1-3; steps 4 and 6 have no status.

**Admin setup steps:** steps 1-3 each run one part of `08adm.Admin-Configure.ps1` (`-Part Tools`, `-Part Network`, `-Part Identity`; the card shows which). Step 1 does not need the domain controller, so it can run straight after Windows setup. After step 2, a note says *Wait until ContosoDC1 has been configured with AD and DNS before continuing.* On every status refresh (every 10 seconds) the console asks ContosoDC1 directly at its planned IP (the DNS server in 08adm): LDAP (port 389) and DNS (port 53) must answer, and its DNS must return the domain controller record for the planned domain (`_ldap._tcp.dc._msdcs.<domain>`). Until then the note is yellow and its second line says what is missing; once the domain is detected it turns grey and says *Detected: contosolab.local answers on ContosoDC1 (...)*. The note is only a guide: every step can still be run whatever its colour. If the DC does not answer, each check waits at most 0.3 seconds per port. Each step's status is detected separately: tools from the installed features, networking from the IP, gateway and DNS (before the rename), identity from the computer name and domain membership (it shows *Restart required* after the join until you restart). Run by hand without `-Part`, the script still does all three in that order.
**DC and admin desktop shortcuts:** host script `05.Host-CopyScriptsToVM.ps1` creates `ALF DC Console.lnk` inside ContosoDC1 and `ALF Admin Console.lnk` inside the planned admin VM (normally ContosoADM1), both on `C:\Users\Public\Desktop`. They point directly to `C:\ISO\Launch-ALFDCConsole.cmd` and `C:\ISO\Launch-ALFAdminConsole.cmd`, respectively. Local and domain accounts share these shortcuts; existing elevation/administrator credential prompts remain unchanged. Rerunning host step 05 refreshes both public shortcuts without running guest configuration or deleting personal shortcuts. If delivery fails, a warning is shown and the matching launcher remains accessible in `C:\ISO`.

**Windows Server 2025 evaluation ISO on the admin station (optional):** the ALF Admin Console's step **7. Download the Windows Server 2025 evaluation ISO** works like Host Console step 2, but downloads the install ISO (about 7.6 GB) from the Evaluation Center (`https://go.microsoft.com/fwlink/?linkid=2345730`, en-US) into `C:\ISOimages` (created if needed), keeping Microsoft's file name (for example `26100.32230.260111-0550.lt_release_svc_refresh_SERVER_EVAL_x64FRE_en-us.iso`). **Download** starts a BITS job and becomes **Cancel**; the progress bar and line show *x GB of y GB - about n min left - n MB/s*, and the status *Downloading* with a percentage, *Done* with the file name and size, or *Failed* with the reason. It needs about 9 GB free on `C:`. The file is written as `.download` and renamed when complete; under 5 GB counts as failed (an error page). The BITS job keeps going if the console is closed and is picked up when it opens again. If an ISO is already in `C:\ISOimages`, **Download** asks before downloading again. **Open page** opens the Evaluation Center page for a browser download. Step 7 is optional and not counted in the header.

**Evaluation VHDX on the admin station (optional):** step 8 has a **Copy the Windows Server 2025 evaluation VHDX (from step 2) into C:\VHDimages in ContosoADM1** checkbox. It is unticked each time the Host Console opens; when ticked, the card shows `05.Host-CopyScriptsToVM.ps1 -CopyServerVhd` and **Run** passes that switch. Run by hand, script 05 copies the VHDX only with `-CopyServerVhd`. The copy is a multi-gigabyte file over the Hyper-V Guest Service Interface, so it takes several minutes. It is copied once: `Copy-VMFile` runs without `-Force`, so when the file is already in the VM Hyper-V reports that it exists and step 8 skips it. If a copy was interrupted, delete the partial file in the admin station's `C:\VHDimages` and run step 8 again with the box ticked. A missing VHDX on the host or a failed copy (for example, not enough space on the VM's `C:`) shows a warning; the scripts and shortcuts are still delivered.

Choose **Run**, answer the script's prompts, then close its PowerShell window when finished. While the window is open, the step's button is a pulsing blue **Running...** button with a spinning ring; click it to bring the step's window (titled *ALF step - <script>*) to the front. Status refreshes automatically every ten seconds or with **Refresh status**. After a restart, sign in and reopen the same launcher; pending name changes show **Restart required**. Incomplete preceding setup produces a Host Console-style warning with **Run anyway**, not confirmation checkpoints. Probe failures and interrupted/failed runs remain visible.

Role-specific state (`ALFGuestConsole-<Role>-State.json`) and execution receipts remain beside the scripts; no credentials are added. Running processes are restored only when both PID and start time match. Closing the console does not stop its script. The short handoff note does not verify another VM, Azure Policy/RBAC or deployment. Cluster-owned disks are not expected to remain RAW; detected lab-cluster membership protects them from setup reruns without claiming cluster/storage health.

**v2.0.19 state-save error:** `Replace ... The path is not of a legal form` comes from console progress saving, not domain promotion. v2.0.20 corrects the Windows PowerShell null-backup argument while keeping atomic saves. Refresh/redeliver the complete console, retain state files, reopen and retry the affected step; do not delete the domain or rerun completed network/disk setup to fix this error.

**Before cluster deployment, RAW disks with no non-primordial storage pool are ready for pooling.** The console does not require or create a pool during node preparation. An actual existing pool, non-RAW/offline/read-only disks, wrong disk count or a storage-provider error still prevents a false readiness result.

**Launcher encoding:** all `.cmd` launchers use ASCII without a byte-order mark. This prevents garbage before `@echo off`; future rollout retains the same encoding while PowerShell/text files stay UTF-8. Non-ASCII text in a CMD template is reported rather than silently replaced. Refresh the complete release and redeliver launchers; do not change execution policy or rerun guest disk cleanup to fix encoding.

**DC/admin display:** opening the console leaves the current resolution unchanged for local and domain users. Click **1600 x 900 display** or **1920 x 1080 display** only when you want to change that desktop session. Windows tests the mode before applying it and the console verifies the resulting size; an already-correct mode is left alone. The button matching the current desktop size is blue; the other is normal. Unsupported or RDP/VMConnect enhanced-session-controlled modes show a warning only after a manual request; set client-controlled resolution in the connection client instead. **Turn off display: 2 hours** sets *Turn off the display* in the active power plan to 2 hours (`powercfg /change monitor-timeout-ac 120` and `monitor-timeout-dc 120`) and is blue while it is 2 hours; it does not change screen-saver, lock or RDP idle policies, so a sign-in prompt caused by those still appears. Nodes retain their default display and do not show these buttons, and no logon task, host VM video setting or time policy is changed.

**GUI compatibility trial:** at your request, all three roles attempt WPF. Azure Local/Server Core installations may lack the required WPF components. Start from SConfig option 15: `cd C:\ISO`, then `.\Launch-ALFNodeConsole.cmd`. If WPF cannot load/create a window, the console reports the problem and runs no configuration; report that result and use the numbered scripts individually. No GUI features are installed automatically. New guest launchers do not bypass execution policy or unblock files. If execution is blocked, follow your organization's approved script-signing process rather than weakening Windows protections.

## 2. ALF Lab Builder - Host Console (on the lab host)

`Launch-ALFHostConsole.cmd` opens a window on the host VM that runs the host-side steps for you.
It asks for administrator rights and expects to run from `C:\ISO`, with the rolled-out scripts.
The line under the title shows the host's name, processors, memory and free space, then a **Hyper-V capable** badge before the scripts folder: green **Yes**, red **No** when this Azure VM size can't run Hyper-V (resize the VM before building anything), or amber **Unknown** when the check can't tell. Hover over it for the reason; **Refresh status** checks again.

| Step | What it runs |
|---|---|
| 1. Prepare the data disk | `01.Host-PrepareDataDisk.ps1 -DiskOnly` - time zone, **ALF Host Console** desktop shortcut, Hyper-V check (nested virtualization), `F:`, `C:\ISO`, `F:\VMs` |
| 2. Download the Windows Server 2025 evaluation VHDX | Downloads in the console, with a progress bar |
| 3. Download the Azure Local ISO | Downloads the planned image release in the console, with a progress bar |
| 4. Install Hyper-V | `02.Host-InstallHyperV.ps1` (restarts the host - open the console again afterwards) |
| 5. Create the virtual switches | `03.Host-CreateVMSwitches.ps1` |
| 6. Create the domain controller VM | `04dc.Host-CreateDCVM.ps1` |
| 7. Create the admin station VM | `04adm.Host-CreateAdminStationVM.ps1` |
| 8. Copy files into ContosoDC1 and ContosoADM1 virtual machine folders | `05.Host-CopyScriptsToVM.ps1` - confirms Hyper-V time sync is disabled, copies consoles and files into `C:\ISO` and adds the console shortcuts to all users' desktops. Tick the optional **Copy the Windows Server 2025 evaluation VHDX** box (unticked when the console opens) to run it with `-CopyServerVhd`, which copies it into `C:\VHDimages` in the admin station |
| 9. Create the Azure Local node VMs | `10.Host-CreateNodeVMs.ps1` - status: one line per planned node, `<VMName>: <Hyper-V state>` (for example Running or Off) or `<VMName>: Absent` when the VM does not exist yet. A yellow banner below it says to finish the Azure Stack HCI OS installation in each node's Hyper-V console and set a long, complex Administrator password (at least 14 characters) before step 10 |
| 10. Prepare the nodes | `11.Host-PrepareNodes.ps1` - four bullets: targets the step-9 VM names, confirms Hyper-V Time Synchronization is disabled, copies the configuration scripts into `C:\ISO` of each VM, and says to use `C:\ISO\Launch-ALFNodeConsole.cmd` in each node (SConfig option 15 for a PowerShell prompt). Status: Synchronized / Not Synchronized and the last verification per node, or Absent for a node VM that does not exist |

- **Step 9 node count and names:** pick **Number of nodes** (2 to 16; it starts at the Planning Console's **Number of Azure Local nodes**, default 2, until you apply a selection); a **Node N name** box appears for each node, and new boxes are pre-filled with the next free number (for example `AzL2001Node3`). Edit the names if needed, then click **Apply node names** before Run. For example, change `AzL2001Node1` / `AzL2001Node2` to `AzL2001Node3` / `AzL2001Node4`. Both node steps are disabled while edits are unapplied. Names must be distinct, 1-15 letters/digits/hyphens, start with a letter/digit, and not be entirely numeric; they cannot match the host, DC or admin station.
- The applied names are saved on the host in `ALFHostConsole-Nodes.json` beside the scripts. **Steps 9 and 10**, their status checks, and scripts 10/11 run manually all use them. Script 11 generates each node's configure script with the selected name. Node 1 gets the first address of the planned node IP range, node 2 the next, and so on.
- **More than 2 nodes:** every node gets the planned node RAM/vCPUs, so the default 96 GB host fits only 2 nodes; plan the count and a larger host size in the Planning Console first (script 10 stops before creating any VM if the nodes don't fit). The default node IP range `.51 - .59` holds 9 nodes; for 10 or more, widen **Node IP range** (and move the cluster resources range) in the Planning Console and roll out the scripts again. **Apply node names** refuses a count the range can't hold.
- **Step 10 destinations and console:** the card shows the applied VM names and the files copied to `C:\ISO` **inside each selected VM**. Look for `Launch-ALFNodeConsole.cmd`, `ALFGuestConsole.ps1`, `ALFGuestStepRunner.ps1`, `ALFGuestStatus.ps1`, `ALFGuestDisplay.ps1`, `12.Node-Configure.ps1`, `14.Node-ArcRegister.ps1` and `AzureLocal-DeploymentTroubleshooter.ps1`. There is no standalone `ALFNodeConsole.ps1`; the launcher opens the shared console with `-Role Node`.
- Step 10 uses PowerShell Direct to verify every delivered file's SHA-256 against the host copy. Missing/stopped VMs, failed guest sign-in, adapter errors, copy failures or missing/mismatched guest files make the step fail, with per-VM results. A verified-delivery receipt is saved to `C:\ISO\Generated\<VMName>\ALFNodeDelivery.json` **on the host** only after verification. The Host Console no longer treats a generated host script as proof of delivery. Status reports the last verification time; it is not continuous monitoring of guest files. Each node gets two status lines: `<VMName>: Synchronized` (the receipt matches the current scripts) or `<VMName>: Not Synchronized`, then `Copies last verified: <yyyy-MM-dd> at <HH:mm>` in the host's local time (`never` when there is no receipt for that VM, and a single line `<VMName>: Absent` when the VM does not exist). After a script update the node shows Not Synchronized with the time of the older copies, plus `Changed since: <file> - run step 10` (up to two file names, otherwise the number of files), until step 10 runs again. If files disappear later, rerun step 10 to verify/deliver again. Old generated folders without receipts require a rerun.
- **v2.0.14 fixes a false duplicate-destination error** in step 10 even with zero extra files. Refresh the host scripts and rerun step 10; do not delete NodeFiles contents merely because an older version reported a duplicate. A genuine collision now names the guest path and both source files.
- When troubleshooting, keep the complete current rollout in host `C:\ISO`, retain `ALFHostConsole-Nodes.json`, check the applied VM names in step 9, then rerun step 10 and read its per-VM summary. Do not rerun guest configuration step 12 merely to obtain the console; that step can clean data disks.
- Applying does **not** rename/delete existing VMs, change the Planning Console plan, or change cluster/resource names. Node run history is tied to the selected names. To revert, re-enter the planned names and Apply (or close the console and remove `ALFHostConsole-Nodes.json`). Keep this host-local file when refreshing rollout files. The v2.0.17 helper `ALFNodeSettings.ps1` must be copied with the host scripts.
- **Run** opens the script in its own PowerShell window, so you can read its output and answer its
  questions. The console marks the step done when the window closes. While the window is open, that
  step's button is a pulsing blue **Running...** button with a spinning ring (the other Run buttons
  wait, greyed out); click it to bring the step's window to the front if it is hidden behind others.
- **Status** is read from the host itself (is `F:` there, is Hyper-V installed, does the VM exist),
  so it's right even if you ran a script by hand. **Refresh status** checks again.
- **Downloads** use BITS, show size, speed and time left, and carry on if you close the console -
  open it again to see the progress. If BITS fails, the console switches to a direct download.
  The image names and links come from `01.Host-PrepareDataDisk.ps1`; **Open page** opens the
  download page if a link has expired. For step 3 (Azure Local ISO) that is Microsoft's
  [OS image tracking table](https://github.com/Azure-Samples/AzureLocal/blob/main/os-image/os-image-tracking-table.md),
  which lists every Azure Local solution version with its OS image download link.
- Steps that should be done first are checked, and you're warned (not blocked) if they aren't.
- A yellow banner warns if the scripts aren't rolled out, aren't in `C:\ISO`, or are from a different version.


**Host and guest time zones are optional:** scripts 01, 06dc, 08adm and 12 attempt the planned Windows time-zone ID. Any ID unavailable on the destination, including `Manitoba Standard Time`, falls back to `Eastern Standard Time`. If Eastern is also unavailable, or lookup/setting fails, a warning is printed and setup continues. Blank/unfilled values keep the current zone. Host Console step 1 (script 01, also with `-DiskOnly`) goes further: if the planned zone can't be set for any reason (including a lookup or Set-TimeZone failure) it tries Eastern Standard Time, and only warns if that fails too; actual disk/folder errors still fail normally. This changes display time only, not time synchronization, and the requested plan value is retained. Do not rerun the complete node-configure script just to change its time zone, because its storage cleanup is destructive.

**Host Console desktop shortcut:** step 1 (script 01) saves `ALF Host Console.lnk` on the desktop of the account running it (the account you signed in with; elevating keeps the same account). It opens `Launch-ALFHostConsole.cmd` in the scripts folder (normally `C:\ISO`), which asks for administrator rights. It is made before the Hyper-V check, so you can reopen the console after resizing the VM or after the Hyper-V restart, and each run of step 1 refreshes it. If the launcher is missing or the shortcut can't be saved, step 1 warns and carries on.

Scripts ask for passwords when they're needed: the host VM admin (00), the LCM
account (09dc) and the nodes' built-in Administrator (11). They're never saved or displayed.
Script 07dc doesn't ask for a DSRM (Directory Services Restore Mode) password: the lab never uses
it, so the script sets a random 32-character one that is never shown or saved. If you ever need
DSRM, set a new password on the DC as a domain admin with
`ntdsutil "set dsrm password" "reset password on server null" quit quit`.

**One exception, by choice:** the **second local admin password** (Lab Builder group 7) can be
entered in the Lab Builder. It's then saved in **plain text** in `LabValues.json` and injected
into `12.Node-Configure.ps1` (and the per-node copies script 11 makes), so the nodes are configured
without typing it. Leave it empty and script 12 asks for it on each node instead.
**The security of the JSON file and the rolled-out scripts is your responsibility.**
`Export for sharing` empties it.

**Choosing and remembering passwords is your responsibility.**

## Things to know

- **Hyper-V Time Synchronization is disabled for all nested VMs** (ContosoDC1, the admin station and every selected Azure Local node) by creation scripts 04dc/04adm/10. Guest Service Interface remains enabled for file delivery. Windows Time inside the guest retains its configured source; domain members normally follow the domain hierarchy (ContosoDC1 in this single-DC lab). The lab does not set manual NTP peers or change Windows Time policy. The DC's upstream source still needs to be valid/reachable; disabling integration does not by itself configure upstream NTP. Check `w32tm /query /source` in each guest after startup/domain join. Time-zone selection is a separate optional display setting.
- **Existing VMs:** after refreshing host rollout files, host step **8** (script 05) disables Time Synchronization for DC/admin and step **10** (script 11) disables it for the applied nodes, without recreating VMs or running guest storage cleanup. To change only this integration setting, untick **Time synchronization** in Hyper-V Manager for each of those VMs; leave other integration services unchanged. Do not rerun creation scripts to recreate the DC/admin.

- **Azure Policy in customer tenants.** Inherited policies can act on the nodes as soon as they
  register with Arc - the symptom is nodes showing *Connected* while deployment operations time
  out. Review policies before and after registration (Azure button 3, scripts 13 and 15) and
  agree any exemptions with the customer.
- **Globally unique names.** Key vault and storage account names are unique across all of Azure.
  Deleted Key vaults keep their name for up to 90 days unless purged.
- **Spot VMs** are cheap for building, but can be evicted during the ~2.5-hour deployment.
  A Spot VM can't be switched to regular pricing - it has to be recreated from its disks.
- **Licences.** The Windows Server evaluation lasts 180 days; the Azure Local download includes a
  60-day trial.

## Version

**2.1.4** - see `CHANGELOG.md`. The version is shown at the top of the Lab Builder window, in `VERSION.txt`, in the zip file name and in the header of every script (`# Version: ALF Lab Builder x.y.z`), so a single file copied in on its own can be identified. **Roll out scripts** warns about any script from a different version. It goes up with every change.
