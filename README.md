<p align="center">
  <img src="docs/assets/readme-banner.svg" width="1200" alt="Trackstar — Give your Mac a day job. Orange, pink and lilac track rings with the Trackstar wordmark.">
</p>

<p align="center">
  <a href="https://github.com/Joojo7/Trackstar/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/Joojo7/Trackstar/ci.yml?branch=master&amp;label=CI&amp;labelColor=4c3745&amp;color=885068" alt="CI status"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-885068?labelColor=4c3745" alt="macOS 13 or later">
  <img src="https://img.shields.io/badge/arch-Intel%20%2B%20Apple%20Silicon-885068?labelColor=4c3745" alt="Intel and Apple Silicon">
  <img src="https://img.shields.io/badge/runtime-Linux%20VMs-885068?labelColor=4c3745" alt="Linux virtual machines">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-885068?labelColor=4c3745" alt="MIT license"></a>
</p>

<p align="center">
  <a href="https://joojo7.github.io/Trackstar/">Website</a> ·
  <a href="#get-running">Quickstart</a> ·
  <a href="#commands">Commands</a> ·
  <a href="SECURITY.md">Security</a> ·
  <a href="#roadmap">Roadmap</a>
</p>

# Trackstar

**Welcome to the self-hosted running club.** Your next GitHub Actions runner is already on your desk. Trackstar is a compact runner for Intel and Apple Silicon Macs, with a fresh **Linux VM for every job**, deleted afterwards.

Your hardware. Your workflows. Your pace.

## Get running

```sh
git clone https://github.com/Joojo7/Trackstar && cd Trackstar
./trackstar setup
```

Then in your workflow:

```yaml
runs-on: [self-hosted, trackstar]
```

## Small runner. Thoughtful defaults.

| | Built for your next run |
|---|---|
| **A clean start** | One fresh VM per job, deleted when it ends. |
| **Your Mac stays yours** | No host folders mounted. Your token stays in the macOS keychain. |
| **Bring your containers** | Rootless Docker, Docker Compose and Testcontainers work inside jobs. |
| **Ready for the next lap** | A background service handles queued jobs and restarts after reboot. |

```mermaid
flowchart LR
  queue[GitHub Actions queue] --> mac[Trackstar on your Mac]
  mac --> vm[Fresh Linux VM]
  vm --> job[Run one job]
  job --> cleanup[Delete the VM]
  style queue fill:#ffaace,stroke:#401b34,color:#401b34
  style mac fill:#ff743e,stroke:#401b34,color:#401b34
  style vm fill:#c9a4fa,stroke:#401b34,color:#401b34
  style job fill:#ffaace,stroke:#401b34,color:#401b34
  style cleanup fill:#c9a4fa,stroke:#401b34,color:#401b34
```

The host is macOS; jobs run in Linux guests through [Lima](https://lima-vm.io). See [project status](#status) and the [security model](SECURITY.md) before using it.

## What you need

- A Mac (Intel or Apple Silicon) on macOS 13 or later
- `curl` and `jq` (`brew install jq`)
- About 40 GB of free disk
- A GitHub repository or organisation you control

## Setup

Run `./trackstar setup`. It will:

1. Ask for the scope (one repo, or an org) and its name. A GitHub URL works too.
2. Ask for the label your workflows will use. The default is `trackstar`.
3. Install [Lima](https://lima-vm.io) if it is missing, from the signed release, with a checksum check.
4. Open the GitHub token form with the name, expiry and permissions pre-filled, then read your token through a hidden prompt into the macOS keychain.
5. Check the token with one API call.
6. Refuse a public repository unless you opt in (see "Public repositories").
7. Build the base VM (about 3 to 4 minutes the first time).
8. Start a background service that survives reboots.
9. Run a quick check and print the `runs-on` line to use.

Re-running `setup` keeps your token and an up-to-date base VM.

## Token

Create a fine-grained personal access token at <https://github.com/settings/personal-access-tokens/new>.

| Scope | Permissions |
|---|---|
| One repository | Repository: **Administration** read and write, **Actions** read-only |
| An organisation | Organisation: **Self-hosted runners** read and write. Repository: **Actions** read-only on the repos you watch |

- Use the shortest expiry you can live with.
- The token is stored only in your login keychain. It is never printed, logged, or put on a command line.
- Replace it any time with `./trackstar token rotate`.

## Using it

```yaml
jobs:
  test:
    runs-on: [self-hosted, trackstar]
    steps:
      - uses: actions/checkout@v4
      - run: npm test
```

Docker, `docker compose` and Testcontainers work inside jobs (rootless Docker).

### Fall back to GitHub when the Mac is off

```yaml
runs-on: ${{ fromJSON(vars.RUNS_ON || '"ubuntu-latest"') }}
```

- To use the Mac, set the repository variable `RUNS_ON` to `["self-hosted","linux","x64","trackstar"]` (`arm64` on Apple Silicon).
- To go back to GitHub's runners, delete the variable.

## Optional extras

Everything here is **off by default**. Switch one on with a single command; no config editing, no restart.

```sh
./trackstar features                 # see what is available and what is on
./trackstar enable load-guard        # then: ./trackstar disable load-guard
```

| Feature | What it does | Turn on |
|---|---|---|
| `load-guard` | Holds jobs while the Mac is low on memory or busy, so your Mac never slows down | `./trackstar enable load-guard` |
| `auto-size` | Sizes each job VM from this Mac's cores and RAM | `./trackstar enable auto-size` |
| `warm-spare` | Keeps one VM booted so jobs start about 14 s sooner. Costs idle RAM | `./trackstar enable warm-spare` |
| `alerts` | Messages a Slack, Discord or Teams webhook on problems (token expiring, queue unreadable, rebuild failed) | `./trackstar enable alerts https://hooks...` |
| `auto-repos` | Organisation scope: serve every active repo, no list to maintain (up to 40) | `./trackstar enable auto-repos` |
| `mirror` | Pull Docker images through a registry mirror | `./trackstar enable mirror https://mirror.example.com` |
| `rosetta` | Apple Silicon only: run x86-64 programs and `linux/amd64` images in the job VM | `./trackstar enable rosetta` |
| `auto-cleanup` | Once an hour, while no job runs: remove leftover job VMs and trim big logs; warn (and alert) when free disk space is low | `./trackstar enable auto-cleanup` (warning level: add a number of GiB, default 20) |

Alerts go out once per day per problem. The webhook URL is treated as a secret and never put on a command line.

### Changing any setting

```sh
./trackstar config                   # every setting, what it does, and what you changed
./trackstar config set POLL_SECONDS 60
./trackstar config reset POLL_SECONDS
```

A bad value is rejected before it is saved. The log also records the Mac's load, free memory and swap when each job starts and ends, so a slow or failing job can be compared with how busy the Mac was. Most settings apply within one poll. Settings that change the VM itself (`CPUS`, `MEMORY`, `DISK`, `PRELOAD_IMAGES`, `REGISTRY_MIRRORS`, `EXTRA_ALLOWED_CIDRS`) say so and apply on the next `./trackstar rebuild`.

### x86-64 programs on Apple Silicon

On an Apple Silicon Mac the job VM is Linux **arm64**. Most things work, but anything that ships only x86-64 binaries (for example Android build tools, some SDKs, `--platform linux/amd64` images) will fail. Switch Rosetta on and they run:

```sh
softwareupdate --install-rosetta --agree-to-license   # once, if Rosetta is not installed
./trackstar enable rosetta
./trackstar rebuild                                    # the VM itself changes
./trackstar doctor                                     # checks an x86-64 image really runs
```

- Off by default. On an Intel Mac it is not needed and is ignored.
- x86-64 code runs through translation, so it is slower than native arm64. Use native arm64 builds where they exist.
- Heavy builds (Android, Flutter) also want a bigger VM: `./trackstar config set MEMORY 16GiB` and `CPUS 6`, then `./trackstar rebuild`. Keep the build tool's own memory cap (for example Gradle's heap) well below the VM's memory.

## Resource limits

Limits are set at the VM boundary by the hypervisor (Apple's Virtualization.framework, through Lima). There are no cgroups on the Mac side and no `/dev/kvm` (that is Linux only).

- **CPUS**: how many virtual CPUs the VM has. It cannot use more than that.
- **MEMORY**: a hard cap on the VM's RAM.
- **DISK**: a hard cap on the VM's disk (sparse, so it only uses what is written).
- **MAX_JOB_MINUTES**: a watchdog stops a job that runs too long.
- The service runs at low priority (`Nice 10`, background), so the Mac's own work comes first.
- **load-guard** adds a check before each job: no job starts if the Mac is short of free memory.

## Speeding up builds

Each job gets a fresh VM, so there is no cache left over from the last job. That is the point, but it makes builds slower. What works today:

- `actions/cache` works as normal (it goes over the internet).
- Docker layers: `cache-from` and `cache-to` with `type=registry` in `docker/build-push-action`.
- `PRELOAD_IMAGES`: bake the images you use most into the base VM (`./trackstar config set PRELOAD_IMAGES "node:22 postgres:16"`, then `./trackstar rebuild`).
- `mirror`: point jobs at a registry mirror you already run. If it is on your network, also add its address to `EXTRA_ALLOWED_CIDRS`.
- `warm-spare`: saves the VM boot time.

Not built yet: a cache server run by Trackstar itself, and a cache that persists between jobs. Both weaken the one-job-one-VM rule, so they are planned carefully first: [docs/caching-plan.md](docs/caching-plan.md).

## Commands

| Command | What it does |
|---|---|
| `./trackstar setup` | First-time setup |
| `./trackstar config` | Show every setting in plain words. `config set KEY VALUE` changes one and applies it live |
| `./trackstar features` | List the optional extras. `enable NAME` / `disable NAME` switch them |
| `./trackstar jobs` | Recent jobs on this runner: result and how long they took |
| `./trackstar update` | `git pull` and restart the service on the new code |
| `./trackstar status` | Service state, running jobs, base VM age, token expiry, recent jobs |
| `./trackstar logs` | Show the log (`-f` to follow) |
| `./trackstar doctor` | Check everything, including a break-out test in a throwaway VM (`--quick` skips the VM test) |
| `./trackstar rebuild` | Rebuild the base VM now |
| `./trackstar cleanup` | Remove leftover job VMs (`--all` also removes running ones). The base VM is never removed |
| `./trackstar pause` | Stop taking new jobs (running jobs finish) |
| `./trackstar resume` | Take jobs again |
| `./trackstar token rotate` | Replace the stored token |
| `./trackstar uninstall` | Remove the service, VMs, keychain item, config and state |
| `./trackstar version` | Print the version |

`setup` options: `--scope repo|org`, `--target NAME`, `--poll-repos "owner/a owner/b"`, `--labels LABEL`, `--yes`, `--token-stdin`, `--no-service`, `--no-base`, `--i-understand-public-repos`.

## Config

File: `~/.config/trackstar/config`. One `KEY=value` per line. Run `./trackstar rebuild` after editing.

| Key | Default | Meaning |
|---|---|---|
| `SCOPE` | `repo` | `repo` or `org` |
| `TARGET` | | `owner/repo`, or the org name |
| `POLL_REPOS` | | Org scope only: repos to watch, as `owner/repo`, space separated, or `auto` for all |
| `LABELS` | `trackstar` | Your label. `self-hosted`, `linux` and `x64`/`arm64` are added for you |
| `CPUS` | `4` | CPUs per VM, or `auto` |
| `MEMORY` | `6GiB` | RAM per VM, or `auto` |
| `DISK` | `30GiB` | Disk per VM |
| `CONCURRENCY` | `1` | Jobs at the same time |
| `MAX_JOB_MINUTES` | `120` | A job is stopped after this long |
| `REBUILD_DAYS` | `7` | Rebuild the base VM when it is this old |
| `POLL_SECONDS` | `30` | How often to check the queue (minimum 5) |
| `EXTRA_ALLOWED_CIDRS` | empty | IPv4 ranges jobs may reach, for example `192.168.1.50/32` |
| `PRELOAD_IMAGES` | empty | Images to pre-pull into the base VM, for example `postgres:16` |
| `MIN_FREE_MEMORY_MB` | `0` | Hold jobs below this much free memory (0 = off). See `load-guard` |
| `MAX_HOST_LOAD` | `0` | Hold jobs above this load average (0 = off) |
| `NOTIFY_URL` | empty | `https` webhook for alerts |
| `WARM_SPARE` | `0` | `1` keeps one booted VM ready |
| `REGISTRY_MIRRORS` | empty | `https` registry mirrors for job Docker, space separated |
| `ROSETTA` | `0` | `1` runs x86-64 programs and images in the VM (Apple Silicon only) |

## How it stays secure

On by default. You do not set anything.

- **One VM per job.** A copy of a base VM, deleted when the job ends.
- **Nothing from your Mac is shared.** No folders are mounted. Setup fails if your home folder is visible in the VM.
- **No privileges.** Jobs run as a normal user with no `sudo` and no `docker` group. Docker is rootless.
- **Network guard.** A kernel rule blocks jobs from your Mac, your LAN, your tailnet and IPv6. The internet still works.
- **One-job registration.** Nothing stays registered with GitHub.
- **Time limit.** A job is stopped after `MAX_JOB_MINUTES`.
- **Token safety.** The token never enters a VM.

What it does not stop: a job using your internet connection and CPU, or a bug in Apple's virtualization or Lima. Full details are in [SECURITY.md](SECURITY.md).

Run `./trackstar doctor` to prove it on your own machine.

## Public repositories

A self-hosted runner on a public repo lets anyone who opens a pull request run code on your Mac.

- `setup` **refuses** a public repo unless you pass `--i-understand-public-repos`.
- If you do, also set: Settings, Actions, General, Fork pull request workflows, **Require approval for all outside collaborators**. Trackstar checks this where GitHub's API allows.
- Prefer private repos.

## Keep the Mac awake

Jobs only start while the Mac is awake. On power, run:

```sh
sudo pmset -c sleep 0
```

After a reboot or wake, the service restarts by itself and removes any leftover VMs.

## Troubleshooting

| Problem | Fix |
|---|---|
| Nothing starts | Run `./trackstar status`. Check it is not paused, the token is valid, and `runs-on` includes your label |
| "GitHub rejected the token" in the log | The token expired or was revoked. Run `./trackstar token rotate` |
| Testcontainers: "Could not find a working container runtime strategy" | Do not override `DOCKER_HOST` in the workflow. Trackstar already points it at the rootless socket |
| DNS fails inside a container | Keep `192.168.5.2` and `192.168.5.3` reachable. Do not remove the DNS exception |
| A job cannot reach something on your LAN | That is the guard working. Add the address to `EXTRA_ALLOWED_CIDRS`, then `./trackstar rebuild` |
| Homebrew has no Lima for your Mac | Setup installs Lima from its release archive instead |
| Log shows "Operation not permitted" | macOS blocks background services from `~/Documents`, `~/Desktop` and `~/Downloads`. Update Trackstar, then run `./trackstar setup --yes --no-base`: the service now runs from a private copy in `~/.local/share/trackstar/app`. After any `git pull`, run it again to refresh the copy |
| Jobs are slow, or tests time out | The Mac is probably short of RAM or CPU. Each job start and end in `./trackstar logs` shows `load`, `free` memory and `swap used`. High swap means the VM is being paged. Free memory, lower `MEMORY`, close heavy apps, or run `./trackstar enable load-guard` |
| `./trackstar jobs` is slow | Update (`./trackstar update`). It now reads in parallel and takes a few seconds |
| Out of disk | Each VM can use up to `DISK`. Lower it, or free space, then `./trackstar rebuild` |

## Speed

Measured on an Intel Mac with Lima 2.3.

- A clone boots in about 14 seconds.
- A cached container starts in under 1 second.
- The first base VM build takes about 3 to 4 minutes.
- Billed GitHub minutes: 0.

## Status

- Linux hosts are not supported yet.
- Tested on real jobs: Trackstar has run live GitHub jobs (repository and organisation scope) on an Intel Mac and on an Apple Silicon Mac, backed by an offline test suite, shellcheck and CI.
- The Rosetta switch is new and has not yet been run end to end on the maintainer's own Apple Silicon machine.

## Roadmap

- Linux hosts (the VM layer is behind four functions: `vm_create_base`, `vm_clone`, `vm_run`, `vm_delete`)
- Caching: measure first, then a read-only image mirror, per-repo profiles and an opt-in trust-tiered cache. See [docs/caching-plan.md](docs/caching-plan.md)
- Different labels and sizes per repo
- A Homebrew tap

## License

MIT. See [LICENSE](LICENSE). What changed: [CHANGELOG.md](CHANGELOG.md). Contributing: [CONTRIBUTING.md](CONTRIBUTING.md).
