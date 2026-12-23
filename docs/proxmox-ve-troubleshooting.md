# Proxmox VE Monitoring: Troubleshooting

Other pages: [Installation Guide](proxmox-ve-monitoring.md), [Upgrading](proxmox-ve-upgrading.md).

## The Troubleshooter Module

**Proxmox VE Troubleshooter** runs on every cluster and node resource. Every 15 minutes it checks,
in order, what the suite's modules need to collect, and stops at the first check that fails,
because the ones after it depend on it. Ping is the exception: nothing after it depends on it,
so a failed ping is reported and the checks go on. Each problem it finds is an instance under the resource,
named with its fix, and raises an error alert that carries the full finding. **A resource with no
troubleshooter instances has no problems.** The alert clears within five minutes of the fix; the
instance leaves the tree at the next check, and is deleted after 30 days.

| Instance | A problem when | The fix |
|---|---|---|
| `settings` | `pve.token.credential` is missing or is not the whole token string `user@realm!tokenid=secret` (a password does not work), or no API URL can be built | Set the property as the finding says |
| `address` | The resource's hostname does not resolve, or refuses or drops `pve.api.port` (8006) | Fix DNS or the hostname; open the port from the Collector |
| `ping` | The resource does not answer ping. LogicMonitor then treats it as dead and holds back its alerts | Allow ICMP from the Collector |
| `certificate` | The Collector does not trust the API's certificate, or it does not name the address. Not checked with `pve.api.insecure=true` | Install a certificate that names the address, or set `pve.api.insecure=true` |
| `token` | The API rejects the token (401) | Give the token a new secret and set it in `pve.token.credential` |
| `permissions` | The token lacks `Sys.Audit`, `VM.Audit`, `Datastore.Audit` or `SDN.Audit` on `/`, or holds them without propagation, or sees an empty cluster | Give the token `PVEAuditor` on `/`, propagated; with privilege separation, as the token's own ACL entry |
| `node` | On a node: `pve.node` names another node, corosync is not running, or the NetScan marked the node unreachable although the Collector reaches it | Set `pve.node`, start corosync, or run the NetScan |
| `failover-<address>` | On a resource with a cluster role: an address in `pve.api.hosts` does not answer | Bring the node back, or remove the address from `pve.api.hosts` |

Whether the alert shows the finding (through `##DSIDESCRIPTION##`) and the shape of Proxmox's
`/access/permissions` reply are *(not yet verified)* on a live portal; the instance's description
and its `auto.pve_finding` property always carry the finding.

## Common Problems

- **No data on any module:** check the token from the Collector's host. On Linux:

  ```sh
  curl -k -H 'Authorization: PVEAPIToken=<token string>' https://<node>:8006/api2/json/cluster/resources
  ```

  On Windows, in PowerShell (type `curl.exe`: plain `curl` is PowerShell 5.1's alias for
  `Invoke-WebRequest`, and `cmd.exe` does not treat `'` as a quote):

  ```powershell
  curl.exe -k -H 'Authorization: PVEAPIToken=<token string>' https://<node>:8006/api2/json/cluster/resources
  ```

  Keep the single quotes: the token string holds a `!`, which Bash expands inside double quotes.
  - A `401` means the token ID or secret is wrong.
  - A `403` means the token is valid but lacks a privilege. Proxmox names it, for example
    `403 Permission check failed (/, Sys.Audit)`, and the module's error carries that text. Give
    the token's user the `PVEAuditor` role on `/`; with `--privsep 1` the token needs that ACL
    entry itself.
  - An empty `data` array means the token authenticates but has no permissions: with
    `--privsep 1` it needs its own ACL.
- **A node's modules do not apply:** its `pve.netscan.reachable` is `false`, and
  `pve.netscan.status` gives the reason. The node was online in the cluster, but the Collector
  could not reach its own address (a node that is merely down keeps its modules);
  open port 8006 from the Collector, or set `pve.netscan.node.hostname=name` if the cluster
  address is on a network the Collector cannot reach.
- **The cluster resource shows as down:** its hostname does not answer ping. With a VIP or proxy,
  check it; without one, there should be no cluster resource, so check `pve.api.url` and
  `pve.netscan.cluster.address`. While it is down LogicMonitor holds back its other alerts, and
  the standby node collects.
- **A resource you deleted comes back with its old properties:** LogicMonitor keeps deleted
  resources under Recently Deleted, and a NetScan run restores one from there. Purge it from
  Recently Deleted as well.
- **A node shows as down although its modules collect:** the Collector cannot ping it.
  LogicMonitor judges a resource up from ping, not from API data; allow ICMP from the Collector.
  The NetScan's output and the node's `pve.netscan.status` report a failed ping.
- **No guests were added at all:** the NetScan has no LogicMonitor API credentials, and its
  output says so. Add them (Step 8.2 of the
  [Installation Guide](proxmox-ve-monitoring.md#82-add-the-properties)).
- **A selected guest was not added:** the NetScan found no address for it (no live address, no
  static one in its configuration) and its run output says so. Give the guest an address, or set
  `pve.netscan.guests.unaddressed=true` to add it by name; it will then show as down.

| User | Permissions |
|---|---|
| The token's user | `PVEAuditor` on `/`, propagated |
| The token, with `--privsep 1` | `PVEAuditor` on `/`, propagated, as its own ACL |

**Note:** `/cluster/resources` returns an empty list, not an error, to a token without
permissions, so an under-privileged token looks like an empty cluster.

## NetScan Troubleshooting

The NetScan checks each resource against those already in the portal, by display name, hostname
and address, and on a match follows `hostname.source`:

- unset (default): the existing resource is left alone, and the match is reported
- `lm`: the existing resource is adopted; the NetScan's properties and groups are written to it
- `netscan`: a second resource is added, named `<name> - <hostname>`, using one more host unit

**Note:** adopting existing resources needs `hostname.source=lm` **and** the settings under
[Adopting Resources You Already Monitor](proxmox-ve-monitoring.md#adopting-resources-you-already-monitor);
with `lm` alone, a run under the default criteria leaves them unchanged and reports nothing.

**Note:** editing and saving a resource in the portal detaches it from the NetScan that created
it (the audit log shows its scan configuration reset). The NetScan still updates it. The audit
log records only some of a NetScan's updates, so check the resource itself to see whether a run
changed it.

**Note:** a NetScan property can't be saved empty ("Properties cannot be empty"). To leave one
at its default, such as `pve.netscan.guests.filter.vmid` for every guest, delete the property
rather than clear its value; the NetScan treats a missing property as unset.

The NetScan never deletes a resource. A guest or node removed from Proxmox keeps its resource,
and the run reports it.

When a guest's address changes, the NetScan keeps the one resource under its old hostname, sets
`pve.netscan.status` to `address changed: was <old>, now <new>`, and says so in the run's report.
It cannot change a hostname itself, so change it under **Manage** to follow. A NetScan never changes a hostname
by sending a new one: LogicMonitor would create a second resource instead, named
`<hostname>#<collector id>` if the display name is taken.

**The report on the cluster's active resource** (`pve.netscan.report`, also written to the run's
log) says what each run did: which resources carry the cluster role, collisions, orphans, address
changes, and refusals. Two lines concern the LogicMonitor API token:

- **"no LogicMonitor API credentials: duplicate checking is off"** — `lmaccess.id` or
  `lmaccess.key` is not set.
- **"LogicMonitor API unavailable, no duplicate checking: …"** — the token was refused or the
  call failed; the message gives the reason. A role without **View** on **Resources** is the usual
  cause.
