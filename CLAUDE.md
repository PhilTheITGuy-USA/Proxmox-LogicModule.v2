# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

The second generation of the Proxmox VE LogicModule suite, **built**: 25 modules and an Enhanced
Script NetScan, on `main` (plan `docs/superpowers/plans/2026-10-25-proxmox-v2.md`, executed
2026-10-26). It began as a verbatim copy of v1 at `2e0237b` (v1's tag `v1.0.0`; `dca3f23` since v1's history rewrite, 2026-10-27), in the commit
tagged `v1-base`, so `git diff v1-base` shows every v2 change; v1 itself lives on in the sibling repo `..\Proxmox-LogicModule`.

**v2 is standalone** (user, 2026-10-25): it never requires v1, never changes v1, and **there is no
migration from v1** -- no one runs either version, so nothing is planned or built for one. Module
names (`Proxmox_VE_Cluster_*`, `Proxmox_VE_Node_*`, `addERI_Proxmox_VE_*`) and the token property
**`pve.token.credential`** (never v1's `pve.api.token.credential`) differ from v1's only so the two
never collide in a portal.

## Layout

- `modules/*.json` -- module definitions in the suite's own compact form, not LogicMonitor's
  export shape: `build_module` / `build_propertysource` / `build_topologysource` expand them, and
  their `collectScript` / `discoveryScript` name files in `scripts/`. `scripts/*.groovy` -- those
  scripts; the build prepends the shared preamble `scripts/lib/pve_common.groovy` to each. ERI
  and topology scripts land in `dist/scripts/collector-only/` (they need `lm.topo`), which the
  compile job and the harness never reach. Script names end `.ad.groovy` (Active Discovery),
  `.collect.groovy` or `.topo.groovy`; a discovery script can serve more than one module, so its
  name need not match a module (`Proxmox_VE_Cluster_Guests.ad.groovy`,
  `Proxmox_VE_Cluster_Storage.ad.groovy`) -- the module JSON is what names its scripts.
- `scripts/Proxmox_VE_NetScan.groovy` -- the NetScan body: the Collector-only reads (Proxmox, the
  `lm.api` portal lookup) and the emit. Its decisions live in `scripts/lib/pve_netscan.groovy`'s
  pure `pveNetscanPlan(input)`, so the harness tests them without a Collector.
- `dashboards/*.json` -- the final dashboards, `Proxmox VE` and `Proxmox VE Infrastructure`: the
  portal's own exports (user, 2026-10-27), kept verbatim. The build checks them against `modules/`
  and copies them into `dist/dashboards/` byte for byte; nothing generates them. A layout change
  is made in the portal and re-exported, then checked for lab names before it replaces the file.
- `build/build.py` -- assembles `dist/` and runs its cross-checks; `dashboards.py` (the dashboard
  validator), `groovylint.py`.
- `tests/` -- the Docker compile job, `harness.groovy` (mock Proxmox API, stand-in snippets for
  the NetScan smoke test) and `fixtures/` (including `scale.groovy`: 16 nodes, 1,000 guests).
- `tools/Import-Modules.ps1` -- imports `dist\*.json` through the Logic.Monitor PowerShell module
  (pwsh 7, a token whose role can manage modules). Its cmdlet has no PropertySource
  type, so those are posted from inside the module (its private `New-LMHeader` and
  `Invoke-LMRestMethod`), which a Logic.Monitor update can break.
- `tools/import-modules.sh` -- the same for a Mac or Linux (user, 2026-12-23), calling the import
  API itself. Keep it to **bash 3.2 and BSD tools** (what macOS ships), LF endings
  (`.gitattributes`), and the token off every command line. A behaviour change goes in both tools;
  its tests are `docker compose -f tests/docker-compose.yml run --rm mac-tool`.
- `dist/` is generated and gitignored: never edit or commit it. `dist/netscan/` holds the NetScan
  script and a `.console.groovy` copy with a property block for the Collector debug console.

## Commands

From the repo root; the workspace `..\CLAUDE.md` has the PowerShell forms of the lint.

```sh
python build/build.py                                        # build dist/ and run its checks
docker compose -f tests/docker-compose.yml run --rm compile  # groovyc, Groovy 4 / JDK 17
docker compose -f tests/docker-compose.yml run --rm tests    # mock-API harness
python ../logicmonitor-modules-skill/skill/scripts/lm_lint_module.py dist
python ../logicmonitor-modules-skill/skill/scripts/lm_dashboards.py check dist/dashboards/*.json --modules modules
```

Rebuild before the compile job or the harness: both read `dist/`, not the sources. The harness
has no single-test filter; `note('<name>', ...)` names each check, so read its `FAILED` lines:

```sh
docker compose -f tests/docker-compose.yml run --rm tests > "$TMP/harness.txt" 2>&1; grep FAILED "$TMP/harness.txt"
```

## Build rules that bite

- **`statusNames` on a datapoint** (`{"0": "Offline", "1": "Online"}`) becomes LogicMonitor's
  `statusDisplayNames`, shape from LM's monitoring-recipes template, portal-confirmed 2026-10-27. `check_status_names` reads
  the values off the script's `pveEmit(..., 'Name', cond ? 1 : 0)` and refuses names for any
  other set, and an alert body that doesn't use `##ALERTVALUEDISPLAYSTATUSNAME##`.
- **Each module ships only the preamble it reaches, without comments** (`shake_preamble`,
  `strip_comments`): an embedded script is capped at **49,135 characters** (portal API, 2026-10-26),
  checked by `check_script_lengths`. A preamble closure must be defined before the closures that
  use it (a Groovy closure can't see a later script variable), and the shaker finds references
  by name, so don't call a closure through a dynamic name.
- **The NetScan sits close to LogicMonitor's recommended 32 KB** (about 30 KB at v2.1.1; the
  size of `dist/netscan/Proxmox_VE_NetScan.groovy` is the current figure). Its output has its
  indentation halved (`compact_indent`, which refuses text holding `'''`, `"""` or `/$`, the
  marks of a multi-line string). The harness's `netscan-size` is the limit that counts: it fails
  above 31 KB, keeping a kilobyte free; past that, trim the NetScan rather than raise the limit.
- Collector objects are not Java collections: `hostProps` and `netscanProps` are
  `com.santaba.common.util.ParamMap` (`get` / `set`, no `put`, not a `Map`). Never type a
  parameter that receives them as `Map`. So is each entry of `datasourceinstanceProps` (a
  `HashMap` of them, lab 2026-11-02): read it through `pveBatchInstances`, and build a test's
  binding with the harness's `asCollectorInstances`, never from plain maps.
- **Module counts in prose are checked** (`check_doc_counts`): in `README.md` and this file, a
  number before "modules", "DataSources", "PropertySources" or "TopologySources" (digits or a
  word up to twenty) must match `modules/`, or the build fails.
- **Auto-delete is decided per module** (spec A§3.2, amended 2026-11-01): every module with
  discovery sets `"autoDelete": true` (instances discovery leaves out go after 30 days: guests,
  jobs, SDN, interfaces, the troubleshooter) or `false` (kept: pools, disks, services, cluster
  members), and the build refuses one without it. **The portal's import reads the export's
  `autoDeleteInstances` inverted** (`false` is what auto-deletes), so the build writes
  `not autoDelete` and refuses `autoDeleteInstances` in a definition; it always emits
  `deleteInactiveInstances: false`. The skill's lint warns on `false` outside a troubleshooter.
- Most sources are CRLF. When a Bash heredoc or `sed` must write a backslash, use the Edit tool instead:
  the Bash tool collapses doubled backslashes.

## The v2 architecture in brief

The specs (`docs/superpowers/specs/`, approved 2026-10-25; changes need the user's approval) are
the authority; this is the map.

- **Three resource roles by category**, set by whoever creates the resource, never inferred:
  `ProxmoxVE_Cluster` (≈ vCenter), `ProxmoxVE_Node` (≈ ESXi host), `ProxmoxVE_Guest` (≈ VMwareVM,
  opt-in via `pve.netscan.guests`, off by default: every resource is a host unit, instances are
  free). A standalone host carries both Cluster and Node categories.
- **The cluster role is an active and a standby resource** (A§3.1), the property
  `pve.cluster.role`, never a category. With a cluster address of its own (VIP, proxy, DNS name):
  a cluster resource plus the lowest-ID node as standby; otherwise the two lowest-ID nodes. A
  resource that doesn't answer on its own address is dead in LogicMonitor and silences its own
  alerts, so the standby collects only while the one ahead of it is down. `pveRole()` decides on
  each poll: an active node collects only with its own corosync running and quorum (or a
  two-node cluster); nodes read their own API first; a standby that stops collecting runs once
  more to clear its alerts (the hand-back, kept in `lm.cache`).
- **Cluster modules stay O(1) API calls per poll** and fail over across `pve.api.hosts` (on 5xx
  and connection errors, never 4xx; a `/nodes/<name>` path tries two addresses at most). **Node
  modules ask only their own node** and never fail over. O(guests) loops go to the owning node,
  with a per-node breaker, `pve.api.concurrency` and the `pve.api.budget.ms` budget.
- **The NetScan** creates and groups resources (`Cluster - <name>/Nodes|Guests`), sends every
  property with an explicit value on every run (a re-run overwrites and adds, never removes),
  deduplicates through `lm.api` (`pve.serial` first, then display name, hostname, address), and
  never deletes: it reports orphans and address changes in `pve.netscan.report` on the active
  resource, since the portal shows a NetScan's stderr nowhere. With `hostname.source=lm` it
  adopts a device it matches, and the portal's hostname and display name win on every run;
  adoption also needs the NetScan's *All matching resources*
  (guide's appendix, *Adopting Resources You Already Monitor*).
- **Lab facts about NetScans** (S3, 2026-10-26): a manual save of a resource detaches it from its
  NetScan (`scanConfigId` 0 in the audit log) and the NetScan still updates it; the audit log
  records only some of a NetScan's updates, so read the resource; `system.resourceUpdatedOn`
  does not change on a NetScan update.
- **Topology** is modelled on LogicMonitor's vSphere suite (spec A§3.4, amended 2026-10-28;
  research `docs/research/2026-10-28-lm-vsphere-topology.md`): Manage, Compute, Storage and
  Network edges, every one decided by the preamble's pure `pveTopoPlan(pveTopoInput())`, which
  the harness runs. Every vertex key is built by one preamble helper shared by the plan and the
  discovery that carries it, and the harness checks each carrier stamps only keys the plan draws.
- **Guest vertices** are keyed by the bare MAC of the first NIC, which GuestStatus
  instances and `addERI_Proxmox_VE_GuestResource` also carry; node keys are synthesised from name
  and corosync address and stamped by `addERI_Proxmox_VE_Node`.
- **The troubleshooter** (`Proxmox_VE_Troubleshooter`, A§3.2, user 2026-11-01) applies to every
  cluster and node resource with no role check. Its discovery runs a chain of checks (settings,
  address, ping, certificate, token, permissions, node, failover) and stops at the first failure,
  except ping, which is recorded without ending the chain. Each problem becomes an instance whose
  wildvalue names the check and whose name gives the fix, so a healthy resource has no instances
  and pays for discovery alone. Collection clears a problem by value (`Problem` 0), and prints 0
  for a check the chain didn't reach too. The harness's `trouble-*` cases cover it.

## Verification -- the one record

What each layer (local checks / portal import / live target) has proved is recorded in one place:
the architecture spec's §5, its spike table and the *Verification by layer* table under it, with
what the lab has not yet shown. When a layer changes, add a row there, not here.

## Documents

- `docs/suite-overview.md` -- the suite-level text (short description, overview, module table,
  keywords). Users get the suite from this repo's releases. **No doc mentions LogicMonitor's
  module marketplace at all**, not even to say the suite is not in it (user, 2026-12-23).
- `docs/proxmox-ve-monitoring.md` -- the **installation guide** (user, 2026-12-23; it replaced the
  product page modelled on LogicMonitor's vSphere article): numbered steps from first to last, at a
  **9th-grade reading level for non-native English readers** -- short sentences, one action per
  step. How something works goes in its *Appendix: How the Suite Works*, never in the steps. Keep it
  in step with the specs, and mark design intent no lab run has confirmed *(not yet verified)* (in
  the steps, plainly: "not tested yet").
- `docs/proxmox-ve-troubleshooting.md`, `docs/proxmox-ve-upgrading.md` -- split from that page. The
  three link to each other as siblings, so a release zip carries all three in one folder,
  beside `modules/`, `dashboards/`, `netscan/` and `tools/` (both import scripts).
- `docs/superpowers/specs/` -- the architecture spec (A) and the NetScan spec (N). N tags claims
  **[v1]**, **[vmware]**, **[unverified]** with the spike that settles each, or **[S<n>]** once a
  spike has seen it on the lab.
- `docs/research/` -- what LogicMonitor's own vSphere (and Nutanix) suites do. Claims are tagged
  **[doc]**, **[script]** or **[inferred]**; keep that tagging. The vSphere NetScan the user
  supplied is LogicMonitor's code: summarise it, never copy it in.
- `docs/reviews/` -- the readiness review (2026-10-26), whose numbered gaps the
  scrub and later fixes refer to ("review gap 1").
- `docs/v1/` -- v1's own documentation, as copied; "v1 DESIGN §7" and the like point there.

**Releases** are `v2.x.y` git tags on `main`, with no CHANGELOG: a release's notes are the
"Upgrading from v2.x.y" section in `docs/proxmox-ve-upgrading.md` (what changed, then the steps),
and spec §5 gets a row for what was verified.

Spec edits are dated and attributed to their evidence (a portal check, a live target, the user's
stated position, a LogicMonitor doc URL, a review); commit messages follow the same style, e.g.
`Spec §3.6: ... (v1 portal check 2026-10-22)`.
