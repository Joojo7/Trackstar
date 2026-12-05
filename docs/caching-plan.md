# Caching plan

Status: **plan, nothing here is built yet.** Today every job gets a fresh VM, so nothing is cached between jobs.
That is the security model, and it is also the main reason builds are slower than on a warm machine.

## The rule that decides everything

> A job must never be able to leave something behind that a **more trusted** job later uses.

A pull request from a fork must not be able to poison what a `main` build pulls. Every design below is judged
against that sentence first and speed second.

## What is slow today

| Cost | Typical size | Cached today? |
|---|---|---|
| Boot a clone | about 14 s | No (`warm-spare` hides it) |
| Pull base images (node, postgres, ...) | 100 MB to 1 GB each, every job | Only what `PRELOAD_IMAGES` baked in |
| Build Docker layers | minutes | No |
| Download dependencies (npm, pip, Maven, Go) | 10 s to minutes | Only via `actions/cache` over the internet |

## Step 0: measure first (build this before any cache)

We should not guess what to cache. Add per-job numbers to the log and to `trackstar jobs`:

- bytes pulled by the rootless Docker daemon (before and after, `docker system df` and daemon events)
- seconds spent in image pulls, and in the VM boot
- the 10 images pulled most often, across the last N jobs (`trackstar cache report`)

Output: a ranked list, for example "`node:22` pulled 41 times, 310 MB each: caching saves about 12 GB and 4 minutes a day."
Everything after this is decided by that list. **Effort: small. Risk: none.**

## Option A: a read-only pull-through registry mirror

A registry in proxy mode (the `registry:2` image, `proxy.remoteurl`) that sits next to Trackstar and fetches images
from Docker Hub once. Job VMs point their Docker daemon at it (`REGISTRY_MIRRORS`, already built).

- **Why it is safe:** a proxy-mode registry rejects pushes from clients, and content is stored by digest, so a job
  cannot change what another job gets. The one thing a job could do is fill the cache with images it pulled itself,
  which are just upstream images.
- **Where it runs:** a dedicated small Lima VM (`trackstar-cache`: 1 CPU, 1 GiB, a disk quota), not on the Mac itself,
  so nothing new listens on the host.
- **Networking (the hard part):** the guard blocks `192.168.0.0/16`, which includes the other VM and the Mac. We need one
  exception for exactly one IP and port (the cache), and a `doctor` test that proves the job user still cannot reach
  anything else in that range. Lima's `vzNAT` VM-to-VM routing must be tested live before we rely on it.
- **Limits:** only helps pulls. Tags can be stale (set the proxy TTL). Docker Hub only unless we add one proxy per
  upstream (ghcr.io, quay.io), because a registry proxy fronts one upstream.
- **New settings:** `CACHE_MIRROR=on|off`, `CACHE_DISK_GB`, `CACHE_UPSTREAMS`. Feature name: `trackstar enable image-cache`.
- **Effort: medium. Risk: low once the guard exception is proven.**

## Option B: build-layer cache through the registry (works today, make it easy)

`docker buildx build --cache-from type=registry,... --cache-to type=registry,...` stores layers in a registry the
workflow already has access to (usually `ghcr.io`). It needs no change to Trackstar and keeps isolation, because the
trust boundary is the registry's own permissions.

What Trackstar can add:

- a documented, copy-paste workflow snippet in the README, per language
- a `doctor` check that a registry cache can be written and read from a job VM
- a `trackstar cache report` line saying which repos rebuild unchanged layers

**Effort: small. Risk: none.**

## Option C: a persistent cache disk (npm, pip, Maven, Go modules, Docker layers)

A disk image that survives between jobs and is attached to the next job VM. This is the fastest option and the
dangerous one: whatever one job writes, the next job reads.

Only acceptable with **trust tiers**:

| Job trust | Cache access |
|---|---|
| Default-branch and tag builds (trusted) | read and write its own cache |
| Pull requests from the same repo | read a **copy** of the trusted cache; writes are thrown away |
| Pull requests from forks | no cache, or a separate empty one |

- Needs the supervisor to know the job's trust level **before** it picks a VM. A one-job runner is minted before
  GitHub assigns the job, so the supervisor must read `head_branch`, `event` and `head_repository` from the queued
  run and mint a runner **per job**, which today it does not. That change is the real cost.
- Keyed by repository (never shared between repositories), with a size quota, an age limit and a `trackstar cache clear`.
- Integrity: refuse to use a cache disk whose checksum manifest does not match what the last trusted job wrote.
- **Effort: large. Risk: medium. Ship only if step 0 shows the gain is worth it, and keep it opt-in.**

## Option D: profiles with their own preloaded base (the roadmap item "per-repo sizes and labels")

One base VM per profile (for example `node`, `jvm`, `heavy`), each with its own `PRELOAD_IMAGES`, CPU and memory, and
its own runner label (`trackstar-node`). The supervisor clones the profile that the job's label asks for.

- Safe: it is still one fresh VM per job.
- Cost: disk (one base per profile, about 5 to 8 GB each) and rebuild time.
- **Effort: medium. Risk: low.** Gives the best speed-up for the lowest risk after Option A.

## Recommended order

| Phase | Build | Why now |
|---|---|---|
| 0 | `cache report` and per-job pull metrics | Decide with data |
| 1 | Option B: docs, snippets and a `doctor` check | Zero risk, immediate win |
| 2 | Option A: read-only image mirror, plus its guard test | Biggest safe pull-time win |
| 3 | Option D: profiles | Per-repo images and sizes |
| 4 | Option C: trust-tiered cache disk | Only if phases 0 to 3 are not enough |

Each phase ships on its own, behind a feature switch that is off by default, with a `doctor` check and a
`SECURITY.md` entry.

## Tests we need before shipping any of it

- offline (bats): config validation, the guard rules rendered with the cache exception, the supervisor choosing the
  right profile or trust tier, quota and eviction logic
- live, in an idle gap: the job user can reach the cache and nothing else in `192.168.0.0/16`; a job cannot push to
  the mirror; a fork-PR job cannot change what a later `main` job reads; the Mac stays healthy during a cold fill
- a rollback test: `trackstar disable image-cache` removes the exception and the cache VM

## Open questions for the owner

1. Which repositories have the slowest builds, and what dominates them: image pulls, layer builds or dependency installs?
2. How much disk may caching use on the host? (Each base VM is about 5 to 8 GB.)
3. Is Docker Hub the main source, or also ghcr.io and a private registry?
4. Is a fork-PR trust tier needed at all? (If every repo is private and only trusted people can open PRs, Option C
   gets much simpler.)
5. Would one label per profile (`trackstar-node`) be acceptable in the workflows?
