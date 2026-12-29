# Proxmox VE Monitoring: Installation Guide

This guide shows you how to monitor Proxmox VE with LogicMonitor. Follow the steps in order, from
Step 1 to Step 10. Step 11 is optional.
The [Appendix](#appendix-how-the-suite-works) explains how the modules work and lists all settings.
You do not need it for the installation.

The same steps work for a Proxmox VE cluster and for a single Proxmox VE host.

LogicMonitor does not maintain or support these modules.

Other pages:

- [Troubleshooting](proxmox-ve-troubleshooting.md): how to fix problems
- [Upgrading](proxmox-ve-upgrading.md): how to move from an older version

## Words Used in This Guide

| Word | Meaning |
|---|---|
| Node | One Proxmox VE server |
| Cluster | A group of nodes that work together |
| Guest | A virtual machine (VM) or a container |
| Collector | The LogicMonitor program, on a server in your network, that collects the data |
| Portal | Your LogicMonitor website |
| Resource | One device in your LogicMonitor portal |
| Module | A file that tells LogicMonitor what data to collect |
| NetScan | A LogicMonitor job that finds devices and adds them to your portal |
| Token | A long text that a program uses to sign in, like a password |

## Step 1: Check the Requirements

Make sure you have all of these:

- **Proxmox VE 9.** The modules were tested on version 9.2.3. They should also work on version 8, but
  this is not tested yet.
- **Root access** to one Proxmox VE node.
- **A LogicMonitor user** that can add modules, dashboards, NetScans, users and roles.
- **A Collector**, version 32.400 or later.

The Collector must be able to reach **every** node in these two ways:

| Connection | Why it is needed |
|---|---|
| HTTPS on TCP port 8006 | The modules read their data from this port |
| Ping (ICMP) | LogicMonitor uses ping to decide if a node is up. If ping is blocked, the node shows as down and you do not get its alerts |

If there is a firewall between the Collector and the nodes, open both now. The modules do not use
the Collector's proxy settings, so the Collector needs a direct connection.

**Cost:** Each resource uses one LogicMonitor host unit. This guide adds one resource for each node.
For example, a cluster of 3 nodes uses 3 host units. If your cluster has its own address, it uses
one more.

## Step 2: Download the Files

1. Open the [latest release](https://github.com/PhilTheITGuy-USA/Proxmox-LogicModule.v2/releases/latest)
   on GitHub.
2. Under **Assets**, download the file `Proxmox-VE-v<version>.zip`.
3. Unzip the file on your computer.

You now have these folders:

| Folder | What is in it | Used in |
|---|---|---|
| `modules` | The LogicMonitor modules | Step 6 |
| `dashboards` | Two dashboards | Step 7 |
| `netscan` | The NetScan script | Step 8 |
| `tools` | Scripts that import the modules for you (optional) | Step 6 |

**Note:** Use the release zip, not the green **Code** button on GitHub. The `modules` folder you get
from the **Code** button holds source files, and LogicMonitor cannot import them.

## Step 3: Create a Proxmox VE API Token

LogicMonitor uses this token to read data from Proxmox VE. The token can only read. It cannot
change anything.

1. Sign in to one node as `root`, with SSH or with the **Shell** button in the Proxmox VE web page.
   For a cluster, do this on one node only.
2. Run these four commands, one at a time:

   ```sh
   pveum user add monitor@pve --comment 'LogicMonitor'
   pveum acl modify / --users monitor@pve --roles PVEAuditor
   pveum user token add monitor@pve logicmonitor --privsep 1
   pveum acl modify / --tokens 'monitor@pve!logicmonitor' --roles PVEAuditor
   ```

3. The third command shows a secret in the `value` row. **Copy it now.** Proxmox VE shows it only
   once.
4. Put the token name and the secret together, with `=` between them and no spaces:

   ```
   monitor@pve!logicmonitor=<secret>
   ```

5. Save this full text in a safe place. This guide calls it the **Proxmox token**. You need it in
   Step 4 and Step 8.

**Important:** Do not skip the fourth command. Without it, the token works but sees no data.

**Note:** If you have more than one cluster, create one token for each cluster.

## Step 4: Test the Proxmox Token

Do this test on the Collector server. It checks the network and the token together.

1. Copy the command for your Collector.

   On Linux:

   ```sh
   curl -k -H 'Authorization: PVEAPIToken=<Proxmox token>' https://<node address>:8006/api2/json/cluster/resources
   ```

   On Windows, in PowerShell (type `curl.exe`, not `curl`):

   ```powershell
   curl.exe -k -H 'Authorization: PVEAPIToken=<Proxmox token>' https://<node address>:8006/api2/json/cluster/resources
   ```

2. Replace `<Proxmox token>` with the full text from Step 3. Replace `<node address>` with the IP
   address of a node. Keep the single quotes (`'`).
3. Run the command and look at the result:

   | Result | Meaning | What to do |
   |---|---|---|
   | A long text with the names of your nodes and guests | The test passed | Go to Step 5 |
   | `{"data":[]}` | The token has no permissions | Run the fourth command in Step 3 again |
   | Error `401` | The token is wrong | Check that you copied the full token |
   | Error `403` | The token does not have enough permissions | Run the second and fourth commands in Step 3 again |
   | No answer, or a connection error | The Collector cannot reach the node | Open port 8006 in your firewall |

4. If you have more than one node, run the command again with the address of each node.
5. Ping each node from the Collector server. Every node must answer.

## Step 5: Create a LogicMonitor API Token

The NetScan uses this token to look at the resources you already have, so that it does not add the
same device twice. The token can only read.

If you want guests as resources (Step 11), you must have this token. For all other setups, we still
recommend it.

1. In LogicMonitor, go to **Settings > Users and Roles > Roles** and select **Add**.
2. Name the role `NetScan Read`.
3. Give the role **View** permission on **Resources**, for **all** resource groups. Do not give it
   any other permission. Save the role.
4. Go to **Users** and add an API-only user. Name it `netscan-proxmox` and give it the
   `NetScan Read` role.
5. Open the new user. Select **API Tokens > Add** and choose an **LMv1** token.
6. Copy the **Access ID** and the **Access Key**. LogicMonitor shows the key only once. You need both
   in Step 8.

**Note:** We tested this with LogicMonitor's own **readonly** role. The smaller `NetScan Read` role
should also work, but it is not tested yet. If the NetScan report in Step 9 says
`LogicMonitor API unavailable`, give the user the **readonly** role instead.

**Note:** You can use the same LogicMonitor token for all your Proxmox VE clusters.

## Step 6: Import the LogicModules

All the files are in the `modules` folder from Step 2. You can import them one at a time, as shown
here. Or a script can import all 25 for you: see [Import with a Script](#import-with-a-script-optional).

The order is important.

1. In LogicMonitor, go to **Modules > My Module Toolbox**.
2. Select **Add > Import from file**.
3. Import these three files first:
   - `Proxmox_VE_Info.json`
   - `addERI_Proxmox_VE_Node.json`
   - `addERI_Proxmox_VE_GuestResource.json`
4. Import all the other files in the `modules` folder in the same way.
5. Search for `Proxmox` in **My Module Toolbox**. You should see 25 modules.

You do not need to change any settings in the modules. They start to work after the NetScan adds
your nodes.

### Import with a Script (Optional)

The script imports all 25 files for you, in the correct order.

**Important:** The script **replaces** Proxmox VE modules that are already in your portal. If you
changed alert thresholds in a module itself, those changes are lost. Thresholds that you set on a
group or a resource stay.

You need an API token from a LogicMonitor user who can add modules. You can use an **LMv1** token
(an Access ID and an Access Key) or a **Bearer** token. The token from Step 5 can only read, so it
does not work here.

**On a Mac or Linux:**

1. Open **Terminal**.
2. Go to the folder you unzipped in Step 2. For example:

   ```sh
   cd ~/Downloads/Proxmox-VE-v<version>
   ```

3. Run the script:

   ```sh
   bash tools/import-modules.sh
   ```

   To keep the thresholds you changed in the modules, use this command instead:

   ```sh
   bash tools/import-modules.sh --preserve DATAPOINT_ALERT_THRESHOLDS
   ```

4. Enter your portal name when the script asks for it.
5. Enter your token:
   - **LMv1 token:** enter the Access ID, then the Access Key.
   - **Bearer token:** press Return when the script asks for the Access ID. Then enter the token.

   You do not see the key or the token while you type or paste it.

**On Windows:**

1. Open **PowerShell 7**. The older Windows PowerShell does not work.
2. Go to the folder you unzipped in Step 2.
3. Run these commands, one at a time. You need the first command only once on each computer.

   ```powershell
   Install-Module Logic.Monitor
   Connect-LMAccount -AccessId '<Access ID>' -AccessKey '<Access Key>' -AccountName '<portal name>'
   Unblock-File .\tools\Import-Modules.ps1
   .\tools\Import-Modules.ps1
   ```

   To keep the thresholds you changed in the modules, add `-Preserve DATAPOINT_ALERT_THRESHOLDS` to
   the last command.

   If you have a Bearer token, use `Connect-LMAccount -BearerToken '<token>' -AccountName '<portal name>'`
   for the second command.

At the end, you should see `25 imported, 0 failed`. If a line has the word `FAILED`, import that file
by hand, as shown at the start of this step.

## Step 7: Import the Dashboards

1. In LogicMonitor, go to **Dashboards**.
2. Select **Add > From File**.
3. Import `Proxmox_VE.json` from the `dashboards` folder.
4. Do the same for `Proxmox_VE_Infrastructure.json`.

The dashboards are empty for now. They show data after Step 10.

## Step 8: Create the NetScan

The NetScan finds your nodes and adds them to LogicMonitor. Create **one NetScan for each cluster**,
or one for each single host.

### 8.1 Enter the Basic Settings

1. Go to **Settings > NetScans**. Select the add icon, then **Add Advanced NetScan**.
2. Enter a **Name**, for example `Proxmox VE - my cluster`.
3. Select a **NetScan Group**.
4. Select the **Collector Group** and the **Preferred Collector**. Use the Collector you tested in
   Step 4.
5. For **Discovery Method**, select **Enhanced Script NetScan**.

### 8.2 Add the Properties

1. Under **Resource Credentials Options**, select **Use custom credentials for this scan**.
2. Select **Add** and enter each property in this table. Type the names exactly as you see them.

   | Property | Value | Example |
   |---|---|---|
   | `pve.api.url` | The IP address of any node, with `https://` and `:8006` | `https://192.0.2.11:8006` |
   | `pve.token.credential` | The Proxmox token from Step 3 | `monitor@pve!logicmonitor=<secret>` |
   | `lmaccess.id` | The Access ID from Step 5 | `<Access ID>` |
   | `lmaccess.key` | The Access Key from Step 5 | `<Access Key>` |
   | `pve.api.insecure` | `true`, but only if your nodes use the certificate that Proxmox VE made for itself | `true` |

**About `pve.api.insecure`:** A new Proxmox VE node makes its own certificate, and the Collector does
not trust it. If you did not install your own certificates, add this property with the value `true`.
The Collector then does not check the certificate, so use this only on a network you trust. If your
nodes have certificates that the Collector trusts, do not add this property.

**Note:** If your cluster has its own address, such as a virtual IP, use that address in
`pve.api.url`. Most clusters do not have one, and you do not need one. See
[Giving the Cluster One Address](#giving-the-cluster-one-address-optional).

**Optional: choose where the new groups go.** The NetScan puts everything in a group named
`Proxmox VE`, at the top of your Resources tree. To use a different group, add the property
`pve.netscan.rootFolder`. Use `/` for a group inside another group, for example
`Datacenter East/Proxmox`. Choose the group before the first run. If you change it later, the
resources show in both the old group and the new one.

**Note:** Do not add a property with an empty value. LogicMonitor does not save it.

### 8.3 Add the Script

1. Leave the **Filters** section empty.
2. Under **Script**, select **Embed a Groovy script**.
3. Open `Proxmox_VE_NetScan.groovy`, from the `netscan` folder, in a text editor.
4. Copy all of the text and paste it into the script box. Do not change the script.

### 8.4 Set the Duplicate Rules

Set these three options:

| Option | Set it to |
|---|---|
| **Ignore system.ips when checking existing Resources for duplicates** | Off |
| **Exclude duplicate IP addresses** | **Matching any Monitored Resources** |
| **Criteria for updating Existing Resources** | **Resources discovered by this NetScan** |

**Important:** Never select **Do not update any existing resources**. The NetScan must update its
resources each time it runs.

**Do you already monitor these nodes in LogicMonitor?** With the options above, the NetScan does not
change those resources, and the new modules do not work on them. To use your existing resources, read
[Adopting Resources You Already Monitor](#adopting-resources-you-already-monitor)
before you continue.

### 8.5 Set the Schedule and Save

1. Under **Schedule**, select **Run this NetScan on a schedule**. We recommend every hour.
2. Select **Save and Run**.

## Step 9: Check the New Resources

1. Wait for the NetScan to finish.
2. Go to **Resources**. You should see these groups. If you set `pve.netscan.rootFolder`,
   you see your own group in place of `Proxmox VE`:

   ```
   Proxmox VE
     Cluster - <your cluster name>
       Nodes
         <one resource for each node>
   ```

   **Only if your server was never part of a cluster**, you see this instead. There is no `Nodes`
   group:

   ```
   Proxmox VE
     Host - <node name>
       <your node>
   ```

   A cluster always has the `Nodes` group, even if it has only one node. If you add guests in
   Step 11, you also see a `Guests` group.

3. Check that every node is in the list and does not show as down. A new resource can need a few
   minutes.
4. Read the NetScan report. Open the resource that has the property `pve.cluster.role` set to
   `active`. On most clusters, this is the first node. Find the property `pve.netscan.report`.

The report tells you what the NetScan did. For example, `no cluster address: active pve1, standby pve2`
is normal. It means that `pve1` collects the data for the whole cluster, and `pve2` takes over if
`pve1` goes down.

If something is wrong, use this table:

| Problem | What to do |
|---|---|
| There are no new resources | Check `pve.api.url` and `pve.token.credential` in the NetScan. Then do the test in Step 4 again |
| A node shows as down | Allow ping from the Collector to that node |
| The report says `collision` | You already monitor this device. See [Adopting Resources You Already Monitor](#adopting-resources-you-already-monitor) |
| The report says `no LogicMonitor API credentials` | Add `lmaccess.id` and `lmaccess.key` to the NetScan (Step 8.2) |
| The report says `LogicMonitor API unavailable` | Check the LogicMonitor token and its role (Step 5) |

For other problems, see [Troubleshooting](proxmox-ve-troubleshooting.md).

## Step 10: Check the Data

1. Wait about 15 minutes after the NetScan finishes.
2. Open a node resource. You should see modules with names that start with **Proxmox VE**, and their
   graphs should show data.
3. Look for **Proxmox VE Troubleshooter** on each node. This module looks for setup problems:
   - If it shows nothing, there are no problems.
   - If it shows an item, the name of the item tells you how to fix the problem.
4. Open the **Proxmox VE** dashboard. It should show your cluster.

Some data takes longer, because it changes slowly. For example, LogicMonitor checks disks every
4 hours and subscriptions every 12 hours.

**The installation is complete.** LogicMonitor now monitors your nodes, storage, backups, and all your
VMs and containers. You see the VMs and containers under the active resource from Step 9.

## Step 11: Add Guests as Resources (Optional)

Most people do not need this step. You already have the CPU, memory, disk and network data of every
guest.

Do this step only if you want each guest to be its own resource. For example, you may want to
monitor the programs inside a guest.

**Cost:** Each guest you add uses one more host unit.

1. Make sure the NetScan has `lmaccess.id` and `lmaccess.key` (Step 8.2). Without them, the NetScan
   does not add guests.
2. Open the NetScan from Step 8.
3. **First, choose which guests to add.** Under **Use custom credentials for this scan**, add one or
   more of these properties. If you add more than one, a guest must match all of them. If you add
   none, the NetScan adds every guest that has an address.

   | Property | Adds only | Example |
   |---|---|---|
   | `pve.netscan.guests.filter.tag` | Guests with this Proxmox VE tag | `monitor` |
   | `pve.netscan.guests.filter.pool` | Guests in these pools | `prod,web` |
   | `pve.netscan.guests.filter.node` | Guests on these nodes | `pve1,pve2` |
   | `pve.netscan.guests.filter.vmid` | Guests with these ID numbers | `100-199,250` |
   | `pve.netscan.guests.filter.type` | Only VMs (`qemu`) or only containers (`lxc`) | `qemu` |
   | `pve.netscan.guests.filter.status` | Only guests that are `running` or `stopped` | `running` |

4. Add the property `pve.netscan.guests` with the value `true`.
5. Select **Save and Run**.
6. Go to **Resources**. The guests are in a new group named **Guests**, next to **Nodes**.

If a guest is missing, read `pve.netscan.report` again (Step 9). If it says `no address`, the NetScan
could not find the IP address of the guest. For a VM, install the QEMU Guest Agent inside the VM and
turn on the **QEMU Guest Agent** option in Proxmox VE. Then run the NetScan again.

**Note:** On Proxmox VE 8, the token from Step 3 cannot read addresses from the guest agent. See
[Permissions](#permissions).

## What to Do Next

- To show only one cluster on a dashboard, set the dashboard token `defaultResourceGroup` to the group
  of that cluster.
- To monitor another cluster, do Steps 3, 4 and 8 to 10 again for that cluster. You do not need to
  import the modules or the dashboards again.
- To learn what each module does, see
  [LogicModules in Package](#proxmox-ve-logicmodules-in-package).
- When a new version comes out, see [Upgrading](proxmox-ve-upgrading.md).

## Appendix: How the Suite Works

You do not need this part to install the suite. It explains how the suite works and lists every
setting and module.

> **Status, October 2026.** The suite is imported into a LogicMonitor portal and runs against a
> two-node Proxmox VE 9.2.3 cluster. Anything marked *(not yet verified)* is how the suite is
> designed to behave in a setup that cluster does not have, such as Ceph, replication or a
> cluster address.

### Overview

With this suite, LogicMonitor monitors Proxmox VE clusters and standalone hosts through the Proxmox
VE REST API. One NetScan per cluster creates a resource for the cluster, one for each node and,
if you choose, one for each guest, groups them, and gives them the properties the LogicModules
apply on. Cluster-wide health, storage, Ceph, backups and every guest's hypervisor metrics are
collected by the cluster modules: on a cluster resource when the cluster has an address of its
own, otherwise on one node, with a second node standing by to take over. Each node's own health
is collected on that node.

For more information about the API, see:

- [Proxmox VE API viewer](https://pve.proxmox.com/pve-docs/api-viewer/)
- [Proxmox VE API documentation](https://pve.proxmox.com/wiki/Proxmox_VE_API)

### Compatibility

As of October 2026, the Proxmox VE package is known to be compatible with:

- Proxmox VE 9.2.3, two-node cluster (lab-verified)
- Proxmox VE 9.2.3, standalone host (lab-verified)
- Proxmox VE 8.x *(not yet verified; see [Permissions](#permissions) for the guest-agent privilege)*

Designed for up to 10 clusters of 16 nodes and 1,000 guests each. *(not yet verified at true scale)*

### Permissions

| Category | User Permissions Required |
|---|---|
| Cluster, node, storage, Ceph, backup and guest metrics | `PVEAuditor` role on `/`, propagated |
| A guest's live address (NetScan, Proxmox VE 9) | `VM.GuestAgent.Audit`, which `PVEAuditor` includes |
| A guest's live address (NetScan, Proxmox VE 8) | `VM.Monitor`, which `PVEAuditor` does not include *(not yet verified)* |
| Whether a VM's guest agent answers (VM Health, Proxmox VE 9) | `VM.GuestAgent.Audit`, which `PVEAuditor` includes |
| Whether a VM's guest agent answers (VM Health, Proxmox VE 8) | `VM.Monitor`, which `PVEAuditor` does not include *(not yet verified)* |

**Note:** Without the guest-agent privilege the NetScan still runs: it uses the address in the
guest's configuration, or the guest's name, as the hostname, and reports that it did. VM Health
leaves `AgentResponding` empty (No Data) rather than reading 0, and `Paused` still reports.

#### The Proxmox VE Token

With privilege separation on (`--privsep 1`, recommended), the token has only the rights of its own
ACL, so it needs `PVEAuditor` on `/` itself. A token created with `--privsep 0` has exactly its
user's rights instead.

#### The LogicMonitor API Token

The NetScan reads your portal's existing resources through the LogicMonitor API. It uses that
read to:

- check whether the portal already monitors a node or guest before adding it, by display name,
  hostname or address, so it never adds a duplicate (each duplicate costs a host unit);
- recognise a guest it added before by its cluster and VMID (`pve.serial`), so a guest whose IP
  address changes stays one resource instead of becoming two;
- report resources whose node or guest no longer exists in Proxmox.

**Guest resources are created only with this token.** Without it the NetScan cannot tell a new
guest from one already monitored, so it adds nodes and the cluster role but no guests, and its
report says why. The token only reads: the NetScan never changes a resource through it.

| Permission | Access | Why |
|---|---|---|
| Resources | **View**, on all resource groups | A duplicate can be in any group, for example a guest someone added over SNMP elsewhere. A role that sees only some groups misses those and lets the NetScan add a second resource |
| Everything else | None | Not used |

### Giving the Cluster One Address (Optional)

Proxmox VE has no cluster address of its own: every node manages the whole cluster. The suite
works without one. Where you already have, or want, a single address for the cluster, the
NetScan uses it for a separate cluster resource:

| Method | What it is | Notes |
|---|---|---|
| Virtual IP | keepalived (VRRP) on the nodes moves one IP between them; it must answer ping and port 8006 | Not supported by the Proxmox team. Use a free static IP; community reports advise one outside the nodes' subnet |
| Reverse proxy or load balancer | HAProxy, nginx or a commercial balancer in front of every node's port 8006 | Keeps extra software off the hypervisors; give it a certificate that names the proxy |
| DNS name | a name pointing at a VIP or proxy | As for the address it points to |
| Round-robin DNS | one name, one record per node | Works, but not recommended: LogicMonitor's ping can land on a node that is down, which flaps the cluster resource |

**Note:** Each node's own certificate does not name the shared address. Install one that does,
or set `pve.api.insecure=true` where the network is trusted.

How the cluster modules are placed:

| The cluster has | Collects normally | Stands by, and collects only when the first is down |
|---|---|---|
| an address from the table above | a cluster resource with that address as its hostname | the node with the lowest node ID |
| no address | the node with the lowest node ID | the node with the next node ID |

A resource needs an address that answers, or LogicMonitor shows it as down and holds back its
other alerts. That is why, without a cluster address, the cluster modules live on nodes.

**Recommendation:** If the cluster has an address of its own, put it in `pve.api.url`. The
NetScan's report says which arrangement it chose, for example "no cluster address: active pve1,
standby pve2".

### The NetScan

#### What It Creates

For a given Proxmox VE cluster, the Enhanced Script NetScan creates this group structure and
the resources in it:

```
Proxmox VE/                     the root group (pve.netscan.rootFolder)
  Cluster - <cluster>/          the cluster resource
    Nodes/                      one resource per node
    Guests/                     only with pve.netscan.guests=true
  Host - <node>/                a standalone host instead of Cluster - …
```

The NetScan creates only these groups, whose membership never changes: it adds a resource to a
group but never takes it out of one, so a group by pool would keep every guest that ever passed
through it. Group guests by pool, tag or node with **dynamic groups** instead, on `pve.pool`,
`pve.tags` or `pve.node` (for example, Applies To `pve.pool == "web"`); they follow the guest's
current values. Run one NetScan per cluster.

**Warning:** Each resource uses one host unit of your licence; instances do not. A cluster of
16 nodes is 16 host units, or 17 with a cluster address; each guest you add as a resource is one
more. Guest resources are
therefore off by default, and every guest's hypervisor metrics are collected on the cluster
resource either way.

A run with guests off costs two API calls plus one per node.

#### Guest Hostnames

A guest resource's hostname is the guest's live IP address, read from the container's interfaces
or the VM's guest agent on the interface that carries the guest's first network card's MAC
address (normally `net0`); else the static
address in its configuration. A guest with neither is not added, and the run reports it: its name
would not answer ping, so it would show as down. It is never replaced by a DNS name, so that
LogicMonitor's duplicate-IP check recognises a guest you already monitor. Where guest names
resolve (dynamic DNS), `pve.netscan.guest.hostname=name` uses the name instead.

**Warning:** Guest resources need the LogicMonitor API credentials. The NetScan recognises a guest
it added before by its cluster and VMID, so a guest whose address changes stays one resource;
without the credentials it cannot look, and it adds no guests rather than risk duplicates.

#### NetScan Settings

Set these as properties under **Use custom credentials for this scan**. A value whose name ends in
`.credential` is masked.

| Property | Value | Example | Required |
|---|---|---|---|
| `pve.api.url` | The API address of any node, a VIP or a DNS name for the cluster | `https://pve1.example.com:8006` | Yes |
| `pve.token.credential` | The whole token string | `monitor@pve!logicmonitor=<secret>` | Yes |
| `lmaccess.id` | The LogicMonitor API token's Access ID | `a1b2c3d4e5f6` | Required with `pve.netscan.guests=true`; recommended otherwise |
| `lmaccess.key` | The token's Access Key | `<key>` | With `lmaccess.id` |
| `pve.netscan.cluster.address` | The cluster's own address, if it is not the address in `pve.api.url` | `pve-vip.example.com` | No |

Optional settings:

| Property | Value | Examples | Default Value |
|---|---|---|---|
| `pve.api.insecure` | `true` accepts Proxmox's self-signed certificate | `true` | `false` |
| `pve.api.timeout` | Connect and read timeout, ms | `20000` | `10000` |
| `pve.api.concurrency` | Requests in flight per node in per-guest loops | `4` | `2` |
| `pve.netscan.rootFolder` | Root group name | `Datacenter East/Proxmox` | `Proxmox VE` |
| `pve.netscan.nodes` | `false` creates only the two resources that carry the cluster modules | `false` | `true` |
| `pve.netscan.node.hostname` | `ip`: the node's cluster address; `name`: its node name, which must resolve | `name` | `ip` |
| `pve.netscan.node.maxfailures` | Node checks that may fail in one run before the rest are skipped | `5` | `10` |
| `pve.netscan.guests` | `true` adds guests as resources (one host unit each) | `true` | `false` |
| `pve.netscan.guest.hostname` | `ip`: the guest's address; `name`: its name, where guest names resolve in DNS | `name` | `ip` |
| `pve.netscan.guests.unaddressed` | `true` also adds selected guests with no address the NetScan can read; they show as down | `true` | `false` |
| `skip.device.dedupe` | `true` turns duplicate checking off | `true` | `false` |
| `hostname.source` | On a duplicate: unset skips it and reports it; `lm` adopts the existing resource, keeping its hostname and display name on every run (see [Adopting Resources You Already Monitor](#adopting-resources-you-already-monitor)); `netscan` adds a second one | `lm` | unset |
| `lmapi.timelimit.sec` | Above this estimate, existing resources are looked up one at a time | `90` | `60` |

#### Guest Filters

These choose which guests become resources. A guest must pass every filter that is set; templates
never become resources.

| Property | Description | Example |
|---|---|---|
| `pve.netscan.guests.filter.pool` | Proxmox pools, comma-separated | `prod,web` |
| `pve.netscan.guests.filter.tag` | Proxmox tags, comma-separated | `monitor` |
| `pve.netscan.guests.filter.node` | Node names, comma-separated | `pve1,pve2` |
| `pve.netscan.guests.filter.vmid` | VMIDs and ranges | `100-199,250` |
| `pve.netscan.guests.filter.type` | `qemu` or `lxc` | `qemu` |
| `pve.netscan.guests.filter.status` | `running` or `stopped` | `running` |

Whether the Filters section's own rows also apply to these is *(not yet verified)*; setting
them as properties always works.

#### Adopting Resources You Already Monitor

To have the NetScan **adopt** nodes or guests you already monitor (over SNMP or WMI, for example),
so they gain the Proxmox properties and groups instead of being skipped:

1. Add the LogicMonitor API token to the NetScan (`lmaccess.id` and `lmaccess.key`).
2. Add the property `hostname.source` with the value `lm`.
3. Set **Criteria for updating Existing Resources** to **All matching resources**.
4. Set **Exclude duplicate IP addresses** to **Matching resources in these resource groups** and
   select no group, or an empty one. Adoption under the default exclusion is *(not yet verified)*.

An adopted resource keeps its hostname, display name, categories and history, and stays in its own
groups as well; the run's report lists it as `adopted:`.

### Manually Assigning Properties to Resources

Without the NetScan, the modules apply only to resources you set up by hand. If you add resources
through the Advanced NetScan, it sets every property below and keeps it
current. Add resources manually only where a NetScan cannot run, and give each the category of
its role in `system.categories`. The suite has no `addCategory_*` PropertySource that would set
them for you: the modules apply only by these categories and `pve.cluster.role`, so that a
module never applies itself to a resource that is not Proxmox.

#### Cluster Role

The resources that carry the cluster modules: a cluster resource and a standby node, or two
nodes. A node carrying the role keeps its node properties too.

| Property | Value | Example values | Required |
|---|---|---|---|
| `system.categories` | `ProxmoxVE_Cluster` on a cluster resource; `ProxmoxVE_Node` on a node; both on a standalone host | `ProxmoxVE_Cluster` | Yes |
| `pve.cluster.role` | `active`, `standby` or `none`; the cluster modules apply where it is `active` or `standby` | `standby` | Yes |
| `pve.cluster.active` | On the standby: the active node's name, or `address:<host>` for a cluster resource; `none` elsewhere | `address:pve-vip.example.com` | Yes |
| `pve.token.credential` | The whole token string | `monitor@pve!logicmonitor=<secret>` | Yes |
| `pve.api.url` | API address | `https://pve-vip.example.com:8006` | Yes |
| `pve.api.hosts` | Every node's address, for failover | `10.0.0.11,10.0.0.12` | Recommended |
| `pve.cluster` | The cluster name | `prod-east` | Yes |
| `pve.api.insecure` | Accept self-signed certificates | `true` | No |

#### Node Resource

| Property | Value | Example values | Required |
|---|---|---|---|
| `system.categories` | `ProxmoxVE_Node` | `ProxmoxVE_Node` | Yes |
| `pve.token.credential` | The cluster's token string | `monitor@pve!logicmonitor=<secret>` | Yes |
| `pve.node` | The node's Proxmox name, as `pvecm nodes` shows it | `pve1` | Recommended; otherwise the node asks the API which node it is |
| `pve.cluster` | The cluster name | `prod-east` | Recommended |
| `pve.api.insecure` | Accept self-signed certificates | `true` | No |

The node's hostname should be its cluster address, so its topology vertex matches without SNMP.

#### Guest Resources Monitored From Inside

A guest that you monitor as its own resource, over SNMP or WMI, is labelled a virtual machine
(`VirtualMachineResource`) on topology maps by `addERI_Proxmox_VE_GuestResource`, which
recognises the guest by its MAC address. A guest that the NetScan created or adopted needs nothing
here: the NetScan sets `pve.guest.mac` from Proxmox, and that is used whatever the prefix.

Without the NetScan, the module recognises a Linux or Windows resource whose
`auto.network.mac_address` starts with `bc:24:11`, Proxmox's default guest prefix. If your
cluster hands out a different prefix (**Datacenter > Options > MAC address prefix**), set it on
the resource group that holds those guests:

| Property | Value | Example values | Required |
|---|---|---|---|
| `pve.guest.mac_prefix` | The MAC prefixes your guests use, comma-separated, in either case | `bc:24:11,02:00:00` | Only if the cluster's prefix is not `bc:24:11` |

The list replaces the default rather than adding to it, so include `bc:24:11` if guests still use
it. A resource whose MAC matches none of the prefixes is left as it is. Not covered: a guest NIC
given a hand-set MAC outside every prefix, a resource whose `auto.network.mac_address` is a
different NIC's MAC, and guests that are neither Linux nor Windows, such as virtual firewalls and
routers, which keep the type their own modules give them.

### Considerations

#### Licensing

Every resource is one host unit; instances are free. At 10 clusters of 16 nodes with guests off,
the suite uses 160 host units, or up to 170 if every cluster has an address of its own and so a
cluster resource. Each guest added as a resource adds one.

#### Collector Proxies

The modules connect to Proxmox directly and do not use the Collector's proxy settings. The
Collector needs a direct route to port 8006 on every node.

#### Modifying the API Port or URL

If the API is behind a VIP, a load balancer or a nonstandard port, set `pve.api.url` to it. The
cluster modules fail over across `pve.api.hosts` when that address does not answer; node modules
always ask their own node.

#### Units

Each datapoint's name ends in its unit: `Bytes`, `MB`, `GB`, `Percent`, `Ms`, `Seconds`, `Hours`
or `Days`, or, for a count per second, `IOPS` or `Rate`. MB and GB are decimal (10^6 and 10^9 bytes), as drive and link capacities are
labelled. The units follow the figure's use, so they differ between modules:

| Unit | Modules |
|---|---|
| Bytes, as Proxmox or Ceph reports them | Node Detail (memory, swap, root filesystem, KSM), Cluster Status (memory), Ceph and Ceph OSD (raw use) |
| MB, and MB per second for rates | Guest Performance (memory, balloon, network, disk and guest swap rates) |
| Milliseconds | Guest Performance (disk latency), Ceph OSD (commit and apply latency) |
| GB | Storage Capacity, Node Disks, Backups (latest backup size), Guest Performance (disk) |

LogicMonitor prints a byte count of that size in scientific notation, so the capacities that
dashboard tables show are in GB.

#### When Nodes and Guests Come and Go

Two things keep LogicMonitor in step with Proxmox. The NetScan adds **resources**. Active Discovery
adds **instances**, the items listed under each module on a resource.

| | NetScan | Active Discovery |
|---|---|---|
| What it adds | A resource for each node, for the cluster if it has its own address, and for guests if you turn that on | Guests, nodes, storage, disks, services, backups and other items, as instances |
| How often it runs | On the schedule you set in Step 8.5. We recommend every hour | Every hour for most modules. Every 15 minutes for Backups and Troubleshooter. Once a day for Node Disks, Node Services and Node Certificates |
| What it removes | Nothing | Some instances. See [Instances That Disappear](#instances-that-disappear) |

Active Discovery is off in three modules: Cluster Ceph, Node Detail and Node Subscription. This is correct.
They collect one set of values for the whole resource, so they have no instances to find.

**A new guest** appears under Guest Status within about an hour. It gets its own resource only if the
NetScan is set to create guest resources, and only if the guest passes your filters.

**A new node** appears under Cluster Nodes within about an hour. The next NetScan run adds its
resource, and the node's own modules then start to collect.

**A guest that moves to another node** keeps its instances and its history.

**A node or guest that is only stopped or offline** is not removed. It stays in LogicMonitor and shows
as down.

**A node or guest that you remove from Proxmox** keeps its resource, because the NetScan never
deletes. The resource can alert as down, and it still counts as a host unit, until you delete it. If
the NetScan has a LogicMonitor API token, its report lists these resources as `orphan`. To read the
report, open the cluster's active resource and find the property `pve.netscan.report`.

To retire a guest:

1. Remove the guest from Proxmox.
2. If the guest has its own resource, delete that resource in LogicMonitor.

Its instances leave the Resources tree at the next discovery.

To retire a node:

1. Remove the node from the Proxmox cluster.
2. Run the NetScan. If the node held the cluster role, this gives the role to another node.
3. Delete the node's resource in LogicMonitor.
4. Open each resource that has the cluster role: the active one and the standby one. Under Cluster
   Nodes and Storage Capacity, delete the instances of the node you removed.

#### Instances That Disappear

When Active Discovery stops finding something, what happens depends on whether its going away is
normal or is itself the problem:

| When discovery no longer finds it | Modules | What happens |
|---|---|---|
| Normal: the object was removed | Guest Status, Guest Performance, Snapshots, VM Health, Backups, Replication, SDN, Node Network, Troubleshooter | The instance leaves the Resources tree; its history is kept 30 days and comes back if the object does |
| The problem: a pool, disk or service went missing | Storage Pools, Storage Capacity, Node Disks, Node Services, Node Certificates, Cluster Nodes, Cluster Status, Ceph OSD, Ceph Pools | The instance stays, with its history, and reads No Data; delete it by hand once the object is gone for good. A disk Proxmox stops listing raises an error instead (Node Disks' `Present`), since a disk that fails off its bus can no longer report SMART |

Proxmox hides from a token what it may not see instead of refusing the request, so to a token
without `VM.Audit` a cluster seems to have no guests, backups or replication jobs. When a module
in the first row finds nothing, it checks the token's own permissions: if the token could not
have seen the objects, discovery fails and names the missing privilege, and the instances stay.
A discovery that fails to read Proxmox fails the same way, rather than retire what it could not
read. *(Seen on the lab for the guest modules, Backups, SDN and Node Network; not yet verified for
Replication.)*

No datapoint alerts on No Data, as in LogicMonitor's own hypervisor modules, so a kept instance
that stops reporting turns grey rather than raising an alert. When collection itself breaks, the
Troubleshooter's instances say why.

#### Guest Names

A guest's instances, such as those under Guest Status, Guest Performance and Snapshots, always show
its name in Proxmox. Renaming its resource in LogicMonitor changes the resource only, so the two
names can differ. To change an instance's name, rename the guest in Proxmox. The instance updates
at the next discovery, within the hour, and keeps its history, because its identity is the guest's
ID and not its name.

This is deliberate:

- **An instance is the hypervisor's view of a guest.** During an incident, the Proxmox name is what
  you need to find the guest in Proxmox.
- **Every guest has instances, but only some have resources.** Guests are added as resources by
  choice, so using resource names would leave a mix of the two kinds of name.
- **The cluster modules read Proxmox, not LogicMonitor.** Reading resource names would put portal
  credentials on every cluster resource, for a label.
- **A name that changes with the portal could break what matches on it,** such as an alert rule
  that matches an instance name.
- **LogicMonitor's own suites do the same.** Their vSphere and Citrix Virtual Apps and Desktops VM
  modules name instances from vCenter and Citrix, and never read the resource's name.

### Proxmox VE LogicModules in Package

Proxmox VE modules are organised by the resource role they apply to. No module
replaces another.

**Proxmox VE Cluster modules** (apply where `pve.cluster.role` is `active` or `standby`; only the active resource collects)

| Display Name | Type | Description | Replaces |
|---|---|---|---|
| Proxmox VE Cluster Status | DataSource | Quorum, HA manager health, migrations, nodes online and a cluster health score, the lowest of five areas | — |
| Proxmox VE Cluster Nodes | DataSource | Each node's online state, seen from the cluster | — |
| Proxmox VE Cluster Guest Status | DataSource | Power state, lock and HA state of every VM and container | — |
| Proxmox VE Cluster Guest Performance | DataSource | CPU, memory, network and disk of every VM and container; CPU/IO/memory pressure, with alerts on sustained CPU contention and memory thrashing; for VMs, ballooning, swap-in, disk IOPS and disk latency | — |
| Proxmox VE Cluster VM Health | DataSource | Each VM that QEMU has paused while Proxmox reads it as running (a full or failed storage), and each VM whose guest agent stops answering (a hung guest) | — |
| Proxmox VE Cluster Storage Capacity | DataSource | Capacity and availability of every storage, per node, with fullness scaled to its size | — |
| Proxmox VE Cluster Ceph | DataSource | Ceph health, placement groups and capacity | — |
| Proxmox VE Cluster Ceph OSD | DataSource | Each OSD's state, fill level and latency | — |
| Proxmox VE Cluster Ceph Pools | DataSource | Each Ceph pool's use and replication | — |
| Proxmox VE Cluster SDN | DataSource | State of each SDN zone and VNet across the nodes | — |
| Proxmox VE Cluster Backups | DataSource | Backup jobs, each guest's last backup, unprotected guests | — |
| Proxmox VE Cluster Snapshots | DataSource | Snapshot count and age per guest, hourly | — |
| `Proxmox_VE_Cluster_Topology` | TopologySource | The map, modelled on vSphere's: cluster, nodes and guests; storage (stores, pools, disks, Ceph); networking (bridges, guest VLANs, SDN zones and VNets, all Network edges the map's Connections filter can hide); storage, networking and the cluster tree seen on a lab cluster | — |

**Proxmox VE Node modules** (apply on `ProxmoxVE_Node`)

| Display Name | Type | Description | Replaces |
|---|---|---|---|
| Proxmox VE Node Detail | DataSource | CPU, memory, uptime, load, swap, root filesystem, CPU/IO/memory pressure, and the node's view of quorum | — |
| Proxmox VE Node Disks | DataSource | SMART health, size and SSD wear of each disk, and a disk that is no longer there | — |
| Proxmox VE Node Services | DataSource | State of the Proxmox-managed systemd services | — |
| Proxmox VE Node Certificates | DataSource | TLS certificate expiry | — |
| Proxmox VE Node Subscription | DataSource | Subscription status and renewal date; whether the node needs a reboot to run its newest kernel; how many Proxmox package updates are waiting | — |
| Proxmox VE Node Replication | DataSource | Replication job failures, staleness and duration | — |
| Proxmox VE Node Storage Pools | DataSource | Size, use and health of ZFS pools, LVM volume groups and thin pools | — |
| Proxmox VE Node Network | DataSource | State of the bridges guests attach to, and of the VLANs guests use on them | — |

**Proxmox VE Troubleshooter** (applies on `ProxmoxVE_Cluster` and `ProxmoxVE_Node`, whatever the cluster role)

| Display Name | Type | Description | Replaces |
|---|---|---|---|
| Proxmox VE Troubleshooter | DataSource | What stops collection -- settings, address, ping, certificate, token, permissions, node identity, failover addresses -- one instance per problem, named with its fix | — |

**Proxmox VE PropertySources and NetScan**

| Display Name | Type | Description | Replaces |
|---|---|---|---|
| `Proxmox_VE_Info` | PropertySource | Proxmox version, release and cluster membership; sets no category | — |
| `addERI_Proxmox_VE_Node` | PropertySource (ERI) | The node's topology identity | — |
| `addERI_Proxmox_VE_GuestResource` | PropertySource (ERI) | Links a guest resource to its vertex on the map | — |
| `Proxmox_VE_NetScan.groovy` | Enhanced Script NetScan | Creates, groups and updates the cluster, node and guest resources | — |

**Note:** Guest resources get no Proxmox API module. Monitor what runs inside a guest (SNMP, WMI,
SSH) as for any resource; its hypervisor metrics stay with the cluster modules.

**Proxmox VE Dashboards**

| Dashboard | File | Shows |
|---|---|---|
| Proxmox VE | `Proxmox_VE.json` | Cluster health and capacity; node and guest CPU, memory, storage and network; top-10 guests, nodes and storage; guest state; alerts |
| Proxmox VE Infrastructure | `Proxmox_VE_Infrastructure.json` | Cluster health; Ceph and physical disks; backups and replication; certificate and subscription expiry; node services; alerts |

Both dashboards scope to the token `defaultResourceGroup`, `*` by default: set it to a cluster's
group to show one cluster.
