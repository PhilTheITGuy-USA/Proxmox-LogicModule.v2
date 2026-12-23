# Proxmox VE LogicModule suite — v2

The second generation of the Proxmox VE suite for LogicMonitor. It models a cluster, its nodes
and, optionally, its guests as separate resources, the way LogicMonitor monitors vSphere:

- **An Enhanced Script NetScan** finds the cluster and creates its resources, grouped under
  `Cluster - <name>/Nodes` (and `/Guests`), without duplicating devices already in the portal.
- **Cluster modules** (quorum, health score, capacity, storage, backups, snapshots, guest status
  and performance, topology) run on one active resource with a standby that takes over while the
  active is down. A poll costs a fixed number of API calls, or a few per node, however many
  guests the cluster runs.
- **Node modules** (detail and pressure, disks, services, certificates, replication,
  subscription) run on each node's own resource and ask only that node.
- **A troubleshooter** checks what collection needs on every cluster and node resource and
  reports each problem as an instance named with its fix; a healthy resource shows none.
- **Guests as resources** are opt-in and filtered: every resource is a host unit, while the
  guest instances on the cluster resource are free.

v2 is standalone: it needs no v1 installed and never touches v1's modules. It is built: 25
modules and the NetScan, checked locally, imported into a portal and run against a two-node
Proxmox VE 9.2 lab cluster. The architecture spec's §5
(`docs/superpowers/specs/`) records what each of those layers has verified.

## Install

Follow the [Installation Guide](docs/proxmox-ve-monitoring.md). It takes you from the first step to
the last. LogicMonitor does not maintain or support these modules.

- **Downloaded the [release](https://github.com/PhilTheITGuy-USA/Proxmox-LogicModule.v2/releases) zip?**
  Import the modules from its `modules/` folder. The
  dashboards are in `dashboards/`, the NetScan script in `netscan/` and import scripts in `tools/`.
- **Downloaded the repo?** Run `python build/build.py` first, then install from the `dist/` folder
  it creates. The repo's own `modules/` folder is source code, not importable modules.

More documentation:

- [Appendix: How the Suite Works](docs/proxmox-ve-monitoring.md#appendix-how-the-suite-works): every feature, setting and module
- [Troubleshooting](docs/proxmox-ve-troubleshooting.md)
- [Upgrading](docs/proxmox-ve-upgrading.md)

## Build and test

```sh
python build/build.py                                        # build dist/ and run its checks
docker compose -f tests/docker-compose.yml run --rm compile  # groovyc, Groovy 4 / JDK 17
docker compose -f tests/docker-compose.yml run --rm tests    # mock-API harness
docker compose -f tests/docker-compose.yml run --rm mac-tool # tools/import-modules.sh in bash 3.2
```

To import the modules with a script instead of one at a time, use an API token that can manage
modules:

- **Mac or Linux:** `bash tools/import-modules.sh`. It needs nothing extra installed, and asks for
  your portal name and an LMv1 or Bearer token.
- **Windows:** in PowerShell 7, `Connect-LMAccount` (Logic.Monitor module), then
  `.\tools\Import-Modules.ps1` in the same window.

Both **overwrite** modules of the same name, and both list the PropertySources at the end for you to
import through the portal. The NetScan script is `dist/netscan/Proxmox_VE_NetScan.groovy`.

## Repository

- `modules/`, `scripts/` (with the shared preamble in `scripts/lib/`), `dashboards/`, `build/`,
  `tests/`, `tools/` — the suite's sources, build, harness and import tool
- `docs/proxmox-ve-*.md` — the user documentation: installation guide
  (`proxmox-ve-monitoring.md`, with an appendix on how the suite works), troubleshooting, upgrading
- `docs/superpowers/specs/` and `plans/` — the v2 design and its implementation plan
- `docs/research/` — what LogicMonitor's suites and the Proxmox community do, with sources
- `docs/v1/` — v1's own documentation; v2 began as a copy of v1 at `2e0237b` (v1's tag `v1.0.0`; `dca3f23` since v1's history rewrite, 2026-10-27), tagged `v1-base` here
