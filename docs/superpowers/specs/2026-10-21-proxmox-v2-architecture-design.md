# Proxmox VE suite v2: cluster, node and guest resources

Status: **approved by the user 2026-10-25**; drafted 2026-10-21; revised 2026-10-24 with the v1 reuse decisions (§3.2,
§3.8) and topology corrections (§2, §3.4, §3.6); revised 2026-10-25 for v1 complete at `2e0237b`,
the NetScan spec (§3.3) and the v1-against-v2 licence comparison (§3.7); revised again 2026-10-25:
v2 is standalone, with its own token property `pve.token.credential` (§3.2, §3.5, §3.8);
revised again 2026-10-25 after spike S2: the cluster role is an active and a standby resource
(§3.1), the cluster health score (§3.2), and v1 is copied into this repository (§3.8). Nothing here is built yet; the plan is `docs/superpowers/plans/2026-10-25-proxmox-v2.md`. Research behind it:
`docs/research/2026-10-21-lm-vsphere-architecture.md`. v1 is the `Proxmox-LogicModule` repository
(19 modules, portal-verified on a two-node lab cluster).

## 1. Goal

Monitor Proxmox VE the way LogicMonitor monitors vSphere, so that the suite stays usable and
efficient at enterprise scale (Q6: 10 clusters of 16 nodes and 1,000 guests each, §3.9):

- **Every node is a resource with its own node-level data**, not an instance on one node's resource.
- **Cluster-level monitoring does not depend on one node being up.**
- **Guests can be resources**, created and kept current by a NetScan, organised in groups, with
  their node available as a property. This is optional.
- **API cost stays O(1) per poll for cluster-wide data**, as in v1 (v1 DESIGN §2).
- **No manual property-setting per node or per guest**, and no stale state when a node joins a
  cluster or a token moves.

## 2. Why v1 falls short

- **Everything hangs off the token holder.** One node's resource carries every node, guest and
  storage object as instances. With 1,000 guests that list is unreadable, and alert routing,
  maintenance windows and access control cannot target a guest or a node.
- **A single point of failure.** If the token holder goes down, all cluster monitoring stops.
- **Tokens and categories go stale.** `addCategory_Proxmox_VE` can add `ProxmoxVE` but never
  remove it. When a standalone host joined a cluster and gave up its token, it kept the category,
  so every module kept failing there, and its old instances kept old keys (v1 portal check,
  2026-10-21).

Topology is **not** a v1 shortfall. An earlier draft said the cluster is never drawn, citing the
first run of v1's spike 3; the re-run on 2026-10-22 drew the cluster vertex, through
`Proxmox_VE_Cluster`'s instance, with Cluster edges to every node (v1 DESIGN §7).

## 3. Design

### 3.1 Three resource roles, mirroring vSphere's three module sets

| Role | Category | vSphere analogue | Created by |
|---|---|---|---|
| **Cluster** | `ProxmoxVE_Cluster` | vCenter | NetScan, or manually |
| **Node** | `ProxmoxVE_Node` | ESXi host | NetScan, or manually |
| **Guest** | `ProxmoxVE_Guest` | VMwareVM | NetScan only, optional (`pve.netscan.guests`), **off by default** |

**Licensing decides the defaults** (§3.7): every resource costs one host unit (HU); instances
cost none. So a guest becomes a resource only when the user asks for it.

**Where the cluster role lives: an active resource and a standby** (user, 2026-10-25, replacing
Q8's first answer). The cluster role sits on an ordered pair of resources; the first one that is
up collects, the other withholds its data. Which pair depends on whether the cluster has an
address of its own:

| The cluster has | Active | Standby |
|---|---|---|
| a VIP (keepalived), a reverse proxy or load balancer, or a DNS name for the cluster | a **separate cluster resource**, hostname = that address | the node with the lowest node ID |
| round-robin DNS | the same, with the warning below | the same |
| **nothing** (the common case: Proxmox ships no cluster address, research `2026-10-25-proxmox-cluster-address.md`) | the node with the lowest node ID | the node with the next one |

**Why not a separate cluster resource always, as Q8 first chose.** A resource has to answer on its
own address or it is dead, and a dead resource hides the alerts we need most. In the lab, spike
S2 (2026-10-25) showed every step of that:

- `Labcluster`, created with the cluster name as its hostname, went dead: ping and DNS fail, and
  HostStatus's `idleInterval` climbed without stopping.
- A script DataSource collecting every minute did not revive it. LogicMonitor documents that
  "Data collected by script DataSources does not affect the value of the idleInterval
  datapoint" ([HostStatus](https://www.logicmonitor.com/support/hoststatus-datasource)).
- Neither did a `PingMulti-` DataSource with 0% loss to both nodes: replies from other addresses
  do not count.
- A loopback hostname (`127.0.0.2`) answers, but it made the resource a copy of the Collector's own
  host: LogicMonitor applied its Collector modules, and WMI applied the Hyper-V modules.
- And a dead resource silences itself: "When a host goes down, LogicMonitor does not generate a
  new alert (except HostStatus.)" and "All other existing alert notifications from the host are
  suppressed" (same page). Silencing HostStatus would leave every cluster alert suppressed.

So the cluster role goes on resources that really answer: the cluster's own address where one
exists, else a node, which is v1's model (the cluster as instances on a node resource) with its
weak point removed.

**How a standby knows to take over.** Every cluster module begins with one preamble check
(§3.8), using the properties the NetScan writes (NetScan spec §5.1):

- on the **active cluster resource** (a cluster address): collect;
- on an **active node**: collect if its own corosync is running and it is quorate **or the
  cluster has two nodes** (user, 2026-10-26: the survivor of a lost peer in a two-node cluster
  has no quorum, and must still report);
- on a **standby node** behind an active node: collect only if `/cluster/status` reports the
  active node offline, and the standby is quorate **or the cluster has two nodes** (user,
  2026-10-26). A two-node cluster loses quorum whenever either node is down, so requiring quorum
  there would leave no collector at all, as the two-node lab showed when S8 was planned. One
  collector either way: an active node without quorum has stopped. With three nodes or more, a
  standby cut off from the majority waits, since the majority side's active node still collects;
- on a **standby node** behind a cluster address: collect if that address fails to answer
  **either** a ping **or** a connection to its port 8006 (user, 2026-10-25, spec review). LogicMonitor judges the cluster
  resource alive by ping, so checking 8006 alone would leave a VIP whose ICMP is blocked dead,
  and its alerts suppressed, while the standby stayed quiet. The script's ping is Java's
  `InetAddress.isReachable`, a real ICMP echo only where the Collector has the privilege for one
  and a TCP echo otherwise [inferred], so the install guide requires the address to answer both
  ping and 8006.

- on **any node whose own corosync is not running** (its `/nodes/<self>/services`): never
  collect (user, 2026-10-26). S8 showed why: with corosync stopped on Node-A, its API kept
  answering with frozen membership (every node online) and a quorum flag that flipped between
  0 and 1 from poll to poll, so the active node kept collecting beside the standby. One more call,
  to the node itself; where the services cannot be read the check is skipped, not guessed;
- **a node's cluster modules read from that node's own API first,** then `pve.api.url` and
  `pve.api.hosts` (user, 2026-10-26): a standby that has taken over must report its own view, not
  the stale one at `pve.api.url`, which in S8 was the very node it stood in for.

Options weighed for the stale view (2026-10-26): asking the standby to confirm the active node is
online (trusts another node's view, itself stale if that node's corosync is down; one more call to
another node); a majority vote of every node (one call per node per check); letting the NetScan
move the role (up to an hour without cluster alerts, and the instances move). Checking the node's
own corosync was chosen: stale views come from exactly that, it needs no other node, and its one
gap is shared by every option -- a two-node cluster whose nodes cannot reach each other at all gets
two collectors, which a QDevice prevents.

Otherwise the module prints nothing and exits 0, so its datapoints read No Data. No Data does not
alert by default, so the pair never alerts twice. A node that is not quorate never counts itself
active, so a split cluster cannot have two active nodes. A three-node-or-larger cluster split so
that the standby is alone with the active node unreachable has the standby waiting (no quorum)
and the active node collecting (quorum): one collector. Collection never stops while any node
answers: the active resource's modules fail over through `pve.api.hosts`, and a dead resource's
scripts keep collecting (S2: `S2_KeepAlive` recorded through the dead state). Its alerts are what
the standby exists for.

- **Cost:** no host unit (the standby is a node resource that exists anyway); every cluster
  instance exists twice, active and standby (2,000 guest instances at 1,000 guests, free);
  the check, two calls a node makes to itself (`/cluster/status`, `/nodes/<self>/services`) on
  each cluster-module poll, about 180 an hour, and none on a cluster resource or behind a
  cluster address (§3.9's table; as built, not shared through `lm.cache`, 2026-10-26); during an
  outage the history sits on the standby.
- **Only two simultaneous failures,** the active and the standby, bring back the gap.
- **Round-robin DNS** works but is the weakest: LogicMonitor's ping may resolve the name to a
  node that is down, so the cluster resource flaps dead (and suppressed) while the standby's own
  lookup sees it up. The install guide supports it and recommends a VIP or a proxy.
- **Certificates:** behind a VIP or proxy, Proxmox's per-node certificates do not name the shared
  address; the user installs one that does (usual on a proxy) or sets `pve.api.insecure=true`.
- **Adding an address later:** the next NetScan run creates the cluster resource as active,
  turns the active node into the standby, and sets the old standby's role to `none`. New data
  lands on the cluster resource; the old active node keeps its history, now as the standby.
- **The hand-back** (user, 2026-10-26, after S8). S8 showed a standby's alerts do **not** clear
  when it goes quiet -- No Data never clears an alert -- so a standby that has been collecting
  collects **once more** after the resource ahead of it returns, and its healthy values clear what
  it raised. It remembers that it was collecting through the Collector's `lm.cache` (`cacheSet`,
  `cacheGet`, `cacheRemove`), which keeps a value between runs (S7, Collector debug console,
  2026-10-26); each cluster module keeps its own record, under its own name, for two hours,
  renewed on each poll it stands in. Where `lm.cache` cannot be loaded the hand-back is skipped.
  **The last poll waits for quorum** (review M4, 2026-10-26): a standby whose own view has no
  quorum, and is not one of two nodes, keeps its record and hands back once it is quorate again,
  rather than clear alerts with a view split from the majority's. Behind a cluster address, which
  is otherwise checked by ping and port 8006 alone, that costs one `/cluster/status` read, at the
  hand-back only. A record unspent after two hours expires, leaving those alerts to clear by hand.
- **S8, on the lab (2026-10-26):** with corosync stopped on Node-A at 14:32, Node-A's
  cluster modules read No Data on every poll and Node-B's collected on every poll with its own
  view (`NodesOnline 1`, `NodesOffline 1`, `Quorate 0`); after corosync returned at 14:56 the role
  went back. During the takeover Node-B no longer saw Node-A's guests as running
  (`GuestsRunning` 8 -> 1): from the surviving side, Proxmox reports the other node's guests as
  unknown, which Guest Status shows as not running (it ships without a threshold, so nothing pages).

**The role is a property, not a category** (user, 2026-10-25, after S5). Spike S5 showed that a NetScan re-run
overwrites a property's value but never removes a category it stopped sending (NetScan spec §10),
so a category cannot mark something that changes. Every node and the cluster resource carry
**`pve.cluster.role`** = `active`, `standby` or `none`, and the cluster modules apply on
`pve.cluster.role == "active" || pve.cluster.role == "standby"`. When a resource's role becomes
`none`, LogicMonitor detaches the cluster modules from it and deletes their history there. What
that loses is small: the old standby's history (a standby collects only while the active resource
is down), a node that left the cluster, or a cluster resource whose address was removed and which
would be dead without it. The alternative, keeping the modules attached and silent behind a role
check, kept that history but left idle modules and stale instances on the resource for good.

The pair is the lowest node IDs whether those nodes are online or not, so every NetScan run
picks the same pair and the role never moves on its own: a node being down is the standby's case,
and moving the role would move every cluster instance and its history (NetScan spec §5.1).

**A standalone host is one resource carrying both roles**, `ProxmoxVE_Cluster,ProxmoxVE_Node`.
This is the counterpart of vSphere's `standaloneEsxi` mode.

**Every node and the cluster address must answer the Collector's ping** (user, 2026-10-25, spec review). The same S2 finding
holds for node resources: their modules are scripts, so a node the Collector cannot ping is dead
in LogicMonitor, and its alerts are held back, however well its API modules collect. This is a
setup requirement; the NetScan checks it and reports a failure (NetScan spec §3 step 3), with the
same caveat about Java's ping.

**Categories are set by whoever creates the resource,** the NetScan or a user adding one by hand,
never inferred later from whether a token works, and they mark only what a resource *is*
(`ProxmoxVE_Cluster` on the cluster resource, `ProxmoxVE_Node` on a node, both on a standalone
host, `ProxmoxVE_Guest` on a guest): S5 showed a NetScan merges categories and never removes one,
so nothing that can change is a category. The token is set explicitly where it is needed:
the NetScan writes it onto cluster and node resources, as VMware's NetScan writes `esx.pass`. So
there is no stale category to clean up.

### 3.2 Which module goes where

**Node data lives on the node resource** (user ruling, 2026-10-24). This is a choice, not a
necessity: v1's per-node fan-out from one resource would still work, and the total is one call per
node per poll either way. What the split buys is that a node's disk, certificate and service alerts
are raised on that node: alert routing by node, an SDT on the node silences them, and dashboards
legend on `##HOSTNAME##` as VMware's ESXi widgets do. What it costs: the token on every node
resource (the NetScan writes it), the Collector reaching each node's 8006 directly, and the node
modules rewritten without their fan-out.

**Module names are new** (user ruling, 2026-10-24), split by role as VMware splits `VMware_vSphere_*`
from `VMware_ESXi_*`: `Proxmox_VE_Cluster_*` and `Proxmox_VE_Node_*`. None collides with a v1 name,
so v1 and v2 can be imported into one portal, as the lab's is (§3.5). **v2 is standalone** (user, 2026-10-25): it
neither needs v1 installed nor changes it. Every v2 module starts as a copy, in this repository,
of a v1 module at commit `2e0237b`, v1 complete (user, 2026-10-25):

| v2 module | Role | From v1 | Change | Calls per poll |
|---|---|---|---|---|
| `Proxmox_VE_Cluster_Status` | Cluster | `Proxmox_VE_Cluster` | Its one instance still carries the cluster vertex key (§3.4); it includes v1's migration counts. **Gains the cluster health score** (below): `NodesOnline`, `NodesTotal`, `NodesOnlinePercent`, `HealthScore`, and with the 2026-11-06 redesign `HealthNodes`, `HealthHA`, `HealthStorage`, `HealthPressure` | 4 + 2 per online node (migration history) + 1 `rrddata` per online node (health), every 5 minutes |
| `Proxmox_VE_Cluster_Nodes` | Cluster | `Proxmox_VE_Nodes` | **Keeps only `Status`** (online). A node that is down cannot report itself down, so this stays on the cluster role; CPU, memory and uptime move to `Proxmox_VE_Node_Detail` | O(1) |
| `Proxmox_VE_Cluster_GuestStatus` | Cluster | `Proxmox_VE_GuestStatus` | AppliesTo only. Instance ERIs (guest MACs) unchanged. **Amended 2026-11-04** (user, gap review #3: "onboot [is] fine"): `StartAtBootNotRunning` alerts (error, trigger interval 2, which the lab showed alerts on the third poll in a row) on a guest set to Start at boot that is not running, the intent Proxmox itself records, since `Status` ships without a threshold. Discovery stamps `auto.pve_onboot` from the config it already reads -- with `topo.namespace` set too, which now stops only the keys -- and collection reads it back through `datasourceinstanceProps`. A locked guest, an HA-managed one (HA starts it; `HAError` alerts) and one on a node that is down (the node alerts: only the parent alerts, §3.4, amended 2026-10-31) read 0; a guest whose onboot is not recorded has no value. **Amended 2026-11-06** (lab): only a guest whose status is `stopped` counts as down, since `/cluster/resources` also reports `paused`, `guest-panicked` and `io-error`, and VM Health alerts on those | O(1) plus `/cluster/resources?type=node`, and the hourly guest-config read in discovery |
| `Proxmox_VE_Cluster_GuestPerformance` | Cluster | `Proxmox_VE_GuestPerformance` | AppliesTo only. **Amended 2026-10-30** (user, against the targets LogicMonitor named for its own Proxmox research): **gains per-guest pressure, ballooning and disk latency**, which `/cluster/resources` does not carry but each node's guest lists do (lab, PVE 9.2.3): `/nodes/<n>/qemu?full=1` (pressure, `ballooninfo`, `blockstat`) and `/nodes/<n>/lxc` (pressure), asked only of nodes `/cluster/status` reports online and only where that node runs a guest of that type. Pressure (`PressureCPUSome/FullPercent`, IO, memory) is Proxmox's 10-second average at poll time. **Amended 2026-11-04** (gap review #6; user approved the values, 2026-11-04): three of them alert, each on the third poll in a row (`triggerInterval` 2, 10 minutes after the first): `PressureCPUSomePercent` `> 25 50` (contention, the nearest to CPU ready), `PressureMemoryFullPercent` `> 5 15` (thrashing, containers included) and `GuestSwapInRateMB` `> 1 10` (VMs). The values come from what the figures mean, not from vSphere's: a week of the lab's idle guests (8 guests, about 1,500 polls each) read CPU some at most 3.4% at p99 and 18.8% once, memory pressure and swap 0. IO pressure and the other three keep no threshold: a camera recorder's normal reads sit at 6.5% p95 and reach 23%. The technical notes call the values starting points to tune per group. Ballooning, VMs only: `BalloonMB` (`max_mem` − `actual`), guest swap rates and major page faults. Disks, VMs only, summed across the guest's disks: `DiskReadIOPS`, `DiskWriteIOPS` (derive), and `DiskReadLatencyMs`, `DiskWriteLatencyMs`, each from the change in `blockstat`'s total time and operations since the previous poll, kept in `lm.cache` (one entry per node), so LogicMonitor needs no complex datapoint; withheld on the first poll, across a counter reset, and over an interval with no I/O. LXC has no `blockstat`: its I/O pressure is its I/O signal. Storage-level latency is not in the Proxmox API outside Ceph (OSD commit and apply latency, `CephOSD`). `MemoryHostMB` is VMs only: Proxmox reports `memhost` for `qemu` (API schema) and 0 for every container (lab) **Amended 2026-11-06** (user, lab): `PressureCPUSomePercent`, `PressureMemoryFullPercent` and `GuestSwapInRateMB` have one warning level (25, 5, 1), not two, because a move into a higher band restarts the consecutive-poll count (LogicMonitor's Datapoint Overview) | O(1), plus 1 + up to 2 per online node |
| `Proxmox_VE_Cluster_StorageCapacity` | Cluster | `Proxmox_VE_StorageCapacity` | AppliesTo only. **Amended 2026-11-06** (user): gains `EffectiveUsedPercent`, which takes the alert from `UsedPercent` (the health score, below) | O(1) |
| `Proxmox_VE_Cluster_Ceph` | Cluster | `Proxmox_VE_Ceph` | AppliesTo only | O(1) |
| `Proxmox_VE_Cluster_CephOSD` | Cluster | `Proxmox_VE_CephOSD` | AppliesTo only. Any node returns the whole CRUSH tree | O(1) |
| `Proxmox_VE_Cluster_Backups` | Cluster | `Proxmox_VE_Backups` | AppliesTo only. Keeps its loop over nodes for vzdump tasks: the view is cluster-wide | O(jobs + nodes) |
| `Proxmox_VE_Cluster_VMHealth` | Cluster | — (new) | **Added 2026-11-04** (gap review #5; user: "new module"). Whether each QEMU VM is really running, where Guest Status reads "running" for as long as the QEMU process exists. Instances are the VMs alone (a container has no QEMU and no agent), with the guest modules' wildvalues; discovery, hourly, reads each VM's config through `pveForEachGuest` on the collecting resource and stamps `auto.pve_agent` from its `agent` option, as Guest Status stamps `pve_onboot`. `Paused` (error, second poll): Proxmox says running, no lock, and QEMU's `qmpstatus` from `/nodes/<n>/qemu?full=1` (the plain list does not carry it, lab 2026-11-04) is anything else, such as `io-error` when storage fills; a lock (suspend-mode backup, migration, snapshot) explains a pause and reads 0. `AgentResponding` (error, third poll): `GET /agent/info` (175 ms on the lab), 1 on an answer and 0 on Proxmox's HTTP 500; asked only of a VM with the agent enabled that is running, unlocked, not paused (one alert, not two) and up for 180 s, through `pveForEachGuest` with `httpErrorTrips` false as the NetScan's agent read; a 403 (no `VM.GuestAgent.Audit`, or `VM.Monitor` on PVE 8), a timeout, the breaker and the budget withhold. The troubleshooter does not require the agent privilege: on PVE 8 it would fail every resource and end the chain. A separate module rather than Guest Status, so Guest Status keeps O(1) per poll and the per-guest cost can be switched off alone | 2 + 1 per online node running a VM + 1 per agent VM, every 5 min; discovery 2 + 1 per VM, hourly |
| `Proxmox_VE_Cluster_Snapshots` | Cluster | `Proxmox_VE_Snapshots` | AppliesTo only. Hourly, with v1's per-node circuit breaker | 2 + 1 per guest on an online node, hourly |
| `Proxmox_VE_Cluster_Topology` | Cluster | `Proxmox_VE_Topology` | AppliesTo only (§3.4) | O(1), plus the hourly guest-config read |
| `Proxmox_VE_Node_Detail` | Node | `Proxmox_VE_NodeDetail` | Single-instance; asks its own node. **Gains `CPUUsagePercent`, `CPUCount`, the memory trio and `UpTimeSeconds`** from the same `/nodes/{node}/status` call, so a node's performance alerts are raised on the node (the reason for this section) and each datapoint still lives in one module, as v1 DESIGN §4 requires. **Also gains** the node's pressure figures (`PressureCPUSomePercent`, `PressureIOSomePercent`, `PressureIOFullPercent`, `PressureMemorySomePercent`, `PressureMemoryFullPercent`, from `/nodes/{node}/rrddata`) and **its own view of the cluster** (`Quorate`, `NodesOnline`, from its `/cluster/status`). Its `Quorate` alerts, as "this node has lost quorum", which is per node; its `NodesOnline` is recorded without a threshold, since the active and standby cluster role already alert on nodes going offline, and 16 copies of that alert would bury it (user, 2026-10-25, spec review) | 3 per node |
| `Proxmox_VE_Node_Disks` | Node | `Proxmox_VE_Disks` | Fan-out removed; asks its own node | O(1) per node |
| `Proxmox_VE_Node_Services` | Node | `Proxmox_VE_NodeServices` | Fan-out removed | O(1) per node |
| `Proxmox_VE_Node_Certificates` | Node | `Proxmox_VE_Certificates` | Fan-out removed | O(1) per node |
| `Proxmox_VE_Node_Subscription` | Node | `Proxmox_VE_Subscription` | Fan-out removed. **Amended 2026-11-04** (gap review #4, user "go ahead"): **gains `RebootRequired` and `UpdatesAvailable`** from a second call to its own node, `/nodes/{node}/apt/versions` (Sys.Audit; `/nodes/{node}/apt/update`, the full update list, needs Sys.Modify and is out of reach). A reboot is needed, a warning on the first poll, when the newest installed kernel image (`proxmox-kernel-<version>-pve[-signed]`, or `pve-kernel-`) is newer than the `RunningKernel` on the `proxmox-ve` row, versions compared as numbers; a kernel pinned with `proxmox-boot-tool` is not visible and reads 1, as the technical notes say. `UpdatesAvailable` counts the Proxmox packages (about 60, not every package) whose cached candidate differs from what is installed, without a threshold, and is withheld when `proxmox-ve` reports origin `unknown`: the node's package cache knows no repository (Node-B, lab 2026-11-04), and 0 would claim it is up to date. A failed read withholds both and leaves the subscription figures. The 720-minute interval stands: a reboot that is needed is not more urgent by the minute | O(1) per node: 2 calls |
| `Proxmox_VE_Node_Replication` | Node | `Proxmox_VE_Replication` | Fan-out removed. Node-scoped: its endpoint is `/nodes/{node}/replication` | O(1) per node |
| `Proxmox_VE_Troubleshooter` | Cluster, Node | — (new, user 2026-11-01) | Checks what collection depends on and reports each problem as an instance named with its fix; no instances while healthy (below) | up to 5 calls, one TCP connect and one ping per resource every 15 minutes, plus 2 per `pve.api.hosts` address on a role resource; collection runs only while a problem is open |
| `Proxmox_VE_Info` (PropertySource) | Cluster, Node | `addCategory_Proxmox_VE` | Keeps the `auto.pve.version` / `release` / `clustered` reads; **sets no category** (§3.1) | — |
| `addERI_Proxmox_VE_Node` (ERI) | Node | `addERI_Proxmox_VE` | AppliesTo `hasCategory("ProxmoxVE_Node")`, replacing the `-pve` kernel and `pve.topology.node` selectors | — |
| `addERI_Proxmox_VE_GuestResource` (ERI) | Guest | `addERI_Proxmox_VE_Guest` | New name, so v2's import leaves v1's alone (standalone, user 2026-10-25). Extended to read `pve.guest.mac` (§3.6); where both are installed, both stamp the same MAC key, which merges | — |
| — | Guest | — | No Proxmox API module in phase 1. In-guest monitoring (SNMP, WMI, SSH) applies by hostname, as for any resource | 0 |

Node-local storage stays in `Proxmox_VE_Cluster_StorageCapacity`, which already reads every store,
local or shared, in its one call.

**Cluster modules apply wherever the cluster role is,** `pve.cluster.role == "active" ||
pve.cluster.role == "standby"` (§3.1): the cluster resource and a node, or two nodes. Each starts
with the preamble's role check and prints nothing unless it is the resource that should collect.

**The cluster health score** (user's proposal, 2026-10-25; inputs checked on the lab's API the
same day). **Redesigned 2026-11-06** (user: "make it truly representative of the overall Cluster
Health"; approved as worst area wins, with fixed steps, a pressure limit and unknown withheld;
built and lab-tested 2026-11-06, §5). `HealthScore` answers one question at a glance: is the cluster healthy? It should
drop for a real cluster problem, and not because one guest is busy.

*Why the first design changed.* It read only quorum, nodes online and node pressure, so it stayed
above 90 for about 25 minutes with no running HA manager (lab, 2026-11-06). One capped container
took it to 54 with its node's CPU at 30%: the container was stalled, the node was not (lab,
2026-11-05). An offline node counted twice, in the ratio and in the mean, so one of 16 nodes down
scored 88, which raised no alert, and a blended number could not say what was wrong.

*What other platforms do* (research, 2026-11-06). None of the sources read blends live metrics
into a health number. vSphere's `overallStatus` combines the alarms on an object: any gray gives
gray, then any red gives red, then any yellow gives yellow
([VMware text, quoted by SolarWinds](https://support.solarwinds.com/SuccessCenter/s/article/ESX-or-vCenter-warning-icon-under-Host-status)).
Aria Operations has a 0-100 Health score, stepped by alert severity at 100, 75, 50 and 25 (from a
search excerpt of its docs, not read in full), and keeps Risk and Efficiency apart. When Aria 8.18
began counting alerts from objects below a cluster, the score became "highly variable or 'noisy'",
and the workaround excludes those objects
([Broadcom KB 418429](https://knowledge.broadcom.com/external/article/418429/following-an-aria-ops-upgrade-from-814-t.html)).
Windows clusters list faults with severities, one per root cause, with no score
([Microsoft](https://learn.microsoft.com/en-us/windows-server/failover-clustering/health-service-faults)).
So a cluster score reflects cluster-level conditions, not everything beneath the cluster.

*The design.* Each area scores 0-100, and the lowest is the score:

```
HealthScore = min(quorum, HealthNodes, HealthHA, HealthStorage, HealthPressure)
```

| Area | Datapoint | 100 when | Otherwise |
|---|---|---|---|
| Quorum | `Quorate` (existing) | Quorate, or a standalone host | 0 |
| Nodes | `HealthNodes` | Every node online | 100 x online / total, counted once |
| HA | `HealthHA` | No HA services; or the master is active, fencing is armed and no service is in `error` or `fence` | 50 |
| Storage | `HealthStorage` | Every store on an online node is `available`, with `EffectiveUsedPercent` under 90 | 75 at 90 or more; 50 at 95 or more, or a local store unavailable; 25 for a shared store unavailable |
| Pressure | `HealthPressure` | No online node is stalled | 100 less the mean node stall, never below 75 |

- **Steps.** HA and storage use fixed steps, following Aria's bands. They are starting points to
  tune. 50 for HA says protection is lost while guests still run. Nodes stays a percentage, because
  how much of the cluster is left is a sliding scale. On a two-node cluster without a qdevice, one
  node down also loses quorum, so it scores 0, not 50 (lab, 2026-11-05).
- **Storage.** The worst store sets the area. A store on an offline node is skipped, since Nodes
  already counts that node. A disabled store has no row in `/cluster/resources`, so it never counts;
  an unreachable one reads `unknown` with no size, about 2.5 minutes after it fails, and so does a
  store defined for a node that does not have it (lab, 2026-11-06). Such a store scores 50 until
  it is limited to the nodes that have it. A disk meant to stay nearly full holds the score down, and there is no
  way to exclude one yet: Ceph's mute is the model if that proves a real need.
- **How full a store is depends on its size** (user, 2026-11-06: 90% of a 48 TB store is not the
  emergency 90% of a small disk is). `EffectiveUsedPercent`, a new datapoint on
  `Proxmox_VE_Cluster_StorageCapacity`, restates a store's use on a size-adjusted scale:

  ```
  EffectiveUsedPercent = max(0, 100 - (100 - UsedPercent) / scale)
  scale                = (100 GB / size) ^ 0.2, and 1 for a store of 100 GB or less
  ```

  So one set of levels serves every size. A store reaches 90 and 95 at these real figures:

  | Size | Reads 90 at | Free | Reads 95 at | Free |
  |---|---|---|---|---|
  | 100 GB | 90% | 10 GB | 95% | 5 GB |
  | 500 GB | 92.8% | 36 GB | 96.4% | 18 GB |
  | 2 TB | 94.5% | 110 GB | 97.3% | 55 GB |
  | 12 TB | 96.2% | 461 GB | 98.1% | 230 GB |
  | 24 TB | 96.7% | 802 GB | 98.3% | 401 GB |
  | 48 TB | 97.1% | 1.4 TB | 98.5% | 698 GB |
  | 128 TB | 97.6% | 3.1 TB | 98.8% | 1.5 TB |

  The shape is the "magic factor" of
  [Checkmk](https://lists.checkmk.com/mailman3/hyperkitty/list/checkmk-commits@lists.checkmk.com/thread/FJG52EM5RTENO3OAC7HDFFVFPZ5XVXQK),
  in the form a [Sensu plugin](https://www.rubydoc.info/gems/sensu-plugins-disk-checks/1.0.3)
  publishes; Checkmk's own code was not read, so 100 GB and 0.2 are this suite's starting points.
  Fixed free space was rejected because a small store would always look full, and days until full
  (Aria's method) because it needs a history call per store, misreads a backup disk that fills and
  prunes, and has nothing to say about a new store.

  ZFS and Ceph stores (`plugintype` `zfspool`, `rbd`, `cephfs`) use a scale of 1, so they read their
  real percentage: ZFS slows down by how full it is, whatever its size
  ([TrueNAS](https://www.truenas.com/blog/zfs-80-percent-rule/)), and Ceph has percentage limits of
  its own (recalled, not checked). The lab has neither, so this rests on the harness.

  **An unavailable store reads 0** (amended 2026-11-09, user: v2.8.0 deferred minor). It has no
  size, and withholding the figure left an alert open on it held open, since No Data never
  clears one; `Status` alerts for the store instead, so it still alerts once. An available store
  that reports no size is still withheld.

  The figure is only meaningful near full: a 12 TB store reads 0 until about 62% used. So it is an
  alert input and gets no graph; the Used graph keeps showing `UsedPercent`.

  **The alert moves with it.** `UsedPercent` stays as the plain figure, with no threshold.
  `EffectiveUsedPercent` takes its `> 80 90 95`, so the alert and `HealthStorage` agree. A threshold
  set by hand on `UsedPercent` needs moving, and the upgrade notes must say so. This covers
  `Proxmox_VE_Cluster_StorageCapacity` only: `Proxmox_VE_Node_StoragePools` keeps its percentages,
  since its ZFS pools need them and a thin pool that fills fails its guests, and the Ceph modules
  keep theirs.
- **Pressure.** A node's stall is the largest of its I/O full, its memory full, and its CPU some,
  which counts only while the node's CPU is at 85% or more, the level `CPUUsagePercent` warns at.
  Proxmox reports no CPU full (lab, 2026-11-06), and CPU some on a node with idle cores is one
  capped guest, not a stalled node. If a node has no full figure, its some figure is used; with no
  pressure figures at all, load average / cores, as before (Proxmox VE 8 [unverified]). The area is
  the mean over online nodes that answered. It stops at 75 because I/O cannot be split by guest:
  full tracked some almost exactly on the lab (82 against 85), so one guest's I/O reads like a
  node's. Pressure can show a slow cluster, never a broken one.
- **Unknown is not healthy.** An area that cannot be read is withheld, and so is `HealthScore`,
  as gray beats every colour in vSphere; quorum lost is known, so it still scores 0. A standalone
  host cannot run HA, so there an unread HA scores 100, as no services do (amended 2026-11-09,
  user: v2.8.0 deferred minor; harness only, the lab has no standalone host). Pressure is
  withheld only when no online node answers. `/cluster/resources` filters by privilege rather than
  failing, so no storage rows at all reads as unread, not as healthy; a token that sees only some
  stores cannot be told from this data, which leaves it to the troubleshooter. Withholding rests
  on the harness: the HA call needs
  the same `Sys.Audit` as the rest of the module, so a token without it stops more than this one
  area, and the troubleshooter's `permissions` check reports that (§5, 2026-11-02).
- **No alerts on the score or its areas.** `HealthScore` loses its `< 70 50` threshold, and the new
  datapoints ship without one. `Quorate`, `NodesOnlinePercent`, the HA datapoints and storage's
  `Status` and `EffectiveUsedPercent` alert, so each cause alerts once. Pressure alone has no alert
  once this one goes: a threshold on Node Detail's pressure datapoints is the site's choice. The
  score is for dashboards.
- **Cost.** No new API calls: `/cluster/status`, `/cluster/resources`, the HA status and one
  `rrddata` per online node are all read already. The score moves after those reads in the script,
  and `/cluster/resources` gets its own try, so its failure costs the capacity figures, not the
  score's other areas or a quorum 0.
- **What it leaves out.** Individual guests, which alert on their own, and whether the cluster
  could survive losing a node, which would read degraded all the time on a two-node cluster and
  needs its own design.

*Replay* (2026-11-06). 1,989 quorate polls from the lab's past week through the pressure rule. The
old score was under 70 on 20 polls and between 70 and 90 on 10. `HealthPressure` was 75 on 15,
between 75 and 90 on 3, and 90 or more on 1,971. The five capped-container polls went from 54 to
100. The polls at 75 are I/O on Node-B, probably the lab's memory tests. No node reached 85% CPU
that week, so the replay never exercised CPU pressure counting: the lab test must.

*Build and test.* One pure preamble closure decides the areas and the score, so the harness runs
each row of the table, with its cases in their own closure (`harness.run()` is at the JVM's method
limit). The Cluster Health graph gains the four area lines; the dashboards are unchanged, since
the name and scale stay. The live tests are in §5. Ships as
v2.8.0: the number means something new, so the
notes say the history before it is not comparable.

**How a node module finds its own node:** the `local` row of `/cluster/status`, which
`pveTopoClusterName` already reads in v1, so no property is set by hand; a NetScan-created node
also carries `pve.node` (NetScan spec §5.2), which is read first. The node API modules apply on
`hasCategory("ProxmoxVE_Node") && pve.netscan.reachable != "false"`, so a node the Collector
cannot reach raises no collection errors (NetScan spec §5.2); a manually added node, which has no
such property, is included. The node modules use the
node resource's own hostname and **never fail over** through `pve.api.hosts`: another node's
`local` row would report the wrong node. If `/nodes/localhost/...` is accepted over HTTPS, it saves
that call; S4 checks it as an optimisation, nothing depends on it.

**Guest hypervisor metrics stay instances on the cluster role,** which is what VMware does:
LogicMonitor's `VMware_vSphere_VirtualMachineStatus` export applies on
`system.virtualization =~ "VMware ESX vCenter"`, the vCenter resource only, and its
`VMware_ESXi_VirtualMachinePerformance` on a host only with `standaloneEsxi =~ "true"` (exports
read 2026-10-25; Q1 answered). Guest instance wildvalues stay `pveWildValue(id)`, so a migration
keeps a guest's history.

**Dashboards** carry over from v1's Tier 1 and Tier 2 with the module names replaced. The node
widgets are rebuilt to legend on `##HOSTNAME##`, since each node is now its own resource.

**The troubleshooter** (user, 2026-11-01; added to scope 2026-10-31, §6; research
`2026-10-21-lm-vsphere-architecture.md` §1 and `2026-11-01-lm-troubleshooters.md`). `Proxmox_VE_Troubleshooter` checks, from the Collector, everything the other modules
need to collect, and says what to fix. LogicMonitor's own troubleshooters (`VMware_LM_Troubleshooter`,
Cohesity's, SQL Server's, Oracle's) are DataSources with Active Discovery whose instances are
problems, named with the fix, and which have no instances while all is well; this one follows them.

- **Applies to** `hasCategory("ProxmoxVE_Cluster") || hasCategory("ProxmoxVE_Node")`. Unlike the
  node modules it does not exclude `pve.netscan.reachable == "false"`, and it makes no role check
  (§3.1): an unreachable node and a silent standby are cases it explains.
- **Discovery, every 15 minutes, is the check.** It runs the checks below in order and prints one
  instance per problem, and nothing when there is none. A check that fails stops the chain: the
  ones after it depend on it and are not run, so one cause is one instance (the parent-only rule,
  §3.4). Ping is the exception (amended 2026-11-01, user, final review I4): nothing after it
  depends on it, and a Collector without the privilege to send ICMP pings by TCP to port 7, which
  can fail on a host whose API answers, so a failed ping is recorded and the chain goes on. The wildvalue names the problem (`settings`, `address`, `ping`, `certificate`, `token`,
  `permissions`, `node`, and `failover-<address>` per address), so a problem keeps its instance
  while it lasts; the display name is the problem and its fix, the description the full finding
  (for example Proxmox's 403 text naming the privilege), also set as `auto.pve.finding`.
- **Collection, every 5 minutes, clears.** A BatchScript reruns the checks and prints `Problem` 1
  while a problem persists and 0 once it is gone, for every check the chain knows, not only the
  instances `datasourceinstanceProps` hands over (amended 2026-11-01, lab: `Problem` read No Data on
  a new instance, the binding lacking it or its wildvalue -- not told apart); discovery stamps
  `auto.pve_check` so a `failover-<address>` instance is still known without its wildvalue. Status
  names `{"0": "Resolved", "1": "Problem"}`. An instance whose check the chain did not reach (an
  earlier check failed, the resource changed kind, its address left `pve.api.hosts`) prints 0
  too (amended 2026-11-01, user, final review I2): No Data would leave its alert open, while the
  earlier failure is the one problem to show, and a problem still there returns once the chain
  reaches it again. `Problem` alerts at error (`> 0 0`); the alert body carries the finding
  (`##DSIDESCRIPTION##`) and the fix. The alert clears on the value, so it never depends on what
  LogicMonitor does to an open alert when an instance is deleted, which it does not document. A
  BatchScript is not run on a resource without instances, so a healthy resource costs discovery
  alone.
- **Instances are auto-deleted after 30 days, never immediately** (user, 2026-11-01).
  *Automatically Delete Instances* on, *Delete after 30 days*: a fixed problem leaves the
  Resources tree at the next discovery, its history kept 30 days and re-associated if it returns
  ([Active Discovery](https://www.logicmonitor.com/support/active-discovery)). Here a missing
  instance means a fixed problem, since a check that cannot run is itself a finding.
- **Auto-delete is decided per module** (amended 2026-11-01, user, on the portal finding below;
  it replaces "the suite's other modules keep auto-delete off"). A missing instance is either a
  retired object or a successful, wrong answer (an empty list to an unprivileged token, a wrong
  `pve.node`, a down node's services), and a deleted instance cannot alert. Each module with
  discovery sets `autoDelete` in its definition, and the build refuses one that doesn't:
  - **after 30 days** where objects come and go by design: `Cluster_GuestStatus`,
    `Cluster_GuestPerformance`, `Cluster_Snapshots`, `Cluster_Backups`, `Node_Replication`,
    `Cluster_SDN`, `Node_Network`, and the troubleshooter;
  - **kept** where disappearing is the failure: `Node_StoragePools`, `Cluster_StorageCapacity`,
    `Node_Disks`, `Node_Services`, `Node_Certificates`, `Cluster_Nodes`, `Cluster_Status`,
    `Cluster_CephOSD`, `Cluster_CephPools`.

  Nothing deletes immediately (`deleteInactiveInstances` false everywhere). Every datapoint
  keeps "Do not trigger an alert" on No Data, so a kept instance that stops reporting turns grey
  rather than alerting. **No datapoint alerts on No Data** (user, 2026-11-01), as in
  LogicMonitor's own hypervisor suites: of 75 vSphere, vCenter, Nutanix, Hyper-V and Citrix
  modules on the lab portal, one datapoint does (Nutanix's `nodeStatus`); vSphere reports
  broken collection through a collection-health module and its troubleshooters instead, as the
  troubleshooter does here. A standby's cluster modules print nothing by design, so No Data
  alerting there would fire constantly. **The export field is
  inverted on import** (portal UI and REST, user 2026-11-01): `autoDeleteInstances: false` ticks
  *Automatically Delete Instances* and `true` leaves it off, stored as
  `autoDiscoveryConfig.persistentInstance` unchanged. The build writes `not autoDelete`, so the
  definition never names the export field.

  **A discovery that auto-deletes fails rather than succeed with less** (amended 2026-11-02,
  user, on the lab finding in §5). Proxmox filters a list by the token's ACL instead of refusing
  it, so to a token without `VM.Audit` the guests, the backup jobs' members and the replication
  jobs all read as empty (lab 2026-11-02: `Cluster_Backups` retired its 8 instances). When such a
  list comes back empty, the discovery asks `/access/permissions?path=<parent>` (`/vms` for
  `VM.Audit`, `/sdn/zones` for `SDN.Audit`; the preamble's `pveListHidden`): the privilege
  held there with propagation (`1`) makes the empty list real, and discovery succeeds with
  nothing; held without propagation (`0`) or not at all, it exits 2 and names the privilege, so
  the instances stay. A failed read exits 2 too, never 0: `Node_Replication` and `Cluster_SDN`
  no longer read an error as "none", and `Node_Network` fails when it could not read every
  guest's NICs (a list, a config, or the time budget) rather than drop those VLANs. A module
  that keeps its instances needs none of this. The cost is one call, only on an empty list.

  **A disk that disappears alerts** (amended 2026-11-02, user, gap review): with auto-delete off
  and no No Data alerting, a kept instance that discovery stops finding turns grey without an
  alert, and for a disk that is the failure itself -- one that drops off its bus can no longer
  report SMART. `Node_Disks` collection reports `Present` for every instance the Collector hands
  over (`datasourceinstanceProps`, by folded wildvalue or the `pve_node` and `pve_devpath`
  discovery stamps): 1 while `/nodes/<n>/disks/list` lists it, 0 once it doesn't, an error
  alert. A disk list that is empty while instances exist is a failed read and prints nothing. The
  other kept modules don't need it: a storage, service or certificate stays listed when it fails
  (and reports that), and a cluster member, OSD or Ceph pool leaves the list only when removed.

  **A backup alert names the guest, its job and why** (amended 2026-11-04, user, gap review
  #2: "identify the VM or container in the backup job that failed ... so they don't have to
  rummage logs"). `Cluster_Backups` already had an instance per guest per job; what an alert
  lacked was the reason, which a datapoint cannot carry. Only discovery writes text an alert
  prints (`##DSIDESCRIPTION##`), so discovery runs every 15 minutes instead of 60, reads the
  same vzdump runs as collection (the preamble's `pveBackupResults`), and while a guest has failed
  since its last good backup its description reads `Backed up by <job>. Last failure in the run
  started <time> on <node>: <reason>`, with the failed run's start stamped in
  `auto.pve_backup_failed_at`. Collection reports `FailedSinceLastBackup` 1 once that stamp names
  the failure and withholds it until then (user: wait for the reason), so the alert opens with
  it, normally within 15 minutes; a run that ended over an hour ago alerts without the stamp, so
  a discovery that cannot run never holds the alert back. **A run that fails before it reaches a
  guest** (user: flag its guests) names none in its log: a finished run whose status is neither
  `OK` nor `WARNINGS: n` fails every guest it was meant to back up that its log never reached,
  the reason being the run's status -- the VMIDs on its command line, or for `--all` and `--pool`
  the job's guests on the run's node less `--exclude`, one `/cluster/resources` call made only
  then. A run that fails before its job starts logs no command line at all (lab 2026-11-04: a
  disabled storage, `TASK ERROR: could not activate storage 'x': storage 'x' is disabled`), so
  its guest is the task id's VMID (a one-guest run) and its storage the one the error names; one
  that names neither fails no one, never every job guest on its node. **`LastBackupAgeHours` gets a default** (user: 8 and 14 days): `> 192 336`, a backstop for
  a daily or weekly job that stopped, disabled or failing before any guest; tuned per job group.

| # | Check | On | A problem when | Its fix |
|---|---|---|---|---|
| 1 | `settings` | every resource | no API URL can be built, `pve.token.credential` is missing, or it is not of the form `user@realm!tokenid=secret` (a password pasted for a token) | the property, and the form expected |
| 2 | `address` | every resource | the resource's own address does not resolve, refuses the port, or times out | which of the three, with the address and port |
| 3 | `ping` | every resource | the address does not answer `isReachable` | allow ICMP from the Collector: without ping the resource is dead and its alerts are held back (§3.1). Recorded without ending the chain |
| 4 | `certificate` | every resource, unless `pve.api.insecure` is true | the TLS handshake fails: an untrusted issuer or a name the certificate does not carry | install a certificate that names the address, or set `pve.api.insecure=true` |
| 5 | `token` | every resource | `/version` answers 401 | the secret is wrong or the token has expired |
| 6 | `permissions` | every resource | `/access/permissions?path=/` lacks `Sys.Audit`, `VM.Audit`, `Datastore.Audit` or `SDN.Audit` on `/` with propagation, or `/cluster/resources` is empty | the privileges missing, by name; with privilege separation, the token's own ACL. The NetScan-only guest-agent privilege is not checked |
| 7 | `node` | `ProxmoxVE_Node` resources | `pve.node` is not the `local` row of the node's own `/cluster/status`; a clustered node's corosync is not running (its cluster modules are silent, §3.1); or the NetScan marked it unreachable (`pve.netscan.reachable`) though the Collector reaches it | the mismatch, corosync, or the next NetScan run |
| 8 | `failover-<address>` | resources whose `pve.cluster.role` is `active` or `standby` | an address in `pve.api.hosts` refuses or times out, or does not answer `/version` | that address, and what failover loses without it |

Checks 1-6 are asked of the resource's own address (`system.hostname`, on `pve.api.port`), the
address LogicMonitor pings, so the chain explains a dead resource; check 8 asks the others, and,
last in the chain, runs only once the token and its permissions have passed. Cost per resource:
at most five API calls (`/version`, `/access/permissions`, `/cluster/resources`, and on a node
`/cluster/status` and its services), one TCP connect and one ping, every 15 minutes, plus a
connect and a `/version` per `pve.api.hosts` address on a role resource. `/access/permissions` answers any authenticated token for its own rights (API schema);
its shape, `{"<path>": {"<privilege>": 1}}` with only `/` under `path=/`, and `##DSIDESCRIPTION##`
in an alert body were seen on the lab (2026-11-01, §5); a privilege held on `/` without
propagation (`0`) was not, the lab token's every privilege propagating.

**Lessons for the skill** (workspace rule): its "never auto-delete" rule gives the wrong reason
-- a discovery that exits non-zero keeps its instances; the danger is a successful, incomplete
answer and a deleted instance that can no longer alert -- and has no room for a module whose
instances are findings. The skill's rule and lint change to allow `autoDeleteInstances` with
`deleteInactiveInstances` off for `*_Troubleshooter` modules, keep both refused everywhere else,
and keep immediate deletion refused everywhere, with mutation cases for all three. Amended
2026-11-01 (portal finding above): the lint errors on a `*_Troubleshooter` whose
`autoDeleteInstances` is not `false` and warns on `false` elsewhere, naming the inversion, since
the choice is now made per module; Delete Immediately stays an error.

**Scale** (Q6: 10 clusters of 16 nodes and 1,000 guests) changes how the per-guest and per-node
loops are written, not where the modules go: §3.9.

### 3.3 The NetScan

**Designed in its own spec: `2026-10-25-netscan-design.md`.** In brief: an Enhanced Script NetScan
modelled on VMware's (research §2), one per cluster, run hourly. It reads `/cluster/status` and
`/cluster/resources`, checks that the Collector reaches each node directly, and writes the cluster
role, every node and (opt-in, filtered) guests into `<rootFolder>/Cluster - <name>/Nodes|Guests`,
never grouping guests by node. It writes the token onto cluster and node resources only, and the
node name, cluster name and failover list (`pve.api.hosts`) as properties, so no property is set
by hand. With LogicMonitor API credentials it adopts existing devices by hostname, display name
or (guests) MAC instead of duplicating them, and lists orphans; it never deletes. Its
Proxmox logic is a pure preamble function the harness tests; only the `lm.emit` / `lm.api` calls
are Collector-only.

**Manual adds** set the category and the properties by hand, documented per role, as VMware
documents "Manually Assigning Properties to Resources".

### 3.4 Topology

> **Amended 2026-10-28 (user, the vSphere topology model).** The map is modelled on LogicMonitor's
> vSphere suite, with Proxmox's own depth added (research
> `docs/research/2026-10-28-lm-vsphere-topology.md`). The user chose, 2026-10-28: parity plus
> Proxmox depth (pools, disks, bridges, SDN), with new carrier DataSources; vSphere's vocabulary
> (Manage edges, `HyperVisor`; the cluster stays `Cluster`, below); every store a `StorageVolume`, local stores one
> vertex per node, shared and network stores one per cluster, the kind in the instance name; guest
> to store directly, without virtual-disk vertices.
>
> - **Edges.** Manage: cluster → node. Compute: node → guest. Storage: node → store; guest → store
>   (from `rootfs`, `mpN`, `scsiN`, `virtioN`, `sataN`, `ideN`, `efidiskN`, `tpmstateN`; a bind
>   mount joins the store whose directory holds it); node → guest for a host path or passed-through
>   disk no store covers (USB passthrough, a VM's `usbN` or a container's `devN` under
>   `/dev/bus/usb`, is not drawn: amended 2026-10-29, user, after spike S9 -- the config names only
>   a vendor and product ID and the device list needs `Sys.Modify`, so a Zigbee stick drew as a
>   Storage edge); store → ZFS pool, LVM thin pool, volume group, Ceph pool or (a directory
>   store on a Proxmox-made mount) disk; thin pool → volume group → disk; ZFS pool → disk; node →
>   Ceph OSD → disk. Network (amended 2026-10-30, below): node → bridge → guest, node → bridge →
>   VLAN → guest, and node → SDN zone → VNet → guest. Ports, bonds and host VLAN interfaces are
>   kept off the map (user, 2026-10-28): a switch joins at the node by the MACs on its resource, and
>   the node's SNMP interface monitoring covers its ports. Not drawn: node uplink → physical switch (Proxmox gives no interface MAC or LLDP),
>   guest disks as vertices, backup targets.
> - **Vertices and carriers** (`pveTopoVertexKey`, `proxmoxve--<cluster>--…`): stores on
>   `Cluster_StorageCapacity` (`StorageVolume`, not vSphere's `VMDatastore`: on the lab, 2026-10-28,
>   store vertices typed `VMDatastore` resolved to their instances but took no edges, before and after
>   the instances were deleted and rediscovered, and took every edge once typed `StorageVolume`; a
>   shared store's key on one instance only, the first
>   node's by name); pools on the new `Node_StoragePools` and `Cluster_CephPools`
>   (`StorageAggregate`); OSDs on `Cluster_CephOSD` (`StorageNode`); disks on `Node_Disks`
>   (`PhysicalDisk`); SDN zones and VNets on the new `Cluster_SDN` (`VirtualSwitch`); bridges and
>   guest VLANs on `Node_Network` (`VirtualSwitch`, amended 2026-10-30). Cluster modules
>   stamp keys only where they collect; node modules read the cluster name from their own node.
>   With `topo.namespace` or `topo.blacklist` set, carriers stamp nothing, as before.
> - **Bridges and VLANs back on the map (amended 2026-10-30, user, closing the "Network → VM"
>   target LogicMonitor named for its own Proxmox research).** Bridges came off on 2026-10-28
>   because on a plain-bridge cluster a bridge doubled the line into every guest; they return, with
>   the guest's VLAN, because the map's **Connections** filter hides every Network edge at once (the
>   bridge, VLAN, zone and VNet vertices stay, unconnected: the **Resources** filter picks instances
>   by name, not by type; lab, 2026-10-30). Edges, all `Network`: node → each Linux or Open vSwitch bridge on it
>   (`/nodes/<n>/network`, read again by the topology, one call per online node); bridge → guest for
>   an untagged NIC (`netN` with `bridge=`, no `tag=`); bridge → VLAN → guest for a NIC with
>   `tag=N` (on a bridge that is not VLAN-aware Proxmox builds a `vmbr0v<N>` bridge for the tag, and
>   `/network` does not list it: lab, 2026-10-30, a NIC tagged 30 on Node-B's `vmbr0`, so it draws no
>   second bridge). A VLAN vertex is per node, bridge and tag (`proxmoxve--<cluster>--net--<node>--<bridge>--vlan<N>`;
>   Proxmox cannot say that VLAN 30 on two nodes is one segment), and only VLANs a guest NIC uses are
>   drawn; `trunks=` is not drawn per VLAN, the guest hangs off the bridge. A NIC on a VNet joins the
>   VNet, as before; a NIC on a bridge the node's `/network` does not list draws nothing. An SDN
>   zone stays under the node, never under the bridge a VLAN zone rides on: a bridge → zone edge
>   joins two instance vertices, which the cluster-wide map does not draw (lab, 2026-10-30, §5).
>   Carriers, both on `Node_Network`, typed `VirtualSwitch` (LogicMonitor's External Resource Types
>   list has no VLAN type; `VirtualSwitch` drew the SDN vertices on the lab): each bridge instance
>   stamps `proxmoxve--<cluster>--net--<node>--<bridge>`, and new VLAN instances (wildvalue
>   `<bridge>-vlan<N>`, instance group `vlan`) stamp the VLAN key. Discovery finds the VLANs from the
>   guest configs on its own node (one guest list per type and one config read per guest there,
>   hourly, inside `pve.api.budget.ms`). A VLAN takes its bridge's `Active`, and neither `Healthy`
>   nor `Ports` (amended 2026-10-31, below); collection learns the VLAN instances from
>   `datasourceinstanceProps` (LogicMonitor's recipes; seen on the lab, 2026-10-30, §5), so
>   its per-poll cost stays one `/network` call. Bridge → VLAN joins two instances and is expected
>   on the bridge's own map, not the cluster-wide one.
>   A VLAN no guest on the node uses any more keeps its instance, as every module in the suite
>   keeps what it no longer discovers (user, 2026-10-30): it drops off the map, since the plan draws
>   nothing to it, still reports its bridge's state, and is deleted by hand.
> - **A child that only copies its parent's state never alerts (amended 2026-10-31, user: "like a
>   dependency alert -- the main thing alerts, not all the children").** A VLAN reports its bridge's
>   `Active` and no `Healthy`; an SDN VNet reports its zone's `NodesTotal` and `NodesOK` and no
>   `Healthy`. Neither has a state of its own in what the suite reads (Proxmox gives a guest-only VLAN
>   none; the VNet figures are the zone's), so their copies of the parent's alerting datapoint fired
>   only with it: one bridge or zone outage raised one more alert per VLAN or VNet. LogicMonitor's
>   Dependent Alert Mapping would not fold them together: it works on resources, not instances, and
>   only on Ping and Host Status reachability (https://www.logicmonitor.com/support/dependent-alert-mapping).
>   The child still shows the outage (`Active` 0, `NodesOK` below `NodesTotal`) without notifying.
>   Proxmox does report a VNet's own `status` per node (`/nodes/<n>/sdn/zones/<zone>/content`, seen on
>   the lab); a VNet read from there would have a state of its own, and an alert of its own with it.
> - **Where it is decided.** `pveTopoInput` (the reads) and `pveTopoPlan` (the edges) in the
>   preamble; the TopologySource only turns keys into ERIs. Cost per hourly run: a handful of
>   cluster reads, seven or so per online node (with /network, 2026-10-30) plus one per ZFS pool, and the guest-config reads it
>   already made.
> - **The cluster vertex's key is `proxmoxve--cluster--<cluster>`** (`pveTopoClusterKey`), no longer
>   `proxmoxve--<cluster>`: the portal keeps one vertex record per key, which outlives the instances
>   carrying it and kept the type it was first drawn as. Retyped `HyperVisorCluster`, and with its
>   instance deleted and rediscovered, the lab's cluster vertex kept its ID and its type `Cluster`
>   (lab, 2026-10-28); a new key is the only way to a new record. Under the new key the fresh
>   record took `HyperVisorCluster` from its instance and **took no Manage edges** across the topology
>   runs after the import, as `VMDatastore` took none; so the cluster is typed `Cluster`, the type that
>   drew it with every Manage edge since 2026-10-26.
> - **Volume groups** report `AllocatedPercent` without a threshold, never `UsedPercent`: the Proxmox
>   installer allocates nearly all of one by design, so it read 97% and alerted on the lab (user,
>   2026-10-28). Thin and ZFS pools keep `UsedPercent` and its alert.
> - **Unverified** until the lab sees it: that `HyperVisor` renders and the
>   node takes `HyperVisor` at priority 3 over `net.l2`; that the new carriers' instance vertices draw
>   and join the plan's edges; ZFS, Ceph and SDN (the lab has none).

- **Node vertices:** each node resource's own ERI, using v1's name-plus-IP key
  (`pveTopoNodeVertexKey`) and still exactly one key per vertex (v1 DESIGN §7, 2026-10-21).
- **Guest vertices:** the MAC, as in v1.
- **Cluster vertex:** unchanged from v1: `Proxmox_VE_Cluster_Status`'s one instance carries
  `proxmoxve--<cluster>`, type `Cluster`, and the map draws it with Cluster edges to every node
  (v1 spike 3 re-run, 2026-10-22). This holds whichever resource carries the cluster role, so Q8
  does not affect the map, and no cluster ERI PropertySource is needed.
- **With a standby (§3.1),** discovery runs on both resources, so the standby already holds every
  instance when it has to collect: a standby whose discovery printed nothing would have no
  instances until its next discovery, up to an hour later. Only the active resource's discovery
  stamps the cluster key on its instance, and only the active resource's TopologySource prints, so
  the map keeps one cluster vertex. After a takeover the key moves at the standby's next
  discovery. How the map draws the hour in between is [unverified, S8].

### 3.5 No migration from v1

**There is no migration path, by design** (user, 2026-10-25): neither version has any users, so
v2 is installed fresh and nothing converts v1's instances, history or properties.

One consequence remains, for testing only: the lab portal runs v1. v2's token property is
`pve.token.credential`, never v1's `pve.api.token.credential`, because v1's
`addCategory_Proxmox_VE` applies on `true()` and tags any resource holding v1's property with
`ProxmoxVE`, which applies all of v1 to it [v1, `pve_common.groovy` 62–69]. The new module names
(§3.2) keep the two from replacing each other on import. With both in one portal, the cluster key
`proxmoxve--<cluster>` sits on a v1 and a v2 instance, and both node ERI modules stamp the same
node key; the node keys merge, and the doubled cluster key's drawing is untested, which matters
only in the lab.

### 3.6 When a guest should be a resource

The user's position (2026-10-21): a guest needs to be a resource only for what can be seen from
inside it — an application, a service, a process, events or logs. Checked against LogicMonitor's
documentation:

| Need | An instance on the cluster role | A guest resource | Source |
|---|---|---|---|
| Hypervisor-side metrics (CPU, memory, disk and network I/O, status) | yes | no extra | v1, 0 HU |
| In-guest monitoring (applications, services, processes, logs, events) | no | **yes** | the user's point |
| Scheduled downtime per guest | **yes**: SDT is settable on an instance | yes | [Instance Tab](https://www.logicmonitor.com/support/instance-tab), [SDT Tab](https://www.logicmonitor.com/support/devices/devices-page-overview/scheduled-down-time-sdt-tab) |
| Access control per guest or tenant | **no**: role permissions are set on resource groups only; instances get threshold rights alone | **yes** | [Resources Role Permissions](https://www.logicmonitor.com/support/resources-role-permissions) |
| Alert routing by guest | by instance name in an alert rule [unverified] | yes, by group | — |
| Drawn under its node on the topology map, on a cluster | **yes, verified**: the instance-only `CT-Test` on the token-less `Node-B` was drawn under `Node-B` from an instance on `Node-A` (v1 DESIGN §7, 2026-10-22). An earlier draft said "not shown", citing spike 3's first run, which the re-run reversed | **yes, verified**: `Node-B` → `Debian-Test`; where a resource and an instance carry the same MAC, the edge reaches the resource (v1 DESIGN §7, 2026-10-22) | v1 portal checks |

So the user's position holds, with one exception: **multi-tenant access control** (an MSP, or a
team that owns some guests) needs guests as resources in groups. The map is not a reason to make a
guest a resource.

**Guest resources stay opt-in and filtered,** as in VMware's NetScan. A guest that is already a
resource through SNMP, SSH or WMI is adopted by deduplication, not duplicated. A NetScan-created
guest resource carries its MAC from the guest config (`pve.guest.mac`), and
`addERI_Proxmox_VE_GuestResource` stamps it, so the map's guest vertex opens that resource rather than
the instance, with no in-guest access needed. It stamps the bare MAC, the vertex's own key, beside
`proxmoxve--vm--<mac>`: the first version stamped only the latter, and on the lab map the NetScan's
`Webapp01` stood alone beside its instance vertex (lab map, 2026-10-26). Its cost, 1 HU, is the user's choice, per guest or
per filter. **A guest the NetScan finds no address for is not created by default** (user, 2026-10-25, spec review): its
hostname would be its name, which does not answer, so it would be dead from the start, as S2's
`Migration-Test` was. The run reports it instead; `pve.netscan.guests.unaddressed=true` creates
such guests anyway (NetScan spec §5.3).

**A guest's instances keep its Proxmox name** (user, 2026-11-06, after a rename on the lab).
Renaming a guest's resource leaves its instances on `guest.name` (`pveGuestDiscover`), so the two
can drift, and a workflow that asks people to rename new devices makes that routine. Kept as it
is, for the reasons on the product page (*Considerations > Guest Names*): an instance is the
hypervisor's view; only opted-in guests have a resource, so resource names would leave a mix; and
the cluster modules hold no portal credentials. LogicMonitor's own modules agree, read from the
lab portal the same day: `VMware_vSphere_VirtualMachineStatus` names an instance `vm.name` with
vCenter's object ID as its identity, `Citrix_VAD_MachineSummary` uses Citrix's DNS and machine
names, and neither calls the portal API or reads a display name. How `Xen VM Performance-` names
its instances is inside the Collector's built-in `ad_xen` discovery, so it is not visible. Rejected: showing
the resource's name as the instance name, which no suite read does; and publishing a VMID-to-name
list from the NetScan to carry the resource's name in the instance's description, which goes
beyond those suites for about 1.3 KB of the NetScan's limit. A rename in Proxmox reached the
instances on both the active and the standby resource within minutes, each keeping its instance
ID, and the active one's history and collection carried on (lab, 2026-11-06).

### 3.7 Licensing (from the user, 2026-10-21)

| Object | Host units |
|---|---|
| A cluster's management endpoint added as a resource (vCenter in VMware) | 1 |
| Each hypervisor host added as a resource | 1 each |
| Each VM added as its own resource | 1 each |
| Datastores, clusters, networks, resource pools, snapshots: instances or groups under a resource | 0 |
| VMs seen only through the cluster-level VM modules, not added as resources | 0 |

**What this means for Proxmox:**
- **Nodes:** 1 HU each. They are resources in v1 already, since the map needs them.
- **Guests as instances:** 0 HU. This is the default.
- **Guest resources:** 1 HU each, so opt-in only.
- **A separate cluster resource is one new HU per cluster** that v1 does not spend: v1's
  token-holding node doubles as the cluster. Since S2 (§3.1) it exists **only where the cluster
  has an address of its own**; without one, the cluster role sits on an active and a standby node,
  0 HU, as in v1. The catch of the node columns: the cluster-level instances live on node
  resources, and leave with them if those nodes are retired (the install guide says how to move
  the role first). So v2 is the middle column for a cluster without an address, the right-hand
  column for one with a VIP, proxy or DNS name.

#### v1 against v2, in host units (2026-10-25)

From the table above: 1 HU per resource, 0 per instance. *N* is the nodes in a cluster, *G* its
guests, *S* the guests selected for guest resources, and *A* the guests that are already resources
through SNMP, WMI or SSH. Those *A* cost 1 HU each under both versions alike, and v2's
deduplication adopts them, so selecting them adds nothing; the rows below take them to be among
the selected.

| Deployment | v1 | v2, no cluster address: role on two nodes | v2, cluster address: separate cluster resource |
|---|---|---|---|
| Standalone host | 1 | 1 | 1 (a standalone host never has a dedicated resource) |
| Cheapest possible, per cluster | **1**: the token holder alone collects everything, node-level modules included, by fan-out; only the other nodes are missing from the map | **2** (`pve.netscan.nodes=false`): only the two role nodes, which carry the node modules for themselves and the cluster-level data; the other nodes are missing. One resource would leave no standby, so a node failure would silence the cluster (user, 2026-10-25, spec review) | **2**: the cluster resource and its standby node |
| As documented (every node a resource) | *N* (v1 INSTALL §3.3, for the map) | *N* | *N* + 1 |
| + guests as resources | *N* + *A* (v1 creates none; *A* are the user's own) | *N* + *S* | *N* + 1 + *S* |
| Lab: 2 nodes, 9 guests, guests off, none SNMP | 2 | 2 | 3 |
| One target cluster: 16 nodes, 1,000 guests, guests off, none SNMP | 16 | 16 | 17 |
| The same, 10 guests already SNMP, 50 selected (those 10 among them) | 16 + 10 = 26 | 16 + 50 = 66 | 67 |
| The same, 10 guests already SNMP, every guest selected | 26 | 16 + 1,000 = 1,016 | 1,017 |

**At its defaults v2 costs exactly what v1 costs as documented**, or one more per cluster that
has its own address. The licence cost of v2 is **opt-in**, and is entirely guests: *S* minus *A*,
the guests already monitored.

**At the scale target (Q6: 10 clusters of 16 nodes and 1,000 guests):** 160 HU under v1 as
documented; **160 under v2** with guests off and no cluster addresses, up to **170** if all ten
have a VIP, proxy or DNS name. Every guest selected adds up to 10,000 HU, less the guests already
monitored.

**Why one might be preferred:**

- **v1, when the licence budget is the constraint.** One resource per cluster still collects every
  node's disks, certificates, services and detail, because it fans out from the token holder. v2
  cannot match that at 1 HU: its node modules need node resources. v1 is also the simpler install
  (one property, no NetScan, no LogicMonitor API credentials, the Collector needs to reach one
  address).
- **v2, when the resources are worth their units.** At the same *N* HU it adds what v1 cannot:
  node alerts raised, routed and silenced on the node itself; cluster monitoring that survives the
  loss of any one node; no hand-set token, category or topology property, and no stale category
  when a host joins a cluster; and, for the guests someone selects, access control per tenant and
  in-guest monitoring organised by cluster and pool — at 1 HU per guest not already monitored.
- **The risk in v2 is a single switch.** `pve.netscan.guests=true` with no filter on one cluster
  of the scale target is 1,000 HU at the next hourly run. The default is off, the install guide pairs the switch
  with a filter, and the NetScan's output states how many guest resources the run would create.
- **API load is not a differentiator.** The total is the same either way (one bulk call per
  cluster-level module, one call per node per node-level module); v2 adds the NetScan's hourly
  2 + *N* calls, plus 2 per selected guest.

### 3.8 Carried over from v1

**Everything is copied into this repository** from v1 commit `2e0237b` (v1's tag `v1.0.0`; `dca3f23` since v1's history rewrite, 2026-10-27) (v1 complete; the copy is tagged `v1-base`), the commit
recorded here, as the skill pins its fixtures: all 19 modules' scripts and definitions as the
starting point of §3.2's rows, and the pieces below unchanged except where stated (user,
2026-10-25: v2 is standalone and customises its own copy). **Done 2026-10-25,** at the user's
request: copied verbatim with `git archive 2e0237b`, v1's documentation under `docs/v1/`, so every
later change shows as a diff against v1. Checked the same day: every one of v1's 71 tracked files
matches its copy; the build output is byte-identical to v1's and to the skill's portal-verified
fixtures; the Docker compile job and the harness (1,378 checks) pass. That includes what v1 added after `e6873b7`: graphs on every
DataSource and the build's `check_graphs`, `pveSizeLabel` sizes in instance names and descriptions,
and the rule that end-user text points at Proxmox's own views because stderr on a successful run is
not shown (v1 DESIGN §7). v1 keeps its own history; a later v1 fix reaches v2 only by copying it over.

- `scripts/lib/pve_common.groovy`: properties, TLS, HTTP, `pveWildValue`, the emit and discovery
  helpers, the topology key and guest MAC helpers. The token is read from `pve.token.credential`
  (§3.5); the other `pve.api.*` names stay, since v1 keys on none of them. Additions: the role
  check every cluster module begins with (§3.1); failover across `pve.api.hosts`, used by the
  cluster role only (§3.2); per-node requests addressed to the owning node, bounded concurrency and
  a time budget for the O(guests) loops (§3.9).
- `build/` (`build.py`, `dashboards.py`, `groovylint.py`), `tests/` (the Docker compile job, the
  harness and its mock API), the dashboard validation and the lint run order. The build's
  module-name and category checks change with §3.1 and §3.2.
- v1 DESIGN §1–§6: naming, collection by BatchScript over `/cluster/resources`, Proxmox `id` as
  wildvalue, `derive` counters, template filtering, the cost tiers.
- Every portal lesson recorded in v1 DESIGN §7 and in the skill.

### 3.9 Scale: 10 clusters × 16 nodes × 1,000 guests (Q6, user 2026-10-25)

The target the design is built for, though the lab (2 nodes, 9 guests) cannot test it. The user's
rule: as scalable as realistic real-world deployments need.

**The steady load is small.** From v1's own intervals and per-module costs (v1 CLAUDE.md), per
cluster per hour:

| Where | Calls/hour | Of which O(guests), hourly |
|---|---|---|
| Active cluster role (the cluster resource or a node) | ~2,550 (with the shared config read below; ~3,550 without), + 192 for the health score's `rrddata` reads at 16 nodes, + ~180 for the role check on a node (none on a cluster resource), + 396 for `GuestPerformance`'s per-node guest lists at 16 nodes (amended 2026-10-30), + 12 × (2 + online nodes running a VM + VMs with the agent enabled) for `VMHealth`, ~2,600 at 16 nodes and 200 agent VMs (amended 2026-11-04) | ~2,000: one guest-config read (GuestStatus discovery and Topology together) and one snapshot read per guest |
| Standby (§3.1) | ~210: the role check on each of the ~89 cluster-module polls an hour, two calls to itself (`/cluster/status`, `/nodes/<self>/services`), none behind a cluster address, which is checked by ping and port 8006; and the cluster modules' hourly discoveries, which on a standby list without reading guest configs (code, 2026-10-26: the role check is not shared through `lm.cache`, as an earlier draft said) | 0 |
| Each node resource | ~55, to itself: ~31 as in v1, + 24 for the pressure and quorum reads of `Node_Detail` | 0 |
| 16 nodes | ~880 | 0 |
| NetScan, guests off | 18 | 0 (up to ~2,000 with every guest selected) |
| **One cluster** | **~4,000, about 1 a second** | |
| **Ten clusters** | **~40,000**, spread over their Collectors | |

The largest 5-minute cost is `Proxmox_VE_Cluster_Status`'s migration history, 2 calls per node
every 5 minutes (~430 an hour at 16 nodes); acceptable, and the first to move to a longer interval
if a site needs it.

**What limits scale is not the average but the hourly per-guest loops:** ~1,000 calls in a row
inside one script run, against one API node, which is also a production hypervisor. So v2 builds
these rules into every O(guests) and O(nodes) loop:

1. **One guest-config read per hour, not two.** v1's backlog item (v1 DESIGN §4) is built in v2:
   whichever of GuestStatus discovery and the TopologySource runs first caches each guest's config
   through `lm.cache`, and the other reads the cache, falling back to the API on a miss. Saves
   ~1,000 calls an hour per cluster. Needs Q4 (S7).
2. **Ask the node that owns the object.** A per-guest or per-node read (`/nodes/<n>/...`) goes
   straight to node `<n>`'s address from `pve.api.hosts`, not through the API address, which would
   proxy it there anyway. That spreads the hourly ~2,000 calls over 16 nodes instead of one, and
   halves their hops. The Collector already has to reach every node for the node modules (§3.2).
   A node it cannot reach falls back to the API address.
3. **A per-node circuit breaker** in every loop, as v1's Snapshots has: one failure skips the rest
   of that node's objects for the run, so a sick node costs one timeout, not 60.
4. **Bounded concurrency** for O(guests) loops: `pve.api.concurrency`, default 2, so 1,000 reads
   take half the wall time without crowding the node's own API workers (pveproxy and pvedaemon
   run a small fixed pool each, 3 by default [unverified on 9.2]), which the Proxmox UI and its
   users share. Rule 2 already spreads the load, so 2 per node in flight is the ceiling.
5. **A time budget** inside every O(guests) loop, below the Collector's script timeout (its value
   for each module type is [unverified]; S2 reads it). If the budget runs out, the run emits what
   it has, says so, and withholds the rest: no fabricated values. If S2's per-call latency says
   1,000 guests would not fit, the loop spreads the guests over several runs with a cursor in
   `lm.cache`. That is designed, and built only if measured. The same budget bounds
   `Proxmox_VE_Cluster_Status`'s per-node loops (rrddata for the health score, task history for
   migrations), which are O(nodes) but cost a timeout each for a node that hangs (final review,
   2026-10-26).
6. **A request for one node fails over once at most.** A `/nodes/<name>/...` path is answered
   by that node, whichever address proxies it, so trying every address in `pve.api.hosts` for a
   node that hangs costs a timeout per address; the cluster role tries two (final review,
   2026-10-26).

**On the LogicMonitor side:** each cluster-level guest module holds 1,000 instances on its
cluster resource, and Backups one per guest per job. Whether the portal limits instances per
module is [unverified]; LogicMonitor's own VMware modules carry every VM of a vCenter the same
way. One Collector, or an auto-balanced Collector group, per cluster keeps each cluster's load
apart, as LogicMonitor advises for vSphere (research §2). Deduplication on a portal of ~10,000
devices takes VMware's one-query-per-resource path (NetScan spec §6).

**Tested how:** the harness gets a generated fixture of 16 nodes and 1,000 guests, and asserts
the call count per module against this table, the breaker, the budget and the concurrency bound,
so a change that adds an O(guests) call fails locally. The latency side needs a real cluster:
S2 measures the lab's per-call time; the scale itself is for end-user review, as v1 recorded
for its own scale claim (v1 DESIGN §7).

## 4. Open questions

The spikes in §5 answer Q3–Q4, run together with the user. The user's questions, Q6–Q9, are
answered (2026-10-25).

- **Q1. Answered** 2026-10-25 (§3.2): VMware's VM modules apply to the vCenter resource; per-host
  VM modules exist only for standalone ESXi.
- **Q2. Answered** by S2 (2026-10-25): an Enhanced Script NetScan creates the resources, their
  properties and the group path it names (NetScan spec §10).
- **Q3.** Does `lm.api` deduplication adopt an existing SNMP or WMI guest resource, or only report
  it? And can MAC matching be added?
- **Q4.** Does `lm.cache` share data between a TopologySource and a DataSource's discovery on one
  Collector? Needed at the scale target for the single guest-config read (§3.2).
- **Q5. Licensing:** answered in §3.7. `pve.netscan.guests` defaults to off.
- **Q6. Scale target: answered** — 10 clusters of 16 nodes and 1,000 guests each (§3.7, §3.9).
- **Q7. Where the token lives: answered** — one Proxmox API token per cluster (user, confirmed
  2026-10-25), held by that cluster's NetScan and written onto its cluster and node resources
  (NetScan spec §7).
- **Q8. The cluster role: answered, then revised** — first a separate cluster resource (user,
  2026-10-25); after S2 showed such a resource is dead without an address of its own, an active
  and a standby resource: the cluster resource and a node where the cluster has a VIP, proxy or
  DNS name, two nodes where it has none (user, 2026-10-25; §3.1, §3.7).
- **Q9. Node hostnames: answered** — the node's `/cluster/status` address by default, the name
  as an option (NetScan spec §5.2).

## 5. Spikes, before any plan

| Spike | Answers | Method | Cost |
|---|---|---|---|
| S1 | Q1 | read the VMware VM modules' AppliesTo | **done** 2026-10-25, from LogicMonitor's exports |
| S2 | Q2 | a throwaway NetScan against the lab cluster that creates resources in a test group; detail in NetScan spec §10. **Run 2026-10-25:** resources and groups created; a cluster resource without an address is dead whatever collects on it (§3.1) | one import, one run, then delete the group |
| S3 | Q3 | the same NetScan run against the v1 node resources and a guest already monitored over SNMP | **Done 2026-10-26** on the lab (NetScan spec §2, §6, §10): with every guest selected and `hostname.source` unset, all six guests already monitored in-guest were caught by address and not sent; with `hostname.source=lm` and *All matching resources*, the SNMP guest Nvr01 was adopted (properties, `ProxmoxVE_Guest`, the Guests group, same device). Re-runs rewrite values on the NetScan's own resources under the defaults; a manual save detaches a resource from its NetScan and it is still updated. Nvr01 kept its own categories beside `ProxmoxVE_Guest` |
| S5 | NetScan re-runs | NetScan spec §10. **Done 2026-10-25:** a re-run overwrites values and adds properties, categories and groups, but never removes any; the cluster role became a property (§3.1) | four runs of a throwaway NetScan |
| S6 | guest-address privileges | NetScan spec §10. **Done 2026-10-25:** `PVEAuditor` suffices on 9.2.3 | API calls from a workstation |
| S7 | Q4 | a throwaway TopologySource and DataSource on one Collector, one writing an `lm.cache` key and the other reading it | **Half done 2026-10-26:** `lm.cache` keeps a value between runs (Collector debug console), which the hand-back uses. Whether a TopologySource and a DataSource share it is **deferred** (user, 2026-10-26): it only decides rule 1's single guest-config read, an optimisation the scale fixture shows is not needed |
| S4 | failover; `/nodes/localhost` | the preamble with two addresses, the first unreachable; and one `GET /nodes/localhost/status` over HTTPS | **Done 2026-10-26** on the lab: with pveproxy stopped on Node-A (the active node), its cluster modules kept collecting through Node-B's API, Node-B stayed quiet, and Node-A's Node Detail went quiet (node modules never fail over). `/nodes/localhost` was not needed: nodes are named by `pve.node` |
| S8 | the standby (§3.1): does it take over when the active node is shut down, and do its open alerts clear when it goes quiet again? **Done 2026-10-26** on the lab, by stopping corosync on Node-A (16:41-16:47 for the final run): one collector at a time, the standby reporting its own view, every alert it raised (Cluster Status `Quorate`, `NodesOffline`, `HealthScore`, `NodesOnlinePercent`; Cluster Nodes `Node-A` Status; Node Detail `Quorate`) firing, and all of them clearing through one hand-back poll after Node-A returned. Found on the way and fixed: a node with corosync down reports a stale view (own-corosync check), a standby read the stale node through `pve.api.url` (own API first), a two-node standby never had quorum (two-node rule), and No Data never clears an alert (hand-back) | the built `Cluster_Status` on the lab's two nodes; shut down the active one, raise an alert on the standby, start the active one again | one import, one node restart |
| S9 | can a USB device a guest passes through be its own map vertex (node → device → guest), and with what type? | throwaway `S9_PVE_USB` (instances carrying the device keys) and `S9_PVE_USB_Topology` on Node-A, on a spike branch never merged; branch, plan and portal modules deleted after the result (user, 2026-10-29) | **Stopped at gate 0, 2026-10-29** on the lab: `GET /nodes/<node>/hardware/usb` answers `403 Permission check failed (/, Sys.Modify)` to the `PVEAuditor` token, which reads `/cluster/status`, the guest list and `/cluster/mapping/usb` (empty on the lab) fine; the token is not widened. A vertex from the guest config alone would name only a vendor and product ID (`usbN: host=vid:pid`), so the user chose to drop USB passthrough from the map instead (§3.4, amended 2026-10-29). Found on the way: the portal's AD Test Script shows only instance lines (neither stderr nor other stdout), and a TopologySource interval must be 1800, 3600, 14400 or 43200 seconds (900 refused at import) |

**Verification by layer.** What each layer (local checks / portal import / live target) has
proved, the suite's one record of it (moved here from CLAUDE.md, user 2026-10-29). Add a row when
a layer changes; spike results stay in their rows above.

| Layer | Date | What it proved |
|---|---|---|
| Portal import | 2026-10-26, 2026-10-27 | Every module imports, through `tools/Import-Modules.ps1` and the portal for the PropertySources; the NetScan runs on the Collector, the trimmed 29,784-byte build included; the dashboards in `dashboards/` are the portal's exports of the final layout (user, 2026-10-27). Every module re-imported 2026-10-27 with the review's notes (user). The status-names build re-imported too (user, 2026-10-27): the names show on the datapoints, and an alert on a stopped guest's `Status` (a temporary `< 1` threshold) read "Status: Not running (0)" |
| Live target: `Labcluster` (two nodes, PVE 9.2.3, no HA, no Ceph, no replication) | 2026-10-26 | S2, S3, S4, S5, S6 and S8 done (rows above): the NetScan creates Node-A (active), Node-B (standby) and the guest Webapp01, and a re-run adds nothing and leaves the expected properties; the standby takes over when corosync or pveproxy stops on the active and hands back with its alerts cleared. The guest ERI's bare-MAC key joins a NetScan-created guest to its map vertex: Webapp01, drawn alone beside its vertex before the fix, is drawn once, under Node-A (user, 2026-10-26). After S3's Nvr01 adoption, a run with every guest selected adopted the other five (Media01, audio01, Relay01, Kiosk01, automation01: one `adopted:` line each in the report, portal names kept, Nvr01's too, so the `lm` display-name fix holds). Unexplained: three runs that missed Node-A's value while it was attached. S7's sharing half is deferred (user, 2026-10-26) |
| Local checks | 2026-10-27 | After the review fixes, the lab-detail scrub and the status names: build clean; compile job passed; harness 1,489 of 1,489; lint 0 errors, 4 warnings; both dashboard exports check clean |
| v2.1.0, the vSphere topology model: local checks | 2026-10-28 | §3.4 amended; merged from `topology-vsphere-model`. Build clean (23 modules); compile job passed; harness 1,856 of 1,856; lint 0 errors, 4 warnings; both dashboards check clean |
| v2.1.0: portal import and live target | 2026-10-28, 2026-10-29 | Imported and run on the lab (user, 2026-10-28): nodes draw as `HyperVisor`; node -> store, every guest -> its stores (Media01 -> its root store, and -> a USB directory store through its bind mount), store -> thin pool -> volume group -> disk; bridges, ports, bonds and VLAN interfaces stay off the map (user, 2026-10-28); volume groups report `AllocatedPercent` with no alert. **Store vertices typed `VMDatastore` took no edges** -- before and after their instances were deleted and rediscovered -- and took every edge once typed `StorageVolume`. The portal keeps a vertex record per key with its first type; a fresh cluster record typed `HyperVisorCluster` took no Manage edges, so the cluster is `Cluster` under a key of its own shape, `proxmoxve--cluster--<name>`: confirmed, a new record with both Manage edges on the first run after the retype (lab, 2026-10-28), and the old `proxmoxve--<name>` vertex is drawn nowhere: the portal's `/topology/data` around both nodes and the cluster instance holds one `Cluster` vertex, the new key's (lab, 2026-10-29) |
| USB passthrough off the map, the 403 reason: local checks, portal import and live target | 2026-10-29 | Branch `topo-drop-usb`. Build clean (23 modules); compile job passed; harness 1,857 of 1,857 (`topo-volumes` and `auth-403-reason` each watched fail first); lint 0 errors, 4 warnings; NetScan 30,442 bytes. On the lab (user, 2026-10-29): after import, discovery and a topology run, automation01 has no Node-A → guest Storage edge (its USB dongles), and keeps its Compute edge and its store edge; Media01 still reaches its USB directory store through its bind mount, and Nvr01 keeps its storage edge |
| v2.1.1, the USB and 403 fixes: local checks | 2026-10-29 | The release build from `main` at the two fixes (user asked for a release): build clean (23 modules); compile job passed; harness 1,857 of 1,857; lint 0 errors, 4 warnings; both dashboards check clean and are byte-identical to v2.1.0's; every module and the NetScan differ from v2.1.0's only by the two fixes. Its portal and lab proof is the row above |
| Live target: a standalone Proxmox VE 9.2.3 host (one resource carrying both `ProxmoxVE_Cluster` and `ProxmoxVE_Node`, §3.1) | 2026-10-30 | Verified on the lab (user, 2026-10-30); the product page's compatibility list marks a standalone 9.2.3 host lab-verified to match |
| Guest pressure, ballooning and disk latency (§3.2, amended 2026-10-30): local checks and the lab API | 2026-10-30 | Branch `guest-pressure-balloon-latency`. Build clean (23 modules); compile job passed; harness 1,895 of 1,895 (the new `guest-*`, `memhost-qemu-only` and `scale-guest-perf` checks each watched fail first); lint 0 errors, 4 warnings; both dashboards check clean. The built `GuestPerformance` script, run twice a minute apart from a workstation against the lab (PVE 9.2.3, both nodes, a state map standing in for `lm.cache`): pressure for every guest on both nodes (string values from containers parsed), `BalloonMB` 0 on the one VM (no `balloon` minimum set, so it never inflates), its swap and fault counters, IOPS, and on the second run `DiskWriteLatencyMs` 1.09 with read latency withheld (no reads in the minute); no `MemoryHostMB` on containers |
| Guest pressure, ballooning and disk latency: portal import and live target | 2026-10-30 | Imported and polled on the lab (user, 2026-10-30), Poll Now's raw data: every guest on both nodes reports the six Pressure datapoints (container string values parsed: one reads IO some 6.0, full 5.27); automation01 reports `DiskReadLatencyMs` 0.46 and `DiskWriteLatencyMs` 1.2, so the previous totals survived in the Collector's own `lm.cache`, and the derive rates read `DiskReadIOPS` 2.28, `DiskWriteIOPS` 2.75, `MajorPageFaultRate` 2.06 per second; no `MemoryHostMB` on any container; nothing on stderr. Ballooning: with `balloon 4096` set through `qm monitor` on automation01 (6144 MiB), the API read `actual` 4396 MiB, `BalloonMB` 1832.91, and the next poll `BalloonMB` 1308.62 as Proxmox handed memory back on a node under its 80% auto-ballooning threshold; guest swap stayed 0. The swap rates have only read 0 |
| SDN on Proxmox VE 9: a Simple zone and one VNet on the lab, local checks and the lab API | 2026-10-30 | The user created a Simple zone and a VNet and applied them on both nodes (2026-10-30). The API showed that PVE 9.2.3 lists a zone's state in `/cluster/resources` as type `network`, `network-type` `zone`, its name in `network` and its status `available`, beside a `localnetwork` zone per node that the cluster does not define, and answers `?type=sdn` with an empty list, so `Cluster_SDN` reported `NodesTotal` 0 and no `Healthy` on PVE 9. Fixed on branch `fix/sdn-pve9-resources`: the collect script reads `/cluster/resources` unfiltered (still one call) and takes Proxmox 8's shape (type `sdn`) and 9's. Build clean (23 modules); compile job passed; harness 1,894 of 1,894 (new `sdn-pve8`, `sdn-pve9`, `sdn-unapplied`); lint 0 errors, 4 warnings; both dashboards check clean. The built discovery and collect scripts run from a workstation against the lab: both instances (`zone-<zone>`, `vnet-<vnet>`) with their `VirtualSwitch` keys, and `NodesTotal` 2, `NodesOK` 2, `Healthy` 1 on each. No guest on the VNet yet, so the VNet → guest edge, and the portal, are still to see |
| SDN on Proxmox VE 9: portal import and live target | 2026-10-30 | The fixed `Cluster_SDN` imported and polled on the lab (user, 2026-10-30): both instances discovered on both role resources, slowly (discovery's own schedule); on the active node, Poll Now reports `NodesTotal` 2, `NodesOK` 2 and `Healthy` 1 for the zone and the VNet; on the standby, the script prints nothing and stderr is empty, so every datapoint reads "param not found" -- the role hand-off on a module new to the lab. |
| SDN on the topology map | 2026-10-30 | The user attached a second NIC on the VNet to a guest on each node (Relay01 on Node-A, a test container on Node-B). The plan, run from a workstation against the lab, draws node → zone (both nodes), zone → VNet and VNet → each guest. The TopologySource's Test Script on the active node printed the same 38 edges, zone → VNet among them. The portal's maps (user's screenshots, 2026-10-30): the zone instance's own map (1-degree) draws both nodes → zone → VNet; the cluster-wide map draws node → zone and VNet → Relay01, and the test container's VNet and storage edges only once the NetScan had made it a resource (until then it had no IPv4 address and was reported, not created). That map never draws zone → VNet: every edge it drew had a resource at one end, and none joining two instance vertices [inferred from the screenshots, not a LogicMonitor doc]. Zone → VNet is in the portal's topology, so the model is unchanged: node → zone → VNet → guest, as Proxmox presents it (`/nodes/<n>/sdn/zones/<zone>/content`) |
| Bridges and guest VLANs on the map (§3.4, amended 2026-10-30): local checks and the lab API | 2026-10-30 | Branch `topo-bridges-vlans`, plan `docs/superpowers/plans/2026-10-30-topology-bridges-vlans.md`. Build clean (23 modules); compile job passed; harness 1,949 of 1,949 after the whole-branch review added `net-vlan-collect-shape` and `topo-carriers-pve2` (new `topo-plan-edges` cases, `topo-net-not-drawn`, `topo-net-vnet-not-bridge` -- watched fail with the VNet exclusion removed --, `guest-nics`, `net-vlan-props`, `net-vlan-config-failure`, `net-vlan-collect`, `scale-node-network`, `Node_Network` in `topo-carriers` and `topo-carrier-namespace`, each watched fail first, except the no-binding case of `net-vlan-collect`, which states behaviour the code already had); lint 0 errors, 4 warnings; both dashboards check clean. The built discovery and the plan, run from a workstation against the lab (PVE 9.2.3), with a test container on Node-B given NICs tagged 30 and 40 and a second untagged one, and Relay01 on Node-A one tagged 30: each node's `vmbr0` and the VLANs its guests use, every key `VirtualSwitch`; VLAN 30 one vertex per node; one bridge → guest edge for two untagged NICs. With a Simple zone and a VLAN zone (on `vmbr0`, Node-B only) and a NIC on a VNet in each: node → VLAN zone from Node-B only, no bridge → zone edge, VNet NICs drawn from their VNets alone, no vertex for the VNet's tag; Node-B's `/network` does not list the VNets. Migrated (restart mode) to Node-A: the container's edges follow it, under Node-A's VLAN 30 beside Relay01's; Node-B discovers its bridge alone. Lab side effect: hot-adding NICs to the running test container left its `eth0` without its IPv4 address until the migration restarted it; Relay01 kept its own |
| Bridges and guest VLANs: portal import and live target | 2026-10-30 | Imported and run on the lab (user, 2026-10-30): `Node_Network` discovers `vmbr0` and `vmbr0 VLAN <N>` (instance group `vlan`) on both nodes; Poll Now on the VLAN instances reads `Active` 1 and `Healthy` 1, their bridge's values, so collection does receive its instances in `datasourceinstanceProps`. The first Poll Now, straight after discovery, returned nothing for the VLANs; after a re-import they reported [inferred: the Collector had not yet handed the new instances to the script]. The portal shows no stderr on exit 0, so a diagnostic printed there is invisible. The Topology Test Script printed every planned edge. Maps: the cluster-wide map draws node → bridge, bridge → guest, VLAN → guest, VNet → guest and node → zone, and not bridge → VLAN or zone → VNet (two instances); a bridge's or VLAN's own map draws bridge → VLAN → guest. The Connections filter with Network off hides the edges and leaves the network vertices on the map unconnected; the Resources filter picks instances by name, not by type |
| Only the parent alerts (§3.4, amended 2026-10-31): local checks | 2026-10-31 | Branch `vlan-alert-via-bridge`. A VLAN reports its bridge's `Active` alone; a VNet its zone's `NodesTotal` and `NodesOK` alone. Build clean (23 modules); harness 1,950 of 1,950 (`net-vlan-no-alert` new: a VLAN on a bridge that is down reads `Active` 0 and carries no `Healthy` while the bridge's `Healthy` is 0; `net-vlan-collect`, `net-vlan-collect-shape`, `sdn-pve8` and `sdn-pve9` changed; each watched fail first); lint 0 errors, 4 warnings; both dashboards check clean. Imported in the v2.2.0 row below |
| v2.2.0: local checks, portal import and live target | 2026-10-31 | The release build from `main` (user asked for the release once the backlog was done). Build clean (23 modules); harness 1,950 of 1,950; lint 0 errors, 4 warnings; both dashboards check clean. Against v2.1.1's build, four modules differ (`Cluster_GuestPerformance`, `Cluster_SDN`, `Node_Network`, `Cluster_Topology`); the other 19 and the NetScan are byte-for-byte the same, and the dashboards differ only in checkout line endings. The guest, SDN-on-PVE-9 and bridge/VLAN rows above hold its live proof. Portal import of the final `Node_Network`, `Cluster_SDN` and `Cluster_Topology` (user, 2026-10-31): a VLAN instance's Poll Now reports `Active` and leaves `Healthy` and `Ports` not found, its graphs titled Bridge State and Bridge Ports; a bridge reports all three; no new alerts. No SDN on the lab at the time, so a VNet without `Healthy` rests on the harness (`sdn-pve8`, `sdn-pve9`) |
| The troubleshooter (§3.2): local checks | 2026-11-01 | Branch `troubleshooter`. Build clean (24 modules); compile job all pass; harness 1,986 of 1,986 after the whole-branch review's fixes (a URL-form or underscore address, the certificate check's own trust) and decisions I2 and I4, its `trouble-*` cases covering each check's failure and pass, the chain stopping at the first failure but going on past a failed ping, discovery printing findings and nothing when healthy, collection clearing by value and printing 0 for a check not reached, a failover address taken out of `pve.api.hosts` resolved, and only this module auto-deleting; the skill's lint (branch `troubleshooter-auto-delete`) 0 errors. Not yet: portal import, `##DSIDESCRIPTION##` in an alert, the shape of `/access/permissions`, and the 30-day deletion on a live portal |
| The troubleshooter (§3.2): portal import | 2026-11-01 | Branch `troubleshooter` at `c66d8df`, imported by the user. AppliesTo matches both nodes. The Active Discovery Test Script on Node-A, a healthy node, answers "There is nothing applied to the selected resource.", read as no instances (no problem found); not yet told apart from a discovery that did not run. Not yet: an instance and its alert (`##DSIDESCRIPTION##`), its clearing by value, the shape of `/access/permissions`, the 30-day deletion. Then with `pve.node` set wrong on Node-A (user): discovery's instance appeared as *Node: set pve.node to Node-A*, its description and `auto.pve_finding` the full finding; but `Problem` read No Data on every 5-minute poll and no alert opened (API read: instance `wildValue` `node`, no `wildvalue` instance property). Collection now prints every check, binding or not (harness `trouble-collect-no-binding`, `trouble-collect-no-wildvalue`). Re-imported at `b7cd74a`: Poll Now read `Problem` 1; the first scheduled poll with `pve.node` wrong stored 1 and opened an error alert whose body carried the finding through `##DSIDESCRIPTION##` and the status name *Problem* through `##ALERTVALUEDISPLAYSTATUSNAME##`. A Poll Now raises no alert. On the way: the hourly NetScan set `pve.node` back between polls (it sends every property on every run, the resource detached by its manual save, as S3 saw), so one scheduled poll correctly stored 0. With `pve.node` fixed, the next scheduled poll stored 0 and the alert cleared (01:33:28 UTC). The instance stayed, as the import had left auto-delete off (row below); after the re-import at `7de67f6` the next discovery deleted it (23:25:27 EST, audit log). `/access/permissions?path=/` read from a workstation with the lab token: `data` is a map of path to a map of privilege to `1`, `/` alone under `path=/` (8 paths without it), its 7 privileges what the check reads. Not yet: the history's removal after 30 days, a non-propagating privilege (`0`) |
| Auto-delete read inverted (§3.2, amended 2026-11-01): portal import | 2026-11-01 | The troubleshooter's instance stayed after its fix. REST `autoDiscoveryConfig.persistentInstance` read `true` for the troubleshooter (shipped `autoDeleteInstances: true`) and `false` for every other multi-instance module (shipped `false`); the user read the UI: Node Storage Pools has *Automatically Delete Instances* ticked, *Delete after 30 days*, and the troubleshooter unticked. So up to v2.2.0 every module auto-deleted, against this spec. The audit log shows it acting: with `pve.node` wrong on Node-A, `Node_StoragePools` answered an empty list and both pools were deleted (twice, 19:53 and 20:24 EST); after the fix they came back under their old instance ids, history kept. SDN zone and VNets and a `Node_Network` VLAN were deleted the same way on 10-30 and 10-31, during the SDN and VLAN tests. Fixed by the per-module `autoDelete` above; harness `auto-delete-built` checks every built module against its definition. Re-imported at `7de67f6` by the user (`tools/Import-Modules.ps1`): REST `persistentInstance` matched `autoDelete` on all 17 modules with discovery, `deleteInactiveInstance` false on each. The portal's audit log names the stored value *Automatically Delete Instances* although it is `persistentInstance`: for the troubleshooter it logged "Automatically Delete Instances changed FROM: true TO: false" as the box went from unticked to ticked. With `pve.node` set wrong again (user, 23:35:43 EST), the troubleshooter's discovery ran 14 seconds later and re-created its instance under the same id (3788), while `Node_StoragePools` kept both pools through it and the 10 minutes after (no "disappeared" entry); the instances carry no discovery time, so that its discovery ran is read from the troubleshooter's, as the property change triggers both |
| v2.3.0: local checks, portal import and live target | 2026-11-01 | The release build from `main` at `f13c006` (user asked for the release). Build clean (24 modules); harness 1,988 of 1,988; compile job all pass; lint 0 errors, 11 warnings (7 of them the deliberate auto-delete modules); both dashboards check clean. Against v2.2.0: the troubleshooter added, and every module with discovery changed by its auto-delete setting. Imported by the user at `7de67f6` (same modules), every module's setting as decided (rows above) |
| v2.3.1: an empty guest list fails (§3.2): local checks, portal import and live target | 2026-11-02 | Branch `guest-list-empty`, merged for the release (user). `pveGuestList` throws on an empty `/cluster/resources?type=vm`, so Guest Status and Guest Performance discovery and Snapshots collection exit 2 (`pveTopoInput` passes `allowEmpty` and draws a cluster without guests). Build clean (24 modules); harness 1,992 of 1,992 (`guest-list-empty`: the three scripts exit 2 naming `VM.Audit`, the topology input succeeds); compile job all pass; lint 0 errors. Against v2.3.0, four modules differ: `Cluster_GuestStatus`, `Cluster_GuestPerformance`, `Cluster_Snapshots`, `Cluster_Topology`. Imported by the user (2026-11-01 23:52 EST): the portal carries the new scripts; all 8 guests stayed in each module on both nodes, none deleted, and the first Snapshots poll after it (00:00) stored data for all 8 on both. Not yet: an empty list seen on the lab (an under-privileged token) |
| An under-privileged token (§3.2): the lab API, portal and live target | 2026-11-02 | A test token with privilege separation, on v2.3.1 (user, steps from a walkthrough). With a role of `Sys.Audit`, `Datastore.Audit` and `SDN.Audit` on `/`, `/cluster/resources?type=vm` answered `{"data":[]}`: an empty list, not an error. With `PVEAuditor` on `/` and propagation off, `/access/permissions?path=/` answered the same 7 privileges each `0`, the value the troubleshooter's check reads as "without propagation". The real token at `/vms`, `/sdn/zones`, `/storage` and `/nodes` answers a map keyed by that path, with the privileges inherited from `/`, each `1`; that path's answer to a token without the privilege is not yet seen. Then Node-B's `pve.token.credential` set to the test token (09:04 EST, just after the hourly NetScan): the troubleshooter's `permissions` instance appeared 14 s later, Poll Now read `permissions.Problem=1` and the other checks 0, and its error alert opened (user, in the portal); its finding changed with the role; with the token removed before the property was restored, the `token` check took over (09:24); once restored, the next discovery deleted the instance (09:27:28). Guest Status, Guest Performance and Snapshots kept all 8 guests on both nodes throughout: v2.3.1's fix on a live target. `Cluster_Backups` did not: its discovery answered nothing and its 8 instances disappeared (09:04:38), coming back under their old ids once the token was restored (09:27:53), history kept. `Node_Network` showed nothing either way, as the lab's nodes carry no guest VLANs at the time. The instance's alert is not in the API afterwards: an instance's alerts go with it |
| Discoveries that auto-delete fail rather than succeed with less (§3.2, amended 2026-11-02): local checks | 2026-11-02 | Branch `acl-empty-lists` (user: "go ahead"). `pveListHidden` asked on an empty list by `pveGuestList`, `Cluster_Backups`, `Node_Replication` and `Cluster_SDN` discovery and `pveNodeVlans`; `Node_Replication` and `Cluster_SDN` exit 2 on a failed read, `Node_Network` on any gap in its VLAN read. Build clean (24 modules); compile job all pass; harness 2,013 of 2,013 (`guest-list-hidden`: missing, `0` and no path at all; `guest-list-empty` now a real empty cluster that succeeds, and no permissions call with guests listed; `acl-list-hidden`, `acl-list-empty`, `acl-list-broken` for the three; `net-vlan-hidden`; `net-vlan-config-failure` now exits 2); lint 0 errors, 11 warnings (the deliberate auto-delete modules and the PropertySource's `auto.` names); both dashboards check clean. Against v2.3.1, eight modules differ: `Cluster_GuestStatus`, `Cluster_GuestPerformance`, `Cluster_Snapshots`, `Cluster_Topology`, `Cluster_Backups`, `Cluster_SDN`, `Node_Network`, `Node_Replication`. Not yet: portal import, and a token without the privilege at `/vms` |
| Discoveries that auto-delete fail rather than succeed with less: portal import and live target | 2026-11-02 | Branch `acl-empty-lists` at `ac5f8e7`, imported by the user (11:35 EST): the portal's discovery scripts of the seven DataSources, Snapshots' collection and the TopologySource carry `pveListHidden`; no instance disappeared or appeared after it. A guest VLAN (tag 30, a test container on Node-B) and a Simple SDN zone added for the test (user) and discovered: `vmbr0-vlan30` on Node-B, the zone on both role resources. Then this morning's test repeated (user): a test token with `Sys.Audit`, `Datastore.Audit` and `SDN.Audit` on `/` answers `/access/permissions?path=/vms` with `{"/vms": {"Sys.Audit": 1, "SDN.Audit": 1, "Datastore.Audit": 1}}`, no `VM.Audit`; set as Node-B's `pve.token.credential` (12:13:47 EST, after the hourly NetScan), the discovery it triggered kept Backups' 8 instances (the morning's run had retired them at the same point), the 8 guests in Guest Status, Guest Performance and Snapshots, both of Node-B's `Node_Network` instances (the VLAN among them) and the SDN zone, which this token could see; the troubleshooter's `permissions` instance named `VM.Audit` (12:14:08) and its error alert opened at the next poll (12:18:25). With `PVEAuditor` on `/` without propagation, `/access/permissions?path=/vms` answers `{"/vms": {}}`, and the discovery run by hand (12:22:41) kept every instance again, SDN's zone now through its hidden path, while the troubleshooter's finding changed to "without propagation". No instance disappeared from 12:13 until the real token was restored (12:29:27); its discovery deleted the troubleshooter's instance (12:30:18), its alert going with it, and every count matched the baseline. Not on the lab: replication (no ZFS), a failed read on a live target |
| A disk that disappears alerts (§3.2, amended 2026-11-02): local checks | 2026-11-02 | Branch `disk-present`. `Node_Disks` gains `Present` (statusNames Missing/Present, threshold `< 1 1`). Build clean (24 modules); compile job all pass; harness 2,023 of 2,023 (`disk-present`: two instances gone, one bound by wildvalue and one by `pve_devpath` alone, read 0 and nothing else, listed disks 1, with or without a binding; `disk-present-empty`: an empty list exits 2 with instances, 0 without), both cases watched fail with `Present` forced to 1 and the empty guard removed; lint 0 errors, 11 warnings (as before); both dashboards check clean. Only `Node_Disks` differs from v2.3.2. The lab's Node-B lists a USB flash disk as `type` `usb`, SMART `UNKNOWN`. Not yet: portal import, and the disk unplugged |
| A disk that disappears alerts: portal import and live target | 2026-11-02 | Imported by the user; the portal shows `Present`'s threshold at error. With the module at 5 minutes for the test (a build not committed), a scheduled poll recorded the USB disk `Present` 1, but once it was unplugged the next two read No Data, not 0, and no alert opened. A temporary datapoint counting what the script read (1102: the binding there, a `Map`, two entries, none read) and a Poll Now printing the binding's classes found the cause: `datasourceinstanceProps` is a `java.util.HashMap` keyed `<module>-<instance name>`, and each entry a `com.santaba.common.util.ParamMap` carrying `wildvalue`, `wildvalue2`, `wildalias`, `system.instanceId`, `system.instanceDescription`, the `auto.*` and `predef.*` properties, which `pveBatchInstances`' `props instanceof Map` dropped, on scheduled polls and Poll Now alike. Fixed in the preamble (an entry is read if it answers `get(String)`); the harness now hands the binding over as the Collector does (`disk-present-parammap`, `net-vlan-collect` `collector`, `trouble-collect-parammap`, each watched fail first). Re-imported (15:12:20 EST): the poll at 15:14:53 still ran the old script; from 15:21:18 the script read both instances. Plugged in, `Present` 1 (15:21:18); unplugged, Proxmox stopped listing it (15:22:30) and the poll at 15:26:18 read `Present` 0 and opened an error alert, the other disk at 1; plugged back in, 1 and the alert cleared (15:30:43). The same fix reaches Node Network's VLAN collection and the troubleshooter's: the troubleshooter's No Data on a new instance (§3.2, 2026-11-01) was most likely this [inferred]; the 2026-10-30 Poll Now that showed VLAN values is not explained by it. Not yet: VLAN instances and a troubleshooter instance on the fixed build |
| The binding fix in Node Network and the troubleshooter: portal import and live target | 2026-11-02 | First on v2.3.2's modules. VLAN tag 30 on Node-B's test container again (user); `vmbr0-vlan30` discovered (16:22:24) and read `Active` No Data on every scheduled poll to 17:01:28, `vmbr0` 1. A documentation address (`192.0.2.10`) added to Node-A's `pve.api.hosts` (user): `failover-192-0-2-10` found (16:47:34) and its error alert opened; the address removed (16:56:59), the discovery that change triggered deleted the instance 20 s later (16:57:19), before any poll, and the alert showed as cleared about 2½ minutes after (user) -- so collection never needs the binding for an address removed by hand, and the lab cannot reach that path. Then the three modules imported from this branch (Node Disks back at 240 minutes, no diagnostic): `vmbr0-vlan30` read `Active` 1 with its bridge at 17:05:49 and 17:10:49. Not yet: a troubleshooter instance that only the binding knows (unreachable on the lab, above) |
| A backup alert names the guest, its job and why (§3.2, amended 2026-11-04): local checks, portal import and live target | 2026-11-04 | Branch `backup-failure-detail`. Build clean (24 modules), compile job all pass, harness 2,047 of 2,047 (`backups-reason`, `-record`, `-early`, `-early-all`, `-early-status`, `-prejob`, each watched fail), lint 0 errors, 11 warnings. Imported by Claude (11:55:54 EST): every Backups instance kept. A test storage and a test job backing up one test container on Node-B (user): a good run, then one failed by locking the container; discovery (12:37:45) wrote "Backed up by lmtest. Last failure in the run started ... on Node-B: CT is locked (backup)" and stamped the run's start, and the collection at 13:05:54 read `FailedSinceLastBackup` 1 and opened the error alert with that line in its body. Then the storage disabled and the job run by hand (user): Proxmox failed it before logging a command line (`TASK ERROR: could not activate storage ...: storage ... is disabled`, the task id naming the guest), which the first build would have pinned on every job guest on the run's node; fixed (`0db12bb`), re-imported (14:28:51), and the discovery it triggered named that error on the test container alone (14:29:05). Then a second test job on Node-A backing up two guests to the disabled storage, one of them also in the cluster's real job to another storage, run by hand (user): the task id named no guest, and the next discovery (15:47:38) named the error on the test job's two instances alone, the real job's instance of the same guest reading 0; the collection at 15:53:00 opened both error alerts with that line. A good backup of the first test container to the test storage (user, 15:46): discovery dropped its failure, and the same collection read 0 and cleared its alert (15:53:05) |
| A guest set to start at boot that is not running alerts (§3.2, amended 2026-11-04): local checks, portal import and live target | 2026-11-04 | Branch `guest-onboot`. Build clean (24 modules), compile job all pass, harness 2,032 of 2,032 (`guest-onboot-ad`, `guest-onboot-collect`, `guest-eri-namespace` updated: configs are read under a topology namespace), each watched fail; lint 0 errors, 11 warnings. Imported by Claude (11:55:54 EST): every Guest Status instance kept, `auto.pve_onboot` stamped from each guest's config. A test container on Node-B set to start at boot and stopped (user, about 12:03): `StartAtBootNotRunning` read 1 at 12:06, 12:09 and 12:12, and the error alert opened at 12:12:23 -- a trigger interval of 2 alerts on the third poll in a row, not the second (`5c6286a`); started again, the 12:15:23 poll read 0 and the alert cleared (12:15:32). Not yet: an HA-managed guest, a locked one, a guest on a node that is down |
| Guest contention thresholds (§3.2, gap review #6): portal import and live target | 2026-11-04 | Branch `guest-pressure-thresholds`, imported. Four `yes` loops in a one-core container held `PressureCPUSomePercent` at 99.7, and the error alert opened on the third poll; it cleared after the load ended. Memory thrashing and VM swap-in were not driven on the lab: their thresholds are checked locally only. Seen on the way: one capped container pulled the Cluster Status `HealthScore` to 54 through node-wide pressure, left for the backlog |
| Reboot required (§3.2, gap review #4): portal import and live target | 2026-11-04 | Branch `node-reboot-required`, imported, with the interval lowered to 5 minutes for the test. Node-B running 7.0.2-6 with 7.0.14-28 installed read `RebootRequired` 1 and opened the warning; a reboot into 7.0.14-28 cleared it. Node-B's `proxmox-ve` row read Origin "unknown" until `apt update` gave it a repository, withholding `UpdatesAvailable`; it then read 0 |
| VM Health (§3.2, gap review #5): portal import and live target | 2026-11-04, 2026-11-05 | Branch `guest-agent`, imported, on `automation01` (user allowed it for this test). With the agent service stopped, `/agent/info` answered HTTP 500 in about 3.1 seconds, `AgentResponding` read 0 and the alert opened; starting the agent cleared it. `qm suspend` showed `/cluster/resources` calling a paused VM "paused", which read as stopped, so the node's own list now decides, and Guest Status leaves a paused VM out of `StartAtBootNotRunning`. On that build, 2026-11-05: `Paused` 1 from 05:14:52 UTC and the error alert on the second poll, 05:19:52; `StartAtBootNotRunning` 0 and no Guest Status alert; `AgentResponding` No Data; the standby's instance No Data. After `qm resume`, the 13:05:36 poll read `Paused` 0 and `AgentResponding` 1, and the alert cleared. A real I/O-error pause and a guest panic were not tried, and Proxmox VE 8 stays unverified |
| v2.6.0: local checks | 2026-11-05 | Branch `release-v2.6.0`, the three branches above merged, their harness conflicts being additions on both sides. Build clean (25 modules); compile job all pass; harness 2,127 of 2,127; lint 0 errors, 12 warnings; both dashboards check clean. The portal's collect scripts for the four changed modules match this build |
| VM swap-in (§3.2, gap review #6): live target | 2026-11-05 | On v2.6.0, in a throwaway VM with 1 GiB of memory and 3 GB of swap, `stress-ng --vm 1 --vm-bytes 1400M`. `GuestSwapInRateMB` read 16.68, 18.98 and 16.73 against about 19 MB/s from the raw counters, and the error opened on the third poll. After the load ended, the first poll under 10 ended the error and opened a warning at 8.37, which the next poll cleared |
| Memory thrashing (§3.2, gap review #6): live target | 2026-11-05, 2026-11-06 | On v2.6.0, a 512 MB container read 8.36, 21.37, 11.57, 20.24 and 18.14 against `> 5 15` and never alerted: a value moving into a higher band restarts the count (LogicMonitor's Datapoint Overview and Static Thresholds pages). A steadier run read 7.37, 5.44, 12.37 and 7.81, and the warning opened on the fourth poll, one later than the skill's rule; seen once, unexplained. It cleared on the first poll under 5. On `> 5` (branch `guest-pressure-single-level`, imported), 5.47, 12.78 and 6.76 opened the warning on the third poll. That run stayed under 15, so a load crossing the old error line was not repeated on the single level |
| VM Health, a guest panic and a real I/O-error pause (§3.2, gap review #5): live target | 2026-11-06 | A throwaway VM on Node-B with `-device pvpanic -action panic=pause`. `echo c > /proc/sysrq-trigger`: `/cluster/resources` read `guest-panicked`, the node's list `running` with qmpstatus `guest-panicked`. `Paused` read 1 and the error opened on the second poll; it cleared once the VM was back. A 4 GB qcow2 on a 1 GiB loop-mounted directory storage, filled from the guest with `dd`: QEMU stopped the VM at 957 MB, `/cluster/resources` read `io-error`, the node's list `running` with qmpstatus `io-error`, and `Paused` raised the error on the second poll. Both raised a false `StartAtBootNotRunning` on v2.6.0 (third poll) |
| Only a stopped guest is down (§3.2): portal import and live target | 2026-11-06 | Branch `guest-status-panicked`, imported with the VM still in `io-error`. The false alert cleared on the first poll after the import, `StartAtBootNotRunning` read 0 from then on, and `Paused` stayed open. `qm stop` then read 1 and opened the real alert on the third poll |
| v2.6.1: local checks | 2026-11-06 | Branch `release-v2.6.1`, `guest-status-panicked` and `guest-pressure-single-level` merged. Build clean (25 modules); compile job all pass; harness 2,127 of 2,127; lint 0 errors, 12 warnings; both dashboards check clean. The portal's collect scripts for the two changed modules match this build |
| Only a move up a band restarts the alert count: live target | 2026-11-06 | Guest `CPUUsagePercent` `> 90 95 98`, `triggerInterval` 5, one-core container under `stress-ng`. Nine polls between 91.5 and 97 over 37 minutes, moving up a band at least every third poll: no alert. Then steady at 91.6: warning at 04:43:16, the sixth poll counted from the last move up (04:18:16, in the error band), so a move down does not restart the count. |
| One level on guest and node CPU, load per core and IO wait: portal import and live target | 2026-11-06 | Branch `cpu-load-single-level`, imported; the portal read back `> 90`, `> 85`, `> 1.5` and `> 20`, with memory and swap unchanged. The same bounce on guest `CPUUsagePercent`: over 90 from 05:15:06, warning at 05:40:06 on the sixth poll, held through the bounce, cleared 05:55:11 when the load ended. The three Node Detail datapoints were imported but not driven on the lab; they use the same mechanism. Local: compile and 2,134 harness checks pass, lint 0 errors, dashboards OK. |
| HA manager alerts (§3.2, gap review #7): portal import and live target | 2026-11-06 | Branch `ha-alerts`, Proxmox VE 9.2.3, one container under HA, both `pve-ha-crm` stopped. Proxmox keeps a stopped master listed, its status reading `old timestamp - dead?`, so the old check read 1 forever; the master status can also read `idle` while a removal is pending, so only `(active` counts now. On the final code: no HA read 2/2; healthy HA read 1/1 with no alert; managers stopped read `HAMasterPresent` 0 and `HAFencingArmed` 2, the error opened 14 minutes after the first bad poll and fencing stayed quiet, and it cleared on the first good poll after the managers restarted (reading 1/1). `ignored` and `disabled` services raised no alert. An `HAFencingArmed` alert opened on an earlier build stayed open for over 40 minutes of No Data after HA was removed, and cleared on the first poll that read 2: the reason the datapoints read 2 rather than being withheld. `HAFencingArmed` firing under a running master rests on the harness (`ha-unarmed`): the lab saw it only through the `idle` edge, which now reads 2 |
| An alert one poll late after a reschedule: live target | 2026-11-06 | `triggerInterval` 2 alerted on the third poll in one HA run and on the fourth in two: once just after an import, once when every module's poll times shifted on a Collector with no import (Cluster Status polled after 4 minutes 9 seconds, then kept the new times). The trigger for that shift is not known |
| Node clock offset (§3.2, gap review #8): portal import and live target | 2026-11-06 | Branch `clock-offset`. `/nodes/<n>/time` gives whole seconds; both nodes read 1 normally. `chrony` stopped on Node-A and its clock moved ahead: polls read 11, 21 and 21, the warning opened on the third poll, Node-B stayed quiet, and it cleared on the first poll (1) after `chrony` started again. Not seen: a slow drift, or a wrong Collector clock |
| v2.7.0: local checks | 2026-11-06 | Branch `release-v2.7.0`, `ha-alerts` and `clock-offset` merged. Build clean (25 modules); compile job all pass; harness 2,147 of 2,147; lint 0 errors, 16 warnings; both dashboards check clean |
| How Proxmox shows a store (§3.2): the lab API | 2026-11-06 | A throwaway `dir` store on a mount, Proxmox VE 9.2.3, read from `/cluster/resources?type=storage`. Mounted: `available`. Disabled: no row at all. Unmounted: `unknown`, with no `disk` or `maxdisk`, about 2.5 minutes later; the node's own `/nodes/<n>/storage` read `active` 0. Defined for all nodes and present on one: `unknown` on the other |
| HealthScore, worst area wins (§3.2): portal import and live target | 2026-11-06 | Branch `health-score`, imported; the portal's scripts matched the build. One-core container with four `stress-ng` workers on Node-B: the old score read 49.52 and 47.83 and raised an error; the new one read 99.55 under the same load (node CPU 30.7%, CPU pressure 88.7). The open `HealthScore` alert cleared one second after the import removed its threshold. Eight busy loops on Node-B's four cores: node CPU 100%, CPU pressure 90, `HealthPressure` and `HealthScore` 75 on both polls. Container under HA: `HealthHA` 100. Both `pve-ha-crm` stopped: `HealthHA` and `HealthScore` 50 on the next poll, against an old score above 90; 100 on the first poll after they restarted. A throwaway store: `HealthStorage` 75 at 92%, 50 at 97%, 100 when emptied, 50 unmounted. Not driven live: withholding (harness: `health-withheld-*`), a shared store, a node offline with quorum (the lab has no qdevice) |
| `EffectiveUsedPercent` (§3.2): portal import and live target | 2026-11-06 | Branch `health-score`. An 8 TB store at 83.8% read 61.1, the formula's value, and `UsedPercent` carried no threshold. A 1 GB store at 96.97% read 96.97 and raised the critical alert; it cleared on the first poll after the store emptied, ten minutes later. Not driven live: a large store reaching the alert levels, and ZFS and Ceph staying flat; the harness covers both |
| v2.8.0: local checks | 2026-11-06 | Branch `health-score`. Build clean (25 modules); compile job all pass; harness 2,192 of 2,192; lint 0 errors, 16 warnings; both dashboards check clean |
| v2.8.1: local checks | 2026-11-06 | Documentation only: the 25 modules, the NetScan and the dashboards are byte for byte as in v2.8.0. Build clean; harness 2,192 of 2,192 |
| v2.8.2: local checks | 2026-11-09 | The four v2.8.0 deferred minors. Build clean (25 modules); compile job all pass; harness 2,204 of 2,204; lint 0 errors, 16 warnings; both dashboards check clean. Against a build of v2.8.1, only `Proxmox_VE_Cluster_Status` and `Proxmox_VE_Cluster_StorageCapacity` differ; the NetScan and the dashboards are unchanged. The unavailable-store fix is lab-tested (row above); the standalone HA score rests on the harness |
| v2.8.3: local checks | 2026-12-23 | Documentation only: the 25 modules, the NetScan and the dashboards are byte for byte as in the v2.8.2 release zip. Build clean; lint 0 errors, 16 warnings; both dashboards check clean. The compile job and the harness were not rerun (Docker not running); v2.8.2 passed both with the same files |
| v2.8.4: local checks | 2026-12-23 | Documentation only: the 25 modules, the NetScan and the dashboards are byte for byte as in the v2.8.3 release zip. Build clean; lint 0 errors, 16 warnings; both dashboards check clean; links between the user pages checked. The compile job and the harness were not rerun |
| `tools/import-modules.sh`: local checks | 2026-12-23 | 18 checks pass in bash 3.2.57 (Linux container) against a stand-in import API that verifies each LMv1 signature; shellcheck clean. The same 18 pass on macOS 26.7.3 (Apple silicon) and 15.8.3 (Intel) with only the system's own bash, curl and LibreSSL (GitHub Actions run 51353270999). Not yet run against a portal |
| v2.8.5: local checks | 2026-12-23 | Import scripts added to the release zip; the 25 modules, the NetScan and the dashboards are byte for byte as in the v2.8.4 zip. Build clean; lint 0 errors, 16 warnings; both dashboards check clean. `import-modules.sh`: 19 checks pass in bash 3.2.57, the zip's own layout included. `Import-Modules.ps1` run from the zip's layout and from the repository with a stand-in Logic.Monitor module: 22 imported, 3 listed in each. The compile job and the harness were not rerun. Neither script's v2.8.5 form has been run against a portal |
| v2.8.5: `import-modules.sh` on a Mac | 2026-12-23 | 19 checks pass on macOS 15.8.3, Intel (GitHub Actions run 51359629028); no Apple silicon runner was available. On the user's Mac it stopped before connecting: it refused any key over 64 characters (user, 2026-12-23) |
| `import-modules.sh`, long keys and Bearer tokens: local checks | 2026-12-23 | The refusal reproduced with a 65-character key. 32 checks pass in bash 3.2.57: LMv1 keys of 1 to 300 characters, Bearer tokens, both typed at the prompts. Not yet run against a portal |
| `import-modules.sh` against a portal, first run | 2026-12-23 | From the user's Mac (user, 2026-12-23): the portal accepted the LMv1 signature with a key over 64 characters. It refused all 22 imports with HTTP 400, because `--preserve` sent two fields as one comma-separated value; LogicMonitor's v3 swagger gives `fieldsToPreserve` as a repeated parameter. Fixed that way; 34 checks pass in bash 3.2.57. No import has succeeded from this script yet |
| `import-modules.sh`: portal import | 2026-12-23 | From the user's Mac into a LogicMonitor portal, with an LMv1 token and `--preserve DATAPOINT_ALERT_THRESHOLDS,APPLIES_TO_SCRIPT`: 22 imported, 0 failed (user, 2026-12-23). The user then found changed alert thresholds missing. Tests on throwaway modules in the same portal (2026-12-23) kept them: `fieldsToPreserve` kept a changed, a cleared and an added threshold, and AppliesTo, in either order and through this script; without it the import reset them, and without `FORCE_OVERWRITE` it was refused as a duplicate. The 21 DataSources' update history holds two entries each, the first import on 2026-11-16 and this one, and no direct edit. The user's threshold was set outside the module. A threshold on an empty throwaway group survived three re-imports of the same file, with and without `fieldsToPreserve`, and the lab node's own SwapUsagePercent threshold, set at 09:57, was still there after the 10:53 import. A second full import from the user's Mac at 11:24 (22 modules) left all three custom thresholds on the lab's group, node and guest as they were (user and portal, 2026-12-23). Not checked: a re-import that renames or removes the datapoint; `Import-Modules.ps1 -Preserve` against a portal; a Bearer token |
| v2.8.6: local checks | 2026-12-23 | Import scripts and documentation only; the 25 modules, the NetScan and the dashboards are byte for byte as in the v2.8.5 zip. Build clean; lint 0 errors, 16 warnings; both dashboards check clean. The compile job and the harness were not rerun |
| v2.8.7: PropertySource import, both tools | 2026-12-23 | `/setting/propertyrules/importjson` took a plain and an ERI PropertySource (throwaway copies applying to nothing, since deleted): new and over an existing one, AppliesTo kept with `APPLIES_TO_SCRIPT` and reset without. `Import-Modules.ps1` (Logic.Monitor 7.10.0) and `import-modules.sh` (Git Bash) each imported both plus a DataSource into the portal; the Windows tool's scripts matched the files and the installed modules exactly; a broken file was reported as failed. 35 checks pass in bash 3.2.57 and on macOS 15.8.3, Intel (GitHub Actions run 51387283634). Compile job clean, harness 2204 checks passed, lint 0 errors, 16 warnings. Modules, NetScan and dashboards as in the v2.8.6 zip. Not checked: Apple silicon (no runner); the full 25 in one run against a portal; PropertySources from a Mac |
| v2.8.8: local checks | 2026-12-29 | Documentation only: the 25 modules, the NetScan, the dashboards and the import scripts are byte for byte as in the v2.8.7 release zip. Build clean; lint 0 errors, 16 warnings; both dashboards check clean; links between the user pages checked. The guide's steps to retire a node or guest are from the code, not run on the lab. The compile job and the harness were not rerun |
| An unavailable store reads `EffectiveUsedPercent` 0 (§3.2, v2.8.0 deferred minor): local checks, portal import and live target | 2026-11-09 | Branch `effective-used-unknown`. Build clean; compile job all pass; harness 2,194 of 2,194; lint 0 errors, 16 warnings. Imported with a 1-minute interval for the test. A 1 GiB tmpfs `dir` store on Node-A filled to 97.7% opened the critical `EffectiveUsedPercent` alert; unmounted, it read `unknown`, the alert cleared and `Status` opened; remounted and refilled, `Status` cleared and the critical alert reopened at 97.66 |

**Not yet seen on the lab:** Replication, Ceph and ZFS (the lab has none), a cluster address
(VIP/DNS), a large portal's one-at-a-time lookups, adoption under the default duplicate-IP
exclusion. Replication, Proxmox VE 8, Ceph, ZFS, a cluster address and true scale are left for end
users to test (user, 2026-11-05). `hostname.source=lm` is in use: the lab's hourly NetScan has
always run it (user, 2026-11-05).

## 6. Not in scope

- Per-guest Proxmox API modules on guest resources. Phase 1 is guests as resources for
  organisation and in-guest monitoring. No LogicMonitor hypervisor suite whose module placement
  is published does otherwise (research `2026-10-31-lm-guest-hypervisor-modules.md`, 2026-10-31).
- ~~LogSources, ConfigSources and the troubleshooter module~~ **added to scope** (user,
  2026-10-31); VMware ships all three, the troubleshooter as `VMware_LM_Troubleshooter`. Their
  designs go in §3.2, the troubleshooter's first.
- Deleting resources from the NetScan.
