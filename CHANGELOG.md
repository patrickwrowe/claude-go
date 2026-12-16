# Changelog

Every release of claude-go, newest first, in the form of
[Keep a Changelog 1.1](https://keepachangelog.com/en/1.1.0/).

The one version is the `VERSION` file. Both plugin manifests repeat it, and `test/release.sh`
holds them and this file's newest release equal. The proxy sends it to Go as its User-Agent
through the generated `config/litellm.yaml`, which `test/catalog.sh` holds up to date.
A release needs a person: on the commit on `main` that bumps it, `gh workflow run ci.yml --ref main`
starts CI by hand, and when that run passes, `.github/workflows/release.yml` tags the commit
`v<version>` and publishes that version's section below as the release notes.

## [Unreleased]

## [0.2.0] - 2026-12-16

The first tagged release. 0.1.0 was the untagged state of `main` up to 2026-11-01.

After updating from 0.1.0 with `claude-go-ctl update`, run `claude-go-ctl restart`: 0.1.0's
`update` restarts the proxy with the old upstream.

### Changed

- The upstream is `https://opencode.ai/inference/go`, the base URL Go documents. The proxy sends
  Messages requests to `/anthropic/v1` and Chat Completions and Responses requests to
  `/openai/v1`. An `OPENCODE_GO_BASE` set by hand to the old `https://opencode.ai/zen/go` no
  longer works: delete the line from `~/.config/claude-go/env`.
- The catalog holds the 30 text models Go serves on 2026-12-16. 18 retired models are gone,
  among them `kimi-k2.7-code`, which was the default `opus` tier and failed on first use.
- The default `opus` tier is `kimi-k3.1-pro`.
- `claude-go-ctl sync-models` prints the catalog line for each model Go has added, with the
  protocol and the privacy setting taken from Go's model list. It exits 1 only when the catalog
  is wrong: a model Go no longer offers, a changed protocol, or an enabled model Go now marks as
  training on requests or free tier. A model Go has added alone exits 0. It no longer sends the
  Go key, and runs without an env file: the model list is public. The weekly CI run calls it.
- `claude-go-ctl test` with no models tests the models your tiers use, each once.
- `claude-go-ctl env` prints the settings the env file sets, indented or after `export` too,
  then the upstream and port in use, where it used to print the template's comment lines too.
  It prints no line that names a key.
- `claude-go-ctl update` regenerates the config and restarts the proxy with the code it pulled,
  not with the code that was running.
- The commit and pull request attribution no longer says "not a Claude model": Go serves
  Claude models too.
- `claude-go-ctl doctor` checks that `config/litellm.yaml` is what the catalog generates, where
  it compared the files' times and kept asking for a `regen` that changed nothing.
- `install.sh` ends by saying when doctor found problems, instead of "Done", and when its bin
  directory is not on PATH it gives the `export PATH=...` line as the first step.
- `scripts/gen-config.sh` leaves `config/litellm.yaml` untouched when its content would not
  change, so re-running `install.sh` no longer makes a running proxy look stale.
- The mandatory skill tells the model to report a sandbox-like error with its exact text,
  where it used to say that such an error is always the sandbox.

### Added

- `claude-go-ctl doctor` fails when a tier names a model Go no longer offers, and on Linux when
  bubblewrap cannot build a sandbox (Ubuntu 23.10 and later restrict it through AppArmor), so
  that Claude Code would run Bash unsandboxed. It names both remedies.
- A proxy started by another claude-go version counts as stale: `claude-go` says to restart it.
- `claude-go` refuses `--permission-mode auto`, as it refuses bypass mode, and a `--model` that
  is not an enabled catalog model or an alias the tiers resolve (`opus`, `sonnet`, `haiku`,
  `opusplan`, `default`). It refuses a bad tier or `--model` before it starts the proxy.
- `uninstall.sh --help`, and an error for an unknown argument.
- `test/release.sh` checks that every model named in an example is enabled in the catalog, that
  every test script is in a tier of `test/tiers` that `test/all.sh` runs, and that every helper
  listed there is sourced by a test.
- `pixi.toml` and `pixi.lock` for the tools the checks use, `test/all.sh` to run the tests by
  tier, and `test/release.sh`.
- CI on Ubuntu 24.04 and macOS 15 for every pull request and push to `main`, a weekly run
  against the newest Claude Code and Go's live model list, and a release workflow that tags a
  version when a person starts CI on `main` by hand.
- `pixi run lint` fails on a GNU-only `\|` or `\+` in a grep or sed pattern.

### Fixed

- The quick start cloned from a placeholder URL.
- `test/excluded.sh` passed two of its checks when the probe command never ran.
- `test/skill.sh` checked the skill's title where it claimed to check its whole text.
- The tests that run Claude Code failed falsely when started inside a Claude Code session.
  They now refuse to start there and say why.
- `claude-go-ctl doctor` stopped without a summary when uv was not on PATH. It and
  `uninstall.sh` now also look for uv in `~/.local/bin`, where uv's installer puts it.
- `uninstall.sh` treated any argument, `--help` included, as a plain uninstall. It left LiteLLM
  installed without a word when it could not find uv or `uv tool uninstall` failed, and with
  `--purge` then deleted the record that claude-go had installed it. It now says so, exits
  non-zero and keeps that record, with or without `--purge`. A plain uninstall kept that record
  after removing LiteLLM, so a later uninstall removed a LiteLLM the user had installed since.
- `claude-go-ctl stop` refused to run with a config the other commands refuse, such as the old
  base URL, so `uninstall.sh` removed LiteLLM under a running proxy. `stop`, `logs`, `env` and
  `sync-models` now read the config without those checks, and `uninstall.sh` stops, removing
  nothing, when the proxy is still running. `stop` no longer forgets a running proxy whose port
  the env file no longer names: it fails and says how to stop it.
- `install.sh` and `claude-go-ctl test` used `\+` and `\|` in basic regular expressions, which
  BSD grep on macOS need not accept.
- The offline test set the upstream bases itself, so it tested the old paths. It now gets
  them from the same code as the proxy, and the mock Go answers only Go's own paths.
- On macOS, the tests that run Claude Code could not find `timeout`.
