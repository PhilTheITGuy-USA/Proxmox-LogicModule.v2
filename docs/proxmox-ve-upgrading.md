# Proxmox VE Monitoring: Upgrading

Other pages: [Installation Guide](proxmox-ve-monitoring.md), [Troubleshooting](proxmox-ve-troubleshooting.md).

Find the version you have now and start at its section. If you are more than one version behind, also
take each section **above** it, up to the top of this page: each covers one release. Use the files
from the [latest release](https://github.com/PhilTheITGuy-USA/Proxmox-LogicModule.v2/releases/latest).

To re-import a module, import its file again as in
[Step 6 of the Installation Guide](proxmox-ve-monitoring.md#step-6-import-the-logicmodules).

## Upgrading from v2.8.7

Nothing to import: this release changes only the documentation. The Installation Guide now explains
[what happens when nodes and guests come and go](proxmox-ve-monitoring.md#when-nodes-and-guests-come-and-go),
with the steps to retire one. Step 8 shows how to choose the group for your new resources. The
modules, the NetScan, the dashboards and the import scripts are as in v2.8.7.

## Upgrading from v2.8.6

Nothing to import. The import scripts now import all 25 modules. Before, you had to import the three
PropertySources by hand. The modules, the NetScan and the dashboards are as in v2.8.6.

## Upgrading from v2.8.5

Nothing to import. This release fixes the import script for Mac and Linux. It refused every token
longer than 64 characters with the message `The Access Key is too long`. It now takes LMv1 keys of any
length, and Bearer tokens. Its `--preserve`
option now works with more than one field; LogicMonitor refused the list before. It keeps
thresholds changed in the module itself. An import does not touch thresholds set on a group or a
resource. The modules, the NetScan and the dashboards are as in v2.8.5.

## Upgrading from v2.8.4

Nothing to import. The release zip now has a `tools` folder with scripts that import the modules for
you, one for Mac and Linux and one for Windows. See
[Import with a Script](proxmox-ve-monitoring.md#import-with-a-script-optional). The modules, the
NetScan and the dashboards are as in v2.8.4.

## Upgrading from v2.8.3

Nothing to import: this release changes only the documentation. The setup page is now a step-by-step
installation guide with an appendix, and troubleshooting and upgrading have their own pages. The
modules, the NetScan and the dashboards are as in v2.8.3.

## Upgrading from v2.8.2

Nothing to import: this release changes only the documentation. The modules, the NetScan and the
dashboards are as in v2.8.2.

## Upgrading from v2.8.1

**A store that becomes unavailable clears its nearly-full alert.** `EffectiveUsedPercent` used to
send no value for a store with no size, and an alert already open on it stayed open until the store
came back. An unavailable store now reads 0, so that alert clears and `Status` alerts for the store
instead. A store that is available but reports no size still sends no value.

**A standalone host keeps its `HealthScore` when HA cannot be read.** A standalone host cannot
run HA, so a failed HA read there now gives `HealthHA` 100, where it used to leave `HealthHA` and
`HealthScore` at No Data *(not yet verified)*. On a cluster, an HA read that fails still withholds both.

Re-import `Proxmox_VE_Cluster_StorageCapacity` and `Proxmox_VE_Cluster_Status`. The other modules, the NetScan and the dashboards
are as in v2.8.1.

## Upgrading from v2.8.0

Nothing to import: this release adds [Guest Names](proxmox-ve-monitoring.md#guest-names) to the documentation. The modules, the
NetScan and the dashboards are as in v2.8.0.

## Upgrading from v2.7.0

**`HealthScore` means something new.** It is now the lowest of five areas, so it shows the
cluster's worst problem, and four new datapoints show which area that is:

| Area | Datapoint | 100 when | Otherwise |
|---|---|---|---|
| Quorum | `Quorate` | Quorate, or a standalone host | 0 |
| Nodes | `HealthNodes` | Every node online | Percent of nodes online |
| HA | `HealthHA` | No HA services; or the master is active, fencing is armed and no service is in error or fence | 50 |
| Storage | `HealthStorage` | Every store is available, with `EffectiveUsedPercent` under 90 | 75 at 90; 50 at 95 or a local store unavailable; 25 for a shared store unavailable |
| Pressure | `HealthPressure` | No node is stalled | 100 less the mean node stall, never below 75 |

A shared store unavailable, and a node offline while quorum holds, are *(not yet verified)*.

One guest held back by its CPU limit no longer lowers the score: CPU pressure counts only with a
node's CPU at 85% or more. Heavy I/O from one guest still can, because Proxmox cannot split it by
guest, but pressure stops at 75: it can show a slow cluster, not a broken one. Without pressure
figures, load per core stands in, with no CPU limit *(not yet verified)*.

An area that cannot be read shows No Data, and so does the score *(not yet verified)*, except
without quorum, which reads 0 whatever else is known. A token without `Datastore.Audit` sees no
storage, so `HealthStorage` and the score show No Data. Scores from before this release are not
comparable with new ones.

**`HealthScore` no longer alerts.** Quorum, nodes, HA and storage alert on their own, so those
problems alert once. Pressure does not: the old `< 70` was the only alert on it, so set a threshold
on Node Detail's pressure datapoints if you want one. The score is for dashboards. An alert open on
it when you import clears straight away.

**Storage alerts now depend on a store's size.** `UsedPercent` stays as the plain figure, with no
threshold. `EffectiveUsedPercent` takes its `> 80 90 95`: it is the same percentage, eased for
stores over 100 GB, because 90% of a 48 TB store is not the emergency 90% of a small disk is.

| Store size | Reads 90 at | Free space | Reads 95 at | Free space |
|---|---|---|---|---|
| 100 GB or less | 90% | 10 GB at 100 GB | 95% | 5 GB at 100 GB |
| 500 GB | 92.8% | 36 GB | 96.4% | 18 GB |
| 2 TB | 94.5% | 110 GB | 97.3% | 55 GB |
| 12 TB | 96.2% | 461 GB | 98.1% | 230 GB |
| 48 TB | 97.1% | 1.4 TB | 98.5% | 698 GB |
| 128 TB | 97.6% | 3.1 TB | 98.8% | 1.5 TB |

A large store warns later than it did: 12 TB first warns at about 92% used, not 80%. The figure
reads 0 until a large store is fairly full, so it has no graph, and the Used graph still shows
`UsedPercent`. ZFS and Ceph stores read their real percentage *(not yet verified)*, because they
suffer by how full they are, whatever their size. A store that should stay nearly full lowers
`HealthStorage` for as long as it does. So does a store defined for a node that does not have it,
which holds `HealthStorage` at 50: limit it to its nodes under **Datacenter > Storage**.

If you set your own threshold on `UsedPercent`, move it to `EffectiveUsedPercent`. An alert open on
`UsedPercent` at import should clear as `HealthScore`'s did *(not yet verified)*. The dashboards'
storage widgets still colour `UsedPercent` at 80 and 90, so a large store can show red with no alert.

Re-import `Proxmox_VE_Cluster_Status` and `Proxmox_VE_Cluster_StorageCapacity`. The other modules,
the NetScan and the dashboards are as in v2.7.0.

## Upgrading from v2.6.2

**A stopped HA manager raises an alert.** When a cluster has HA services and no running manager,
nothing restarts a failed guest. `HAMasterPresent` raises an error on the third poll in a row (10
to 15 minutes). It used to read 1 for as long as Proxmox listed a master, and Proxmox keeps
listing one that has stopped, so it now reads 1 only for a master Proxmox calls active. `HAFencingArmed` raises an error on the third poll in a row when the
master is running and fencing is not armed. A dead master gives one alert, not two.

Both datapoints read 2 on a cluster with no HA services, so they do not alert there, and a cluster
that stops using HA clears any alert that was open. `HAFencingArmed` also reads 2 while the master
is down, because the master alert covers it. Their lines moved from the Cluster State graph to a
new HA State graph, where 0 is a problem and 2 means no HA. Guests set to `ignored` or `disabled`
in HA raise no alert.

**A node with a wrong clock raises a warning.** `ClockOffsetSeconds` is the difference between the
node's clock and the Collector's, and warns on the third poll in a row above 5 seconds (10 to 15
minutes). Each poll costs one more small API call to the node. The reading is in whole seconds,
and it can be a second or so high from rounding alone. It does not show which clock is wrong: if
every node warns at once, check the Collector's clock first.

Re-import `Proxmox_VE_Cluster_Status` and `Proxmox_VE_Node_Detail`. The other modules, the NetScan
and the dashboards are as in v2.6.2.

## Upgrading from v2.6.1

**Four CPU and load alerts have one level.** A value that moves up a severity band restarts
LogicMonitor's count of polls in a row, so a busy guest or node moving between bands could stay
over the line for as long as it liked without alerting. Each of these datapoints now only warns,
and has no error or critical level:

| Module | Datapoint | Warning | Polls in a row |
|---|---|---|---|
| Guest Performance | `CPUUsagePercent` | 90 | 6 |
| Node Detail | `CPUUsagePercent` | 85 | 4 |
| Node Detail | `LoadPerCore` | 1.5 | 4 |
| Node Detail | `IOWaitPercent` | 20 | 6 |

If your alert routing pages only on error or critical, these four no longer page, so route their
warnings if you want them to. Memory and swap keep their levels, because they tend to climb and
stay rather than move back and forth.

Re-import `Proxmox_VE_Cluster_GuestPerformance` and `Proxmox_VE_Node_Detail`. The other modules,
the NetScan and the dashboards are as in v2.6.1.

## Upgrading from v2.6.0

**A VM that panics or hits a storage error now gives one alert, not two.** Guest Status raised
`StartAtBootNotRunning` on such a VM if it was set to start at boot, beside VM Health's `Paused`.
It now raises that alert only on a guest that is stopped.

**Guest Performance's contention alerts have one level.** A value that moves into a higher
severity band restarts LogicMonitor's count of polls in a row, so a guest crossing the error line
could thrash for as long as it liked without alerting. Each datapoint now warns, on the third poll
in a row, and has no error level:

| Datapoint | Warning |
|---|---|
| `PressureCPUSomePercent` | 25 |
| `PressureMemoryFullPercent` | 5 |
| `GuestSwapInRateMB` | 1 |

If you add an error level of your own, a guest crossing it restarts the count in the same way.

Re-import `Proxmox_VE_Cluster_GuestStatus` and `Proxmox_VE_Cluster_GuestPerformance`. The other
modules, the NetScan and the dashboards are as in v2.6.0.

## Upgrading from v2.5.0

**VM Health is a new module.** Proxmox reads a VM as running for as long as its QEMU process
exists, so Guest Status cannot see a VM that has stopped working. `Proxmox_VE_Cluster_VMHealth`
adds an instance for each VM, and containers are left out:

- `Paused` raises an error on the second poll in a row when QEMU has stopped the VM's CPUs,
  usually because its storage filled up or failed. A guest panic, or someone pausing the VM by
  hand, does the same. A backup, migration or snapshot that pauses a VM under a lock does not
  alert.
- `AgentResponding` raises an error on the third poll in a row (10 to 15 minutes) when a VM with
  the QEMU Guest Agent option on stops answering, so its operating system has hung or the agent
  has stopped. A reboot does not page. A VM with the option on and no agent installed reads 0,
  so turn the option off for it.

Guest Status no longer raises `StartAtBootNotRunning` on a paused VM, so a pause gives one alert,
from VM Health. `Status` still reads "Not running" while a VM is paused.

**Node Subscription** gains `RebootRequired`, a warning when a node has a newer kernel installed
than the one it is running, and `UpdatesAvailable`, the number of Proxmox packages with a newer
version in the node's package cache, which ships without a threshold. The module polls every 12
hours, so the warning can take that long to open or clear. A node pinned to an older kernel on
purpose will warn: disable the alert on that node. `UpdatesAvailable` reads No Data on a node
whose package cache knows no repository, until `apt update` has run there.

**Guest Performance** now alerts on contention, on the third poll in a row. v2.6.1 drops the
error level, so take the warning column:

| Datapoint | Warning | Error |
|---|---|---|
| `PressureCPUSomePercent` | 25 | 50 |
| `PressureMemoryFullPercent` | 5 | 15 |
| `GuestSwapInRateMB` | 1 | 10 |

These thresholds are starting points, so tune them on an instance group where a guest runs hot
by design. I/O pressure still ships without a threshold: a camera recorder's normal reads reach
23%.

1. Import `Proxmox_VE_Cluster_VMHealth`, and re-import `Proxmox_VE_Cluster_GuestPerformance`,
   `Proxmox_VE_Cluster_GuestStatus` and `Proxmox_VE_Node_Subscription`. The other modules, the
   NetScan and the dashboards are as in v2.5.0.
2. On Proxmox VE 8, for `AgentResponding`, give the token `VM.Monitor`, which `PVEAuditor` does
   not include *(not yet verified)*. Without it the datapoint reads No Data. Proxmox VE 9 needs
   nothing new.

## Upgrading from v2.4.0

A backup alert now says which guest failed, in which job, and why. The Backups instance's
description, which the alert prints, reads for example "Backed up by Nightly. Last failure in
the run started 2026-11-03 21:00 EST on Node-A: CT is locked (backup)". So the reason is always
there, the failure alerts once discovery, which now runs every 15 minutes, has recorded it:
normally within 15 minutes, and at most an hour after the run ended. A run that fails before it
reaches any guest, for example because its storage is offline, now fails each guest it was
meant to back up, with the run's error as the reason. It used to fail none. A run whose log
and error name neither its guests nor its storage still fails none, rather than guess.

`LastBackupAgeHours` now warns after 8 days without a good backup and raises an error after 14,
which catches a daily or weekly job that has stopped running. For a job that runs less often
than weekly, raise the threshold on its instance group.

Guest Status gains `StartAtBootNotRunning`: a guest set to **Start at boot** in Proxmox that is
not running raises an error once three polls in a row have seen it down: 6 minutes after the
first, up to 9 after it stopped. A restart does not page. A guest
that is locked by a task such as a stop-mode backup, a guest managed by HA, and a guest on a
node that is down do not alert. `Status` still ships without a threshold. To silence a guest
that is meant to stay stopped, turn off its Start at boot. The alert clears at the next
discovery, within the hour.

Discovery now records Start at boot from the guest configurations it already reads, including
when `topo.namespace` or `topo.blacklist` is set; there it still adds no topology keys. Until
that first discovery has run, the new datapoint is empty.

1. Re-import `Proxmox_VE_Cluster_Backups` and `Proxmox_VE_Cluster_GuestStatus`.
   `Proxmox_VE_Cluster_GuestPerformance` and `Proxmox_VE_Cluster_Snapshots` share the discovery
   code Guest Status extends, and their files differ for that alone: they behave as in v2.4.0,
   so re-importing them is optional. The other modules, the NetScan and the dashboards are as
   in v2.4.0.

## Upgrading from v2.3.2

Node Disks gains `Present`: a disk Proxmox no longer lists on its node raises an error alert,
where it used to turn grey. A disk taken out on purpose keeps alerting until its instance is
deleted. Disks are named by device (`sda`, `sdc`), so a reboot that renames them can report a
disk missing under its old name while discovery adds it under the new one.

Collection now reads the instances LogicMonitor hands a script, which it used to skip: each
arrives as a Collector type that is not a Java map. This is what lets `Present` reach a missing
disk. It also gives Node Network's VLAN instances their `Active` value on every poll, where they
read No Data, and lets the troubleshooter clear a problem it knows only from its instance *(not
yet verified)*.

1. Re-import `Proxmox_VE_Node_Disks`, `Proxmox_VE_Node_Network` and `Proxmox_VE_Troubleshooter`.
   The other modules, the NetScan and the dashboards are as in v2.3.2.

## Upgrading from v2.3.1

v2.3.2 is a fix release. v2.3.1 kept guests when the token could not see them; the same now
holds for every module whose instances are deleted after 30 days. Backups, Replication and SDN
discovery fail, rather than report nothing, when the token is not allowed to see what they list
(a token without `VM.Audit` deleted every Backups instance on the lab), and Replication, SDN and
Node Network fail rather than report nothing when Proxmox does not answer. Node Network fails
when it cannot read every guest's network settings, instead of dropping those VLANs. A cluster
that really has no guests yet now discovers cleanly, where v2.3.1 showed a failed discovery.

1. Re-import `Proxmox_VE_Cluster_Backups`, `Proxmox_VE_Cluster_SDN`,
   `Proxmox_VE_Node_Network`, `Proxmox_VE_Node_Replication`,
   `Proxmox_VE_Cluster_GuestStatus`, `Proxmox_VE_Cluster_GuestPerformance`,
   `Proxmox_VE_Cluster_Snapshots` and `Proxmox_VE_Cluster_Topology`. The other modules, the
   NetScan and the dashboards are as in v2.3.1.

## Upgrading from v2.3.0

v2.3.1 is a fix release. Guest discovery and Snapshots now fail, rather than report no guests,
when Proxmox lists none: an under-privileged token sees an empty list, and an empty answer would
retire every guest instance. On a cluster that has no guests yet, Guest Status, Guest
Performance and Snapshots show a failed discovery until the first guest exists.

1. Re-import `Proxmox_VE_Cluster_GuestStatus`, `Proxmox_VE_Cluster_GuestPerformance`,
   `Proxmox_VE_Cluster_Snapshots` and `Proxmox_VE_Cluster_Topology`. The other modules, the
   NetScan and the dashboards are as in v2.3.0.

## Upgrading from v2.2.0

v2.3.0 adds one module, **Proxmox VE Troubleshooter**, which checks what the other modules need
to collect and reports each problem as an instance named with its fix (see [Troubleshooting](proxmox-ve-troubleshooting.md)).
It also corrects every module's **Automatically Delete Instances** setting. Up to v2.2.0 the
setting was on for every module, against the suite's design, because LogicMonitor's import reads
the setting the other way round from how the modules wrote it. Now it is on only where an
instance going away is normal (see [Instances That Disappear](proxmox-ve-monitoring.md#instances-that-disappear)).
No property, the NetScan or the dashboards change.

1. Re-import every DataSource, and import `Proxmox_VE_Troubleshooter`. It applies to every
   cluster and node resource by category; nothing needs to be set.
2. A resource with no problems shows no troubleshooter instances. That is the healthy state.
3. Instances that up to v2.2.0 were deleted after 30 days come back with their history at the
   next discovery, if the object still exists and it is within the 30 days.

## Upgrading from v2.1.1

v2.2.0 adds guest pressure, ballooning and disk latency, draws bridges and guest VLANs on the
map, fixes SDN state on Proxmox VE 9, and stops child instances repeating their parent's alert.
Module names, properties, the NetScan and the dashboards are unchanged; four modules change.

- **Proxmox VE Cluster Guest Performance** gains, for every running guest, CPU, I/O and memory
  pressure (Proxmox's 10-second average); for VMs, the memory the balloon has reclaimed, guest
  swap rates and major page faults, and disk IOPS and read and write latency. None alerts.
  `MemoryHostMB` is now reported for VMs only: Proxmox sends 0 for every container, so a
  container's history for it stops rather than continuing at a false 0. The new figures cost one
  guest list per guest type per online node each poll.
- **Proxmox VE Cluster SDN** reads zone state in Proxmox VE 9's form as well as 8's. On 9 it
  reported no nodes and no `Healthy` before. A VNet now reports its zone's `NodesTotal` and
  `NodesOK` but no `Healthy`: only the zone alerts, once, when it fails on a node.
- **Proxmox VE Node Network** discovers, beside each bridge, the VLANs the node's guests use on it
  (`vmbr0 VLAN 30`, in the instance group `vlan`), which needs `VM.Audit` (part of `PVEAuditor`).
  A VLAN reports its bridge's `Active` and alerts on nothing: a bridge that goes down raises one
  alert. The **Ports** graph is now **Bridge Ports**; it and the Healthy line stay empty on a VLAN.
- **Proxmox VE Cluster Topology** draws node → bridge → guest, and node → bridge → VLAN → guest
  for a tagged NIC, beside node → SDN zone → VNet → guest. The map's **Connections** filter hides
  every Network edge at once; the bridge, VLAN, zone and VNet vertices stay on the map.

1. If a VNet has an open `Healthy` alert, wait for its zone to recover first. A VNet no longer
   reports `Healthy`, and LogicMonitor clears an alert only on a value back inside its threshold,
   never on No Data, so an alert open at the upgrade would stay open.
2. Re-import `Proxmox_VE_Cluster_GuestPerformance`, `Proxmox_VE_Cluster_SDN`,
   `Proxmox_VE_Node_Network` and `Proxmox_VE_Cluster_Topology`. The other modules, the NetScan
   and the dashboards are byte-for-byte as in v2.1.1.
3. Run Active Discovery for **Proxmox VE Node Network** on each node resource, **then** let the
   TopologySource run (saving it triggers a run), so the bridge and VLAN instances carry their
   vertex keys before the first run that draws them.
4. A VLAN no guest uses any more leaves the tree after 30 days, its history kept until then (see
   [Instances That Disappear](proxmox-ve-monitoring.md#instances-that-disappear)).

## Upgrading from v2.1.0

From v2.1.0 to v2.2.0: take step 1 under [Upgrading from v2.1.1](#upgrading-from-v211), then
the steps below with v2.2.0's modules, then steps 3 and 4 there.

v2.1.1 is a fix release. USB devices passed through to a guest no longer draw as a Storage edge
on the map, and a `403` from Proxmox now names the privilege it refused instead of
being reported as a rejected token. Module names, datapoints, properties and the dashboards are
unchanged.

1. Re-import every module, in the order given in
   [Step 6 of the Installation Guide](proxmox-ve-monitoring.md#step-6-import-the-logicmodules).
   Each module carries its own copy of the shared code that changed. Only
   `Proxmox_VE_Cluster_Topology` changes what is drawn; the others change only an error message.
2. Let the TopologySource run (saving it triggers a run). A guest's old USB Storage edge drops
   off the map.
3. Optionally paste the new NetScan script into each NetScan. It changes only the same error
   message, so a NetScan left at v2.1.0 keeps working.

USB devices passed through to a guest (a VM's **USB Device**, a container's `/dev/bus/usb`
device) are not drawn: Proxmox's guest config names only a vendor and product ID, so a Zigbee
or Z-Wave stick would show as a Storage edge from its node. A disk passed through by path, or a
host directory bind-mounted into a container, still draws as storage.

## Upgrading from v2.0.x

From v2.0.x to v2.2.0: take step 1 under [Upgrading from v2.1.1](#upgrading-from-v211), then
the steps below with v2.2.0's modules (they include its Active Discovery and topology run), then
step 4 there.

v2.1.0 draws the topology map the way LogicMonitor's vSphere suite does, with storage and
network layers under the nodes. Module names, datapoints, properties, the NetScan and the
dashboards are the same as in v2.0.x, so datapoint history and alert settings carry over. The
one visible change outside the map: `Proxmox_VE_Cluster_StorageCapacity` instance names now
say what kind of store each is (`local-lvm on Node-A (local, lvmthin, 363 GB)`), and their
history is kept. v2.0.0 to v2.0.1 changed only the documentation.

1. Import the four new modules: the DataSources `Proxmox_VE_Cluster_CephPools`,
   `Proxmox_VE_Cluster_SDN`, `Proxmox_VE_Node_Network` and `Proxmox_VE_Node_StoragePools`.
2. Re-import every other module, in the order given in
   [Step 6 of the Installation Guide](proxmox-ve-monitoring.md#step-6-import-the-logicmodules). Each module ships its own copy of the shared
   code the topology changes touched, so a module whose own script did not change still needs
   the new copy.
3. Run Active Discovery on each Proxmox resource, **then** let the TopologySource run (saving
   it triggers a run). The vertex keys must be on their instances before the first run that
   draws them.
4. Leave the NetScan and the dashboards as they are. Re-running the NetScan is not needed.

The cluster's map vertex has a new key, `proxmoxve--cluster--<cluster name>` in place of
`proxmoxve--<cluster name>`. After the upgrade the map draws the cluster under the new key,
with its edges to every node, and the vertex under the old key drops off the map.
