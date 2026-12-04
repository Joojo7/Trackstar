# Security

Trackstar runs other people's code (your workflows, and on a public repo, anyone's pull requests) on a machine
you own. This document says what it defends against and what it does not.

## Threat model

The attacker is **a workflow job**: code that runs as part of your CI, written by you, a contributor or a
compromised dependency. Assume it is hostile.

### What Trackstar protects against

| A job tries to... | What stops it |
|---|---|
| read your files, keys or browser data on the Mac | The VM has **no mounts**. `setup` and every rebuild refuse to finish if the Mac's home folder is visible inside |
| get root in the VM | The job user has **no sudo** and is **not in the docker group**. Docker is a **rootless** daemon owned by that user, so containers it starts cannot become root either |
| lift the firewall | The network guard is a kernel rule keyed on the job user's UID. Only root can change it, and the job has no way to become root. `doctor` tries `nft flush ruleset` as the job user and expects it to fail |
| reach the Mac's local services | Lima's host gateway forwards to the Mac's own localhost. The guard rejects `192.168.0.0/16` (which contains the gateway) for the job user, including from containers in bridge, host and `--privileged` mode |
| reach your LAN, VPN or tailnet | The guard rejects `10/8`, `172.16/12`, `192.168/16`, `100.64/10`, `169.254/16`, `127/8` (except the VM's own loopback) and all IPv6 |
| read another job's data | Each job gets its own copy-on-write clone, deleted when the job ends. Nothing is reused |
| steal the GitHub token | The token lives only in the login keychain. It is passed to `curl` on stdin, never in argv, environment or logs, and **never enters a VM**. The VM receives only a one-job runner config |
| stay registered after the job | Registration is just-in-time: one job, no stored registration |
| run forever | A watchdog stops the VM after `MAX_JOB_MINUTES` |
| run on a stale runner agent | The base VM is rebuilt every `REBUILD_DAYS` |

### What Trackstar does not protect against

- **Use of your internet connection and CPU.** A job can download and upload anything the internet allows, and use
  the VM's cores for its whole time limit. Mining, scanning and abuse of your IP address are not blocked.
- **A hypervisor escape.** If a job breaks out of Apple's Virtualization.framework or Lima, it reaches the Mac as the
  Lima process. Keep macOS and Lima updated.
- **Malicious workflow changes on a public repo.** Anyone can open a pull request. You must set GitHub's
  *Require approval for all outside collaborators*. `setup` refuses public targets without an explicit flag, and checks
  that setting where the API allows.
- **Secrets you give the workflow.** Anything in `secrets.*` or `GITHUB_TOKEN` is visible to the job by design.
- **A malicious `EXTRA_ALLOWED_CIDRS`.** Every range you add is reachable from jobs.
- **The guard's DNS exception.** DNS to Lima's resolvers (192.168.5.2 and .3, port 53) is allowed so names resolve.
- **A compromised token.** Use the shortest expiry and the narrowest scope; rotate with `trackstar token rotate`.

## Defaults that are on without any setting

An ephemeral VM per job; no mounts; no sudo; rootless Docker; the network guard; the keychain-only token;
just-in-time registration; the watchdog; the public-repository refusal.

## Reporting a vulnerability

Please report privately through GitHub's *Report a vulnerability* button on the repository's Security tab, not in a
public issue. Include how to reproduce it. Expect an acknowledgement within a few days.

## Verifying your own install

`trackstar doctor` runs the break-out tests from inside a throwaway clone and prints PASS or FAIL for each. Run it
after setup and after any change to `EXTRA_ALLOWED_CIDRS`.
