# Changelog

Every release of claude-go, newest first, in the form of
[Keep a Changelog 1.1](https://keepachangelog.com/en/1.1.0/).

The one version is the `VERSION` file. Both plugin manifests repeat it, and `test/release.sh`
holds them and this file's newest release equal. The proxy sends it to Go as its User-Agent
through the generated `config/litellm.yaml`, which `test/catalog.sh` holds up to date.
When CI passes on `main` at a commit that bumps it, `.github/workflows/release.yml` tags the
commit `v<version>` and publishes that version's section below as the release notes.

## [Unreleased]

## [0.2.0] - 2026-12-16

The first tagged release. 0.1.0 was the untagged state of `main` up to 2026-11-01.

### Changed

- The upstream is `https://opencode.ai/inference/go`, the base URL Go documents. The proxy sends
  Messages requests to `/anthropic/v1` and Chat Completions and Responses requests to
  `/openai/v1`. An `OPENCODE_GO_BASE` set by hand to the old `https://opencode.ai/zen/go` no
  longer works: delete the line from `~/.config/claude-go/env`.
- The catalog holds the 30 text models Go serves on 2026-12-16. 18 retired models are gone,
  among them `kimi-k2.7-code`, which was the default `opus` tier and failed on first use.
- The default `opus` tier is `kimi-k3.1-pro`.
- `claude-go-ctl sync-models` prints the catalog line for each model Go has added, with the
  protocol and the privacy setting taken from Go's model list, and exits 1 when the catalog
  differs. It no longer sends the Go key, and runs without an env file: the model list is
  public. The weekly CI run calls it.
- `claude-go-ctl test` with no models tests the first enabled catalog model of each protocol.
- `claude-go-ctl env` prints the settings the env file sets, then the upstream and port in use,
  where it used to print the template's comment lines too.
- `install.sh` ends by saying when doctor found problems, instead of "Done", and when its bin
  directory is not on PATH it gives the `export PATH=...` line as the first step.
- `scripts/gen-config.sh` leaves `config/litellm.yaml` untouched when its content would not
  change, so re-running `install.sh` no longer makes a running proxy look stale.
- The mandatory skill tells the model to report a sandbox-like error with its exact text,
  where it used to say that such an error is always the sandbox.

### Added

- `claude-go-ctl doctor` fails when a tier names a model Go no longer offers.
- `claude-go` refuses `--permission-mode auto`, as it refuses bypass mode, and a `--model` that
  is not an enabled catalog model.
- `uninstall.sh --help`, and an error for an unknown argument.
- `test/release.sh` checks that every model named in an example is enabled in the catalog, and
  that every test script is in a tier of `test/tiers`, which `test/all.sh` reads.
- `pixi.toml` and `pixi.lock` for the tools the checks use, `test/all.sh` to run the tests by
  tier, and `test/release.sh`.
- CI on Ubuntu 24.04 and macOS 15 for every pull request and push to `main`, a weekly run
  against the newest Claude Code and Go's live model list, and a release workflow.

### Fixed

- The quick start cloned from a placeholder URL.
- `test/excluded.sh` passed two of its checks when the probe command never ran.
- `test/skill.sh` checked the skill's title where it claimed to check its whole text.
- The tests that run Claude Code failed falsely when started inside a Claude Code session.
  They now refuse to start there and say why.
- `claude-go-ctl doctor` stopped without a summary when uv was not on PATH. It and
  `uninstall.sh` now also look for uv in `~/.local/bin`, where uv's installer puts it.
- `uninstall.sh` treated any argument, `--help` included, as a plain uninstall. It left LiteLLM
  installed without a word when it could not find uv, and with `--purge` then deleted the
  record that claude-go had installed it; it now says so and, with `--purge`, exits non-zero.
  A plain uninstall kept that record, so a later uninstall removed a LiteLLM the user had
  installed since.
- `claude-go-ctl stop` refused to run with a config the other commands refuse, such as the old
  base URL, so `uninstall.sh` removed LiteLLM under a running proxy. `stop`, `logs`, `env` and
  `sync-models` now read the config without those checks, and `uninstall.sh` stops, removing
  nothing, when the proxy is still running.
- The offline test set the upstream bases itself, so it tested the old paths. It now gets
  them from the same code as the proxy, and the mock Go answers only Go's own paths.
- On macOS, the tests that run Claude Code could not find `timeout`.
