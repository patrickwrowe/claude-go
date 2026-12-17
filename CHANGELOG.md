# Changelog

Every release of claude-go, newest first, in the form of
[Keep a Changelog 1.1](https://keepachangelog.com/en/1.1.0/).

The one version is the `VERSION` file. Both plugin manifests repeat it, and `test/release.sh`
holds them and this file's newest release equal.
A release needs a person: on the commit on `main` that bumps it, `gh workflow run ci.yml --ref main`
starts CI by hand, and when that run passes, `.github/workflows/release.yml` tags the commit
`v<version>` and publishes that version's section below as the release notes.

## [Unreleased]

## [0.2.0] - 2026-12-16

The first tagged release. 0.1.0 was the untagged state of `main` up to 2026-11-01. This
section lists what changed between the two.

Upgrading from 0.1.0: stop the proxy with 0.1.0's `claude-go-ctl stop`, then `git pull --ff-only`
in your clone (0.1.0's `claude-go-ctl update` expects the LiteLLM files the pull deletes), then
`claude-go-ctl doctor`. Doctor warns about the files the proxy left in
`~/.local/state/claude-go`. `uv tool uninstall litellm` removes the old LiteLLM.

### Changed

- Claude Code talks to Go's Anthropic Messages endpoint, `$OPENCODE_GO_BASE/anthropic`, with
  no local proxy in between. Go translates for a model that speaks another API.
- The Go key reaches Claude Code through its `apiKeyHelper` setting: `lib/go-key.sh`, a POSIX
  sh script, reads it from `~/.config/claude-go/env` and prints it, without a trailing carriage
  return. The key is not in the environment of Claude Code or of the commands a session runs.
  It is read only from the env file: an `OPENCODE_GO_API_KEY` exported in your shell is
  ignored. An inherited `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN` or
  `CLAUDE_CODE_OAUTH_TOKEN` is unset, so it is never sent to Go, and the sandbox denies
  `CLAUDE_CODE_OAUTH_TOKEN` to commands.
- The env file's variables reach Claude Code only as the settings `claude-go` makes of them.
  Any other variable set there, exported or not, stays out of Claude Code's environment and
  out of the commands a session runs.
- The upstream is `https://opencode.ai/inference/go`, the base URL Go documents. An
  `OPENCODE_GO_BASE` set to the old `https://opencode.ai/zen/go` is refused: delete the line
  from `~/.config/claude-go/env`.
- Models are checked against a table built from Go's live, public model list
  (`~/.local/state/claude-go/models.tsv`), not a catalog committed in the repo. `claude-go`
  refreshes it when a model is missing from it or the table is more than a day old, and
  `claude-go-ctl models` and `doctor` refresh it every time. A failed refresh keeps the old
  table and says so. A model Go marks as training on requests, or as free tier, or whose
  entry does not say whether it trains on requests, is disabled and cannot be enabled. A
  model whose id is not made of `A-Za-z0-9._:/@+-` is left out of the table.
- The default tiers are `glm-5.3` for the default model and `opus`, `kimi-k3.1-pro` for
  `sonnet` and `hy4-flash` for `haiku`. 0.1.0's `opus` tier, `kimi-k2.7-code`, has been
  retired by Go.
- `claude-go-ctl test` sends its requests straight to Go. With no models it tests the models
  your tiers use, each once, and it reports `OK` only when Go answers with the model asked for.
  It refuses a model the table disables or does not list, with the launcher's reason, and
  sends no request for it. A `FAIL` line carries Go's error text.
- `claude-go-ctl models` needs no env file and no key, and marks disabled models `[disabled]`.
- `claude-go-ctl env` prints the settings the env file sets, indented or after `export` too,
  then the upstream, where it used to print the template's comment lines too. It prints no
  line that names a key.
- `claude-go-ctl update` runs `git pull --ff-only`, then the pulled `claude-go-ctl doctor`.
- `claude-go-ctl doctor` checks `python3`, sends the key to Go's model list to check it,
  refreshes the model table and checks every tier against it. An empty key and the old base
  URL are failed checks, and doctor still prints its summary.
- `install.sh` needs `python3` and Claude Code, and stops without them. It no longer installs
  uv or LiteLLM. It ends by saying when doctor found problems, instead of "Done", and when its
  bin directory is not on PATH it gives the `export PATH=...` line as the first step.
- `uninstall.sh --purge` deletes the model table's directory, `~/.local/state/claude-go`, along
  with the config and Claude Code dirs.
- The destructive-command guard runs with `python3` only. Without it, every Bash command goes
  to a person.
- The commit and pull request attribution no longer says "not a Claude model": Go serves
  Claude models too.
- The mandatory skill tells the model to report a sandbox-like error with its exact text,
  where it used to say that such an error is always the sandbox.

### Added

- `claude-go` refuses `--permission-mode auto`, as it refuses bypass mode, and a `--model` that
  is not an enabled model or an alias the tiers resolve (`opus`, `sonnet`, `haiku`, `opusplan`,
  `default`). It refuses `--model best` and `--model fable`, which the tiers do not map.
- `claude-go` refuses a clone, env file or Claude Code config dir whose path contains `"`, `\`,
  `|`, `&` or `'`, which would break the settings it passes to Claude Code.
- `claude-go-ctl doctor` fails on Linux when bubblewrap cannot build a sandbox (Ubuntu 23.10 and
  later restrict it through AppArmor), so that Claude Code would run Bash unsandboxed. It names
  both remedies. It warns about files left by 0.1.0's LiteLLM proxy, and `uninstall.sh` gives
  the same warning before it removes anything.
- `uninstall.sh --help`, and an error for an unknown argument.
- `pixi.toml` and `pixi.lock` for the tools the checks use, `test/all.sh` to run the tests by
  tier (`hermetic` and `claude`), and `test/release.sh`, which holds the version, the default
  tiers and the models the examples name equal to their sources, and checks that every test
  is in a tier.
- CI on Ubuntu 24.04 and macOS 15 for every pull request and push to `main`, and a release
  workflow that tags a version when a person starts CI on `main` by hand.
- `pixi run lint` fails on a GNU-only `\|` or `\+` in a grep or sed pattern.
- The MIT licence (`LICENSE`).

### Removed

- The LiteLLM proxy, with uv, the pinned LiteLLM (`config/LITELLM_VERSION`,
  `config/LITELLM_EXCLUDE_NEWER`), `config/litellm.yaml`, `scripts/gen-config.sh` and the
  committed catalog `config/models.tsv`.
- `claude-go --once` and `--no-once`. `--once` is passed to `claude` like any other argument.
- `claude-go-ctl start`, `stop`, `restart`, `status`, `logs`, `regen` and `sync-models`.
- The settings `CLAUDE_GO_PORT`, `CLAUDE_GO_STOP_ON_EXIT` and `LITELLM_MASTER_KEY`. An env file
  that still sets them works; claude-go ignores them. `claude-go` unsets an inherited
  `LITELLM_MASTER_KEY`, and the sandbox denies it to commands, since a proxy left running
  still spends the Go key with it.
- `install.sh --litellm-only`.
- The `x-opencode-session` header on session requests. `claude-go-ctl test` still sends one.

### Fixed

- The quick start cloned from a placeholder URL.
- `test/excluded.sh` passed two of its checks when the probe command never ran.
- `test/skill.sh` checked the skill's title where it claimed to check its whole text.
- The tests that run Claude Code failed falsely when started inside a Claude Code session.
  They now refuse to start there and say why.
- On macOS, the tests that run Claude Code could not find `timeout`.
