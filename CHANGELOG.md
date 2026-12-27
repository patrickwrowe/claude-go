# Changelog

Every release of claude-go, newest first, in the form of
[Keep a Changelog 1.1](https://keepachangelog.com/en/1.1.0/).

The version is stated once, in the `VERSION` file. Both plugin manifests repeat it, and
`test/release.sh` checks that they and this file's newest release match it.

A person starts each release. On the commit on `main` that changes the version, run
`gh workflow run ci.yml --ref main` to start CI by hand. When that run passes,
`.github/workflows/release.yml` tags the commit `v<version>` and publishes that version's section
below as the release notes.

## [Unreleased]

## [0.2.1] - 2026-12-27

### Changed

- Inside a session, `/model` lists the models that the model table enables, each with its Go
  allowance and data-retention note, in place of Claude Code's lineup of Claude models.
  `/model <id>` refuses an id that the list does not allow. Before, a session could switch to
  a model that trains on requests. `claude-go` sets this with Claude Code's `availableModels`
  and `modelPicker` settings. The README's Guardrails section states the three limits: other
  settings files can add to the list, Claude Code matches an entry as a prefix, and the list
  is written when a session starts.
- The settings deny the model's file tools and sandboxed commands writes to this checkout's
  `scripts/` folder, as they do for `bin/`, `lib/`, `config/` and `claude/`.

### Fixed

- A tier setting (`CLAUDE_GO_OPUS_MODEL`, `CLAUDE_GO_SONNET_MODEL` or `CLAUDE_GO_HAIKU_MODEL`)
  that names another tier, such as `CLAUDE_GO_HAIKU_MODEL=sonnet`, is refused at launch and
  reported by `claude-go-ctl doctor`. `claude-go` used to accept it, and Go then refused every
  request of that tier, because Go has no model named `sonnet`. Set each tier to a model id.

## [0.2.0] - 2026-12-16

The first tagged release. 0.1.0 was the untagged state of `main` up to 2026-11-01. This
section lists what changed between the two.

Upgrading from 0.1.0: stop the proxy with 0.1.0's `claude-go-ctl stop`, then run
`git pull --ff-only` in your clone (0.1.0's `claude-go-ctl update` expects the LiteLLM files the
pull deletes), then run `claude-go-ctl doctor`. Doctor warns about the files the proxy left in
`~/.local/state/claude-go` and names each one. If you pulled before you stopped the proxy,
first stop the process whose id 0.1.0 wrote to `~/.local/state/claude-go/proxy.pid`. Then
delete the files, and remove the old LiteLLM with `uv tool uninstall litellm`.

### Changed

- Claude Code talks to Go's Anthropic Messages endpoint, `$OPENCODE_GO_BASE/anthropic`, with
  no local proxy in between. Go translates for a model that speaks another API.
- Claude Code gets the Go key through its `apiKeyHelper` setting, which runs `lib/go-key.sh`
  to read it from the env file, `~/.config/claude-go/env`. That keeps it out of the environment
  of Claude Code and of the commands a session runs. Put the key in that file, because an
  `OPENCODE_GO_API_KEY` exported in your shell is ignored.
- `claude-go` unsets an inherited `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN` or
  `CLAUDE_CODE_OAUTH_TOKEN`, so it is never sent to Go. The sandbox denies
  `ANTHROPIC_AUTH_TOKEN`, `CLAUDE_CODE_OAUTH_TOKEN`, `OPENCODE_GO_API_KEY` and
  `LITELLM_MASTER_KEY` to the commands a session runs.
- A variable set in the env file, exported or not, no longer reaches Claude Code's environment
  or the commands a session runs. `claude-go` reads its `CLAUDE_GO_*` settings and
  `OPENCODE_GO_BASE` from the file and exports the variables Claude Code reads, such as
  `ANTHROPIC_BASE_URL` and `ANTHROPIC_MODEL`. To give a session a variable of your own, export
  it in your shell before you start `claude-go`.
- The upstream is `https://opencode.ai/inference/go`, the base URL Go documents. An
  `OPENCODE_GO_BASE` set to the old `https://opencode.ai/zen/go` is refused: delete the line
  from `~/.config/claude-go/env`.
- Models are checked against a table built from Go's live, public model list
  (`~/.local/state/claude-go/models.tsv`), which replaces the catalog committed in the repo.
  `claude-go` refreshes the table when a model is missing from it or the table is more than a
  day old, and `claude-go-ctl models` and `doctor` refresh it every time. A failed refresh keeps
  the old table and says so.
- A model that Go marks as training on requests or as free tier, or whose entry does not say
  whether it trains on requests, is disabled and cannot be enabled. `claude-go` refuses to
  start while a tier names a disabled model, so set that tier to an enabled one.
- By default, a session's model and the `opus` tier are both `glm-5.3`, the `sonnet` tier is
  `kimi-k3.1-pro` and the `haiku` tier is `hy4-flash`. Go has retired `kimi-k2.7-code`, which
  was 0.1.0's `opus` tier.
- `claude-go-ctl test` sends its requests straight to Go. With no model named, it tests the
  models your tiers use, each once, and it reports `OK` only when Go answers with the model
  asked for. It refuses a model the table disables or does not list, with the reason
  `claude-go` gives for refusing it, and sends no request for it. A `FAIL` line carries Go's
  error text.
- `claude-go-ctl models` needs no env file and no key, and marks disabled models `[disabled]`.
- `claude-go-ctl env` prints each line of the env file that sets a variable, including an
  indented line and one that begins with `export`, and then the upstream. It no longer prints
  the template's comment lines, and it prints no line that names a key.
- `claude-go-ctl update` runs `git pull --ff-only`, then the pulled `claude-go-ctl doctor`.
- `claude-go-ctl doctor` checks `python3`, sends the key to Go's model list to check it,
  refreshes the model table and checks every tier against it. An empty key and the old base
  URL are failed checks, and doctor still prints its summary.
- `install.sh` needs `python3` and Claude Code, and stops without them. It no longer installs
  uv or LiteLLM. It ends by saying when doctor found problems, instead of "Done", and when its
  bin directory is not on PATH, the `export PATH=...` line is the first of the next steps it
  prints.
- `uninstall.sh --purge` deletes the model table's directory, `~/.local/state/claude-go`, along
  with the config and Claude Code dirs.
- The destructive-command guard runs only with `python3`. Without `python3`, a person must
  approve every Bash command.
- The commit and pull request attribution no longer says "not a Claude model": Go serves
  Claude models too.
- The claude-go skill, which is put in front of the model in every session, tells the model to
  report a sandbox-like error with its exact text. It used to say that such an error is always
  the sandbox.

### Added

- `claude-go` refuses `--permission-mode auto`, as it refuses bypass mode, and a `--model` that
  is not an enabled model or an alias the tiers resolve (`opus`, `sonnet`, `haiku`, `opusplan`,
  `default`). It refuses `--model best` and `--model fable`, which the tiers do not map.
- `claude-go` refuses a clone, env file or Claude Code config dir whose path contains `"`, `\`,
  `|`, `&` or `'`, which would break the settings it passes to Claude Code.
- `claude-go-ctl doctor` fails on Linux when bubblewrap cannot build a sandbox, in which case
  Claude Code would run Bash unsandboxed. Ubuntu 23.10 and later restrict bubblewrap through
  AppArmor, and doctor names the two remedies, which are to install an AppArmor profile for
  bubblewrap or to set `kernel.apparmor_restrict_unprivileged_userns=0`.
- `claude-go-ctl doctor` warns about files left by 0.1.0's LiteLLM proxy, and `uninstall.sh`
  gives the same warning before it removes anything.
- `uninstall.sh --help`, and an error for an unknown argument.
- `pixi.toml` and `pixi.lock` for the tools the checks use, `test/all.sh` to run the tests by
  tier (`hermetic` and `claude`), and `test/release.sh`, which checks that the version, the
  default tiers and the models the examples name match their sources, and that every test is
  in a tier.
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
  that still sets them works, because claude-go ignores them, and you can delete those lines.
  While a 0.1.0 proxy is still running, a request that carries `LITELLM_MASTER_KEY` is
  forwarded to Go and charged to the Go key. `claude-go` therefore unsets an inherited
  `LITELLM_MASTER_KEY`, and the sandbox denies it to commands.
- `install.sh --litellm-only`.
- The `x-opencode-session` header on session requests. `claude-go-ctl test` still sends one.

### Fixed

- The quick start cloned from a placeholder URL.
- `test/excluded.sh` passed two of its checks when the probe command never ran.
- `test/skill.sh` checked the skill's title where it claimed to check its whole text.
- The tests that run Claude Code failed falsely when started inside a Claude Code session.
  They now refuse to start there and say why.
- On macOS, the tests that run Claude Code could not find `timeout`.
