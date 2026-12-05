# Contributing

Thanks for helping. Trackstar is small on purpose: a bash CLI, one VM template and a test suite.

## Ground rules

- **bash 3.2.** macOS ships it. No associative arrays, no `mapfile`, no `${var,,}`, no `wait -n`.
- **shellcheck-clean.** `shellcheck -x trackstar lib/*.sh` must print nothing.
- **Tests for behaviour.** Add a bats test with every change. The suite must pass without a network, a token or a VM.
- **The token is sacred.** It may only travel to `curl` on stdin or through `security -i`. Never in argv, environment,
  files or logs. A test enforces this.
- **Security is the default.** A change that weakens isolation needs a very good reason, an update to
  `SECURITY.md`, and a matching check in `trackstar doctor`.
- **Vendor seams.** Everything Lima-specific lives in `lib/vm.sh`; everything GitHub-specific in `lib/github.sh`.
  Keep it that way so a Linux backend can slot in.

## Layout

```
trackstar            entry point and command dispatch
lib/common.sh        paths, logging, prompts, architecture
lib/ui.sh            colour and the banner (colour only on a terminal, never with NO_COLOR)
lib/config.sh        config parsing and validation (parsed, never sourced)
lib/github.sh        API calls, token handling, JIT endpoints, queue polling
lib/guard.sh         the network guard (nft ruleset generation)
lib/safety.sh        public-repository checks
lib/vm.sh            Lima: render, build base, clone, run, delete
lib/install-lima.sh  checksum-verified Lima install
lib/service.sh       launchd agent
lib/supervisor.sh    the polling loop, concurrency, watchdog, log rotation
lib/doctor.sh        checks and the break-out test
lib/commands.sh      user-facing commands
templates/           the Lima template, rendered from your config
test/                bats tests
docs/                static GitHub Pages website and shared brand assets
tools/build-brand.py regenerate the README banner from the bundled fonts
```

## Running the checks

```sh
brew install shellcheck bats-core
shellcheck -x trackstar lib/*.sh
bats test
```

`trackstar doctor` and a real `trackstar setup` need a Mac, Lima and (for setup) a token. Please run them against a
private test repository, never against a public one.

## Pull requests

Keep them small and describe the behaviour change. CI runs shellcheck and the tests on GitHub-hosted runners only.
This repository never uses a self-hosted runner for its own CI: it is public, and that would be the exact risk the
project warns about.

## Website and brand

The website in `docs/` is plain HTML, CSS and a small copy-button script. Preview it with
`python3 -m http.server 8000 --directory docs`, then open `http://localhost:8000`.
The Pages workflow publishes `docs/` when those files change on `master`.

The ring logo is `docs/assets/trackstar-mark.svg`. The README banner uses outlined lettering
so GitHub renders Syne and Instrument Serif without relying on installed fonts.
To regenerate it, install `fonttools` and `brotli` in a Python virtual environment, then run
`python tools/build-brand.py`. The bundled website fonts include their SIL Open Font Licenses
in `docs/assets/fonts/`. No build or package installation is needed to serve the site.

Feature illustrations live in `docs/assets/features/`. Regenerate them with
`python3 tools/build-feature-marks.py` (standard library only). Keep the three-color
palette, rounded strokes and layered shapes consistent with the Trackstar logo.
The feature category controls progressively enhance the page; without JavaScript,
all feature groups remain visible.
