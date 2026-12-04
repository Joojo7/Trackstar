# Trackstar

**Turn a spare Mac into a secure, disposable, self-hosted GitHub Actions runner. Two commands.**

```sh
git clone https://github.com/Joojo7/Trackstar && cd Trackstar
./trackstar setup        # 3-4 questions, token into the keychain, builds the VM, starts the service
```

Then, in a workflow:

```yaml
jobs:
  test:
    runs-on: [self-hosted, trackstar]
```

That is the whole setup. Every job runs in a **fresh virtual machine that is deleted afterwards**, so a job can
never see your files, your keys, your network or the next job.

## Why

- **Billed minutes.** GitHub-hosted runners charge per minute. A spare Mac you already own does not.
- **A VM per job, not a container.** Containers share the host kernel. A VM does not, so a job that breaks out of
  its container still lands in a throwaway machine with nothing in it.
- **Security is the default, not a checklist.** No mounts, no sudo, no Docker group, a kernel-level network guard,
  one-job registration and a token that only ever lives in the macOS keychain.

## What you get

| | |
|---|---|
| **Isolation** | A copy-on-write clone of a base VM per job (Apple's Virtualization.framework through [Lima](https://lima-vm.io)), deleted when the job ends |
| **No host access** | Nothing from the Mac is mounted into the VM. `setup` refuses to build a base that can see your home folder |
| **No privilege** | Jobs run as an unprivileged user: no `sudo`, not in the `docker` group, with their own *rootless* Docker. Testcontainers, `docker compose` and service containers all work |
| **Network guard** | A kernel firewall rule rejects every packet from the job user to your Mac, your LAN, your tailnet and IPv6. The internet still works |
| **JIT registration** | Each job gets a one-job runner config. Nothing stays registered, and there is no long-lived runner token |
| **Watchdog** | A job is killed after `MAX_JOB_MINUTES` (default 120) |
| **Fresh base** | The base VM is rebuilt every 7 days so the runner agent stays current |
| **Concurrency** | `CONCURRENCY=N` runs N jobs at once, each in its own clone |
| **Intel and Apple Silicon** | The VM matches your processor |

## Quick start (60 seconds, plus the first VM build)

1. A Mac with macOS 13 or later, `curl` and `jq` (`brew install jq`), and about 40 GB free.
2. `./trackstar setup`. It asks:
   - repository or organisation, and its name;
   - the label your workflows will use (default `trackstar`);
   - for the token, it prints the exact permissions, with a link, then reads the token through a hidden prompt
     straight into the keychain. The token is validated with one API call and is never printed, logged or put in a
     process list.
3. Setup builds the base VM (about 4 minutes the first time), writes `~/.config/trackstar/config` and starts a
   launchd service.
4. Put `runs-on: [self-hosted, trackstar]` in a workflow. Done.

### Token permissions

A fine-grained personal access token, created at <https://github.com/settings/personal-access-tokens/new>:

| Scope | Permissions |
|---|---|
| **One repository** | Repository: *Administration* read and write (registers runners), *Actions* read-only (reads the queue) |
| **An organisation** | Organisation: *Self-hosted runners* read and write. Repository: *Actions* read-only on the repositories you watch |

Choose the shortest expiry you are happy with. `trackstar status` shows the expiry and the service logs a clear
message when GitHub rejects the token.

## Use it, with an escape hatch

If the Mac is off or busy, you want jobs to fall back to GitHub's runners. Use a repository variable:

```yaml
runs-on: ${{ fromJSON(vars.RUNS_ON || '"ubuntu-latest"') }}
```

- Set the variable `RUNS_ON` to `["self-hosted","linux","x64","trackstar"]` (use `arm64` on Apple Silicon) to run on
  the Mac.
- Delete the variable to run on GitHub's runners again.

## Commands

| Command | What it does |
|---|---|
| `trackstar setup` | Questions, token, base VM, service. Options: `--scope`, `--target`, `--poll-repos`, `--labels`, `--yes`, `--token-stdin`, `--no-service`, `--no-base` |
| `trackstar status` | Service state, running jobs, base age, token validity and expiry, recent jobs |
| `trackstar logs [-f]` | The service log (rotated automatically) |
| `trackstar doctor` | Every check, pass or fail, **including a break-out test in a throwaway VM** (`--quick` skips it) |
| `trackstar rebuild` | Rebuild the base VM now |
| `trackstar pause` / `resume` | Stop or start taking new jobs; running jobs finish |
| `trackstar token rotate` | Replace the stored token |
| `trackstar uninstall` | After confirmation, remove the service, VMs, keychain item, config and state |

## Configuration

`~/.config/trackstar/config`, plain `KEY=value` lines. It is parsed, never executed.

| Key | Default | Meaning |
|---|---|---|
| `SCOPE` | `repo` | `repo` or `org` |
| `TARGET` | | `owner/repo`, or the organisation name |
| `POLL_REPOS` | | org scope: repositories to watch, `owner/repo` separated by spaces |
| `LABELS` | `trackstar` | extra labels; `self-hosted`, `linux` and `x64`/`arm64` are always added. The last label is the one matched against the queue |
| `CPUS` / `MEMORY` / `DISK` | `4` / `6GiB` / `30GiB` | hard caps per VM, enforced by the hypervisor |
| `CONCURRENCY` | `1` | jobs at once |
| `MAX_JOB_MINUTES` | `120` | watchdog |
| `REBUILD_DAYS` | `7` | base VM age before an automatic rebuild |
| `POLL_SECONDS` | `30` | queue poll interval (minimum 5) |
| `EXTRA_ALLOWED_CIDRS` | empty | IPv4 CIDRs jobs may reach in addition to the internet |
| `PRELOAD_IMAGES` | empty | container images pulled into the base VM, e.g. `postgres:16` |

After editing, run `trackstar rebuild`.

## Public repositories: read this first

> **A self-hosted runner on a public repository lets anyone who can open a pull request run code on your machine.**

`setup` therefore **refuses a public target** unless you pass `--i-understand-public-repos`. With that flag it also
tells you to set *Settings, Actions, General, Fork pull request workflows from outside collaborators, Require
approval for all outside collaborators*, and checks that setting through the API where GitHub allows. The VM-per-job
design limits the damage; it is not a substitute for that setting. Prefer private repositories.

## Keeping the Mac awake

Jobs only start while the Mac is awake. On power, set it to never sleep:

```sh
sudo pmset -c sleep 0
```

`trackstar doctor` warns if it will sleep. After a sleep and wake, or a reboot, the service restarts itself,
sweeps away any VM left behind and carries on. A job that was running when the Mac slept is reported to GitHub
as failed and can be re-run.

## Cost and speed

Measured on a an Intel Mac with Lima 2.3 and `vz`:

| | |
|---|---|
| Clone cold boot | about 14 seconds |
| Cached container start | under 1 second |
| First base VM build | about 4 minutes |
| A unit-test job | about 7.5 minutes |
| An integration job (Postgres in Docker) | about 17 minutes |
| Billed GitHub minutes | 0 |
| Host responsiveness during jobs | a health check on a busy local service stayed under 21 ms |

## FAQ

**Does it work on Apple Silicon?** Yes. The VM architecture follows the host.

**Why not Docker or a container per job?** A container shares the Mac's kernel. A VM gives each job its own.

**Can a job reach my other machines?** No. `trackstar doctor` proves it from inside a throwaway VM.

**Can I use `docker compose` and Testcontainers?** Yes, through the job user's rootless Docker.

**Does the token ever leave the Mac?** It goes to `api.github.com` and nowhere else. It is never given to a VM.

**What if the token expires?** The service logs "GitHub rejected the token" and backs off. Run `trackstar token rotate`.

## Troubleshooting

- **"Could not find a working container runtime strategy".** Testcontainers could not find Docker's socket. Trackstar
  sets `DOCKER_HOST` and `TESTCONTAINERS_DOCKER_SOCKET_OVERRIDE` for the rootless daemon; if you override them in a
  workflow, point them at `/run/user/<uid>/docker.sock`.
- **Container DNS fails.** The guard allows DNS to Lima's resolvers (192.168.5.2 and .3). If you changed
  `EXTRA_ALLOWED_CIDRS`, keep those reachable.
- **Nothing starts.** Check `trackstar status` (paused? token valid?) and that the workflow's `runs-on` includes the
  label in `LABELS`.
- **No bottle for Lima on Homebrew.** Setup installs Lima from its signed release archive, with a checksum check.
- **Jobs can't reach a service on your LAN.** That is the guard working. Add its address to `EXTRA_ALLOWED_CIDRS`
  deliberately, then `trackstar rebuild`.

## Roadmap

- Linux hosts (the VM layer sits behind four functions: `vm_create_base`, `vm_clone`, `vm_run`, `vm_delete`)
- Org-wide queue discovery without listing repositories
- Per-repository labels and resource profiles
- Prebuilt toolchain layers in the base VM
- A Homebrew tap

See [SECURITY.md](SECURITY.md) for the threat model and [CONTRIBUTING.md](CONTRIBUTING.md) to help.

## License

MIT. See [LICENSE](LICENSE).
