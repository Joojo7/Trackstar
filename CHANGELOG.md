# Changelog

All notable changes to Trackstar. Format: [Keep a Changelog](https://keepachangelog.com), versions follow [SemVer](https://semver.org).

## [Unreleased]

### Changed
- README status now says Trackstar has run real GitHub jobs on Intel and Apple Silicon Macs (it previously said the live GitHub path was untested).

### Added
- `auto-cleanup` feature (`trackstar enable auto-cleanup [GIB]`, settings `AUTO_CLEANUP` and `MIN_FREE_DISK_GB`): about once an hour the service removes job VMs left behind by a crash or reboot (only while no job is running, and never the warm spare), trims every log file to its last 5 MB, and warns in the log and by alert when free disk space falls under the level (default 20 GiB, one alert a day). Off by default.
- Website: a features section in the site's own design (secure by default, easy to run, optional extras with their commands), a roadmap section, a Features link in the navigation and an updated project note. The old defaults section is folded into it.
- `rosetta` feature (`trackstar enable rosetta`, setting `ROSETTA`): on Apple Silicon, turns on Lima's Rosetta support with binfmt, so x86-64 programs and `linux/amd64` images run in the job VM. Off by default; ignored on Intel Macs; stops with the install command if Rosetta is missing. `doctor` checks that Rosetta is registered and that an x86-64 image runs. Based on feedback from a user running Flutter and Android builds on Apple Silicon.

## [0.2.1] - 2026-12-05

### Added
- The log now records the Mac's load, free memory and swap use when each job starts and finishes, so slow or failing jobs can be matched against how busy the Mac was.

### Changed
- Source files, tests and docs contain no personal paths, email addresses or machine details; a test enforces it.
- Docs describe hardware generically.

### Fixed
- `trackstar jobs` took about 24 s because it made one API call per run in a row. It now reads repositories and runs in parallel (about 2 s) and shows the latest 10 by default (maximum 30).

## [0.2.0] - 2026-12-05

### Added
- **Optional features**, all off by default, switched with `trackstar enable NAME` / `disable NAME` (list: `trackstar features`):
  - `load-guard`: holds jobs while the Mac is low on free memory or busy (`MIN_FREE_MEMORY_MB`, `MAX_HOST_LOAD`).
  - `auto-size`: `CPUS=auto` and `MEMORY=auto` size each job VM from the Mac's cores and RAM.
  - `warm-spare`: keeps one booted VM ready so jobs start about 14 s sooner (`WARM_SPARE`).
  - `alerts`: posts to a Slack, Discord or Teams webhook on token expiry (7 days), a rejected token, an unreadable queue, a failed rebuild or a failed clone (`NOTIFY_URL`). One alert per problem per day. The URL is passed to curl on stdin.
  - `auto-repos`: `POLL_REPOS=auto` serves every active repository of the organisation (up to 40, cached for 10 minutes).
  - `mirror`: `REGISTRY_MIRRORS` points the job Docker daemon at https registry mirrors.
- `trackstar config`: lists every setting in plain words and marks what you changed. `config get`, `config set` and `config reset` validate a value before saving it.
- `trackstar jobs [N]`: recent jobs that ran on this runner, with result and duration, from the GitHub API.
- `trackstar cleanup [--all]`: removes leftover job VMs. Running jobs and the base VM are kept unless `--all` is given (the base is never removed).
- `trackstar update`: `git pull` and restart the service on the new code.
- `doctor` now also checks git, docker buildx, docker compose, `ghcr.io` reachability and a real container pull, inside the throwaway VM.
- A bare `trackstar` shows the next step: setup if nothing is configured, status otherwise.
- ASCII banner and colour on a terminal (never with `NO_COLOR`, never in logs or pipes).
- Setup accepts a GitHub URL or a bare repository name, opens a pre-filled token form, ends with a quick check and the `runs-on` line to use, and keeps a fresh base VM instead of rebuilding it.
- A quiet base-VM build: one progress line, full output in `~/Library/Logs/trackstar/base-build.log`, shown only on failure.
- Track Club branding, a README banner and a GitHub Pages website (`docs/`, `.github/workflows/pages.yml`), added separately by the maintainer.
- `CHANGELOG.md` and `docs/caching-plan.md` (the plan for cache features).

### Changed
- The service runs from a private copy in `~/.local/share/trackstar/app`, refreshed by `update`. macOS blocks background services from reading `~/Documents`, `~/Desktop` and `~/Downloads`.
- The service re-reads its config on every poll, so `config set` applies without a restart. An invalid file is ignored and logged.
- `status` names current problems in plain words and drops a problem once a later "started" or "recovered" line exists. The service logs `job queue readable again`.
- `logs` collapses repeated lines (`line (x40)`) and shows the last 200 lines.
- `doctor` retries the queue check once, because a brand-new token can take a few seconds to work.
- `master` is now the default branch.

### Fixed
- Setup no longer exits when the repository is typed without its owner; it explains and asks again.
- Test helper `stub_cmd` resets bash's command cache, so a stub is never skipped in favour of the real command.

## [0.1.0] - 2026-12-04

### Added
- First release: a secure, disposable, self-hosted GitHub Actions runner for macOS, built on Lima.
- One fresh VM per job, deleted afterwards. No host mounts; setup refuses to finish if the home folder is visible in the VM.
- Jobs run as an unprivileged user with no sudo and no docker group. Docker is rootless.
- Network guard: a kernel rule keyed on the job user blocks the Mac, the LAN, the tailnet and IPv6, while the internet and DNS work.
- Just-in-time, one-job runner registration; the token stays in the login keychain and never enters a VM.
- Repository and organisation scope, a time limit per job, automatic base rebuilds, orphan cleanup and a launchd service.
- `setup`, `status`, `logs`, `doctor` (with a break-out test), `rebuild`, `pause`, `resume`, `token rotate`, `uninstall`.
- Refuses public repositories unless explicitly allowed.
- 57 offline tests, shellcheck clean, CI on GitHub-hosted runners only.
