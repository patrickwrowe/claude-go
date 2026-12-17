# claude-go

Run **Claude Code on every OpenCode Go model**: MiniMax, Qwen, Kimi, GLM, DeepSeek,
MiMo, Grok and more, while plain `claude` keeps using your Anthropic subscription.

```
claude           ->  api.anthropic.com                          (your subscription, unchanged)
claude-go        ->  LiteLLM on 127.0.0.1:4141  ->  opencode.ai/inference/go
                        |- qwen*, minimax-m3, minimax-m4 : Anthropic Messages, forwarded as-is
                        |- glm, kimi, deepseek, mimo, longcat, hy : translated to Chat Completions
                        '- grok, gpt-*-luna, muse-ember : translated to the Responses API
```

Claude Code speaks the Anthropic Messages API. Go's gateway now accepts Messages requests for
every text model and translates for a model that speaks another API, so Claude Code can be
pointed straight at Go with two environment variables ([Go's Claude Code
page](https://opencode.ai/docs/console/harnesses/claude-code)). claude-go is for doing it with
more care. A local [LiteLLM](https://docs.litellm.ai/) proxy holds the Go key, so the key
never enters Claude Code's environment, and sends each model the API it speaks natively
(Gemini excepted, which goes through Go's translation). A settings layer, the Bash sandbox, a
mandatory skill and a guard on destructive commands assume that the model may not be Claude
(see Guardrails). And sessions keep their own Claude Code config dir, so plain `claude` and
your subscription stay as they are. Everything is plain bash plus a pinned LiteLLM, installed
per machine from this repo.

## Quick start

```bash
git clone https://github.com/patrickwrowe/claude-go.git ~/src/claude-go
cd ~/src/claude-go
./install.sh                  # prompts for your OpenCode Go key (https://opencode.ai/auth)
export PATH="$HOME/.local/bin:$PATH"   # only if install.sh says ~/.local/bin is not on your PATH
claude-go-ctl test            # live check of the models your tiers use, a few tokens
claude-go                     # Claude Code on Go (default model: see claude-go-ctl models)
```

Requirements: Linux or macOS (WSL on Windows), `bash`, `curl`, `git`, and Claude Code.
On Linux, also `bubblewrap` and `socat` for the Bash sandbox (see Guardrails). On Ubuntu
23.10 and later, AppArmor stops bubblewrap from building a sandbox until it has an AppArmor
profile or `kernel.apparmor_restrict_unprivileged_userns=0` is set; `claude-go-ctl doctor`
checks for this.
The installer offers to install [uv](https://docs.astral.sh/uv/) if missing, then uses
it to install the pinned LiteLLM into an isolated tool environment. CI runs this install
and the tests on Ubuntu 24.04 and macOS 15 (see Releases and CI). `./uninstall.sh --purge`
removes claude-go, its LiteLLM, keys, state and sessions, but leaves uv, its cache
(`~/.cache/uv`) and Python (`~/.local/share/uv/python`), and the lines uv's installer added
to your shell rc files.

## Daily use

```bash
claude-go                               # interactive, default model
claude-go --model kimi-k3.1-pro         # any id from `claude-go-ctl models`
claude-go -p "summarize this repo"      # headless
claude-go --resume                      # resume an earlier claude-go session
claude-go --once -p "summarize this"    # stop the proxy afterwards (CI, one-shot runs)
```

The proxy stays running between calls so later `claude-go` runs start instantly. `--once`
(or `CLAUDE_GO_STOP_ON_EXIT=1`) stops it when `claude` exits, but only if that run started
it, so other sessions sharing the proxy are unaffected. `--once` must come before any
`claude` arguments.

Inside a session, `/model opus`, `/model sonnet` and `/model haiku` switch between the
three tier models, and `/model <id>` switches to any other catalog model.

| command | what it does |
|---|---|
| `claude-go-ctl models` | catalog, protocol per model, current tier mapping |
| `claude-go-ctl test [MODEL...]` | live round-trip through proxy to Go |
| `claude-go-ctl status` / `start` / `stop` / `restart` | proxy lifecycle (`claude-go` starts it on demand) |
| `claude-go-ctl logs [-f]` | proxy log (`~/.local/state/claude-go/proxy.log`) |
| `claude-go-ctl doctor` | dependencies, config, key, upstream, proxy |
| `claude-go-ctl sync-models` | compare the catalog with Go's live `/v1/models`; prints the line for each new model, exits 1 when the catalog lists a retired model, a changed protocol, or an enabled model Go now marks as training on requests or free tier |
| `claude-go-ctl regen` | rebuild `config/litellm.yaml` after editing the catalog |
| `claude-go-ctl update` | `git pull`, reinstall LiteLLM if the pin changed, regen, restart (after updating from 0.1.0, run `claude-go-ctl restart`) |
| `claude-go-ctl gastown` | print a Gas Town agent preset for claude-go |

## Configuration

Secrets and personal settings live **outside the repo** in `~/.config/claude-go/env`
(mode 600, created by `install.sh` from `config/env.example`):

| variable | default | meaning |
|---|---|---|
| `OPENCODE_GO_API_KEY` | (required) | your Go key |
| `LITELLM_MASTER_KEY` | generated | local key Claude Code uses to reach the proxy |
| `CLAUDE_GO_MODEL` | `minimax-m3` | model at startup |
| `CLAUDE_GO_OPUS_MODEL` | `kimi-k3.1-pro` | `opus` alias, opus-tier subagents |
| `CLAUDE_GO_SONNET_MODEL` | `minimax-m3` | `sonnet` alias, sonnet-tier subagents |
| `CLAUDE_GO_HAIKU_MODEL` | `qwen3.8-flash` | background work (titles, summaries), Explore agent |
| `CLAUDE_GO_SUBAGENT_MODEL` | unset | force every subagent onto one model |
| `CLAUDE_GO_COMPACT_WINDOW` | unset | compact earlier for smaller-context models |
| `CLAUDE_GO_PORT` | `4141` | proxy port (127.0.0.1 only) |
| `OPENCODE_GO_BASE` | `https://opencode.ai/inference/go` | upstream |
| `CLAUDE_GO_CONFIG_DIR` | `~/.claude-go` | Claude Code state for claude-go sessions |
| `CLAUDE_GO_CUSTOM_HEADERS` | unset | extra request headers for Go, one `name: value` per line |

`claude-go` refuses to start when a tier names a model that isn't enabled in
`config/models.tsv`, such as a typo, a retired model or a disabled "contributor" model.
Otherwise the mistake would only surface when that tier is first used, and for the haiku
tier that happens quietly, in background work. `claude-go-ctl doctor` checks the tiers
too, and also against Go's live model list: Go retires models, and the catalog is a file
in your clone. The aliases `opus`, `sonnet`, `haiku`, `opusplan` and `default`, which
resolve through the tiers, and a `[1m]` suffix are accepted. `best` and `fable` name Claude
models that the tiers do not map, and are refused.

Tier defaults favour models that are both capable and generous under Go's allowance.
Go gives each model a monthly figure, which `claude-go-ctl models` shows as
`Go allowance $N/month`: the smaller the figure, the faster that model uses up the one
allowance all models share. A $15 model such as Qwen4 Max, Kimi K3, GLM-5.4, Grok or GPT
drains it four times as fast as the default `minimax-m3` at $60, so avoid those as the
default or haiku tier.

**Why a separate Claude Code config dir?** Settings, session history and `/model`
choices live in Claude Code's config dir. Sharing `~/.claude` risks a Go model ID like
`kimi-k3.1-pro` ending up in plain `claude` sessions, where it fails, and mixes the
two setups' session histories. The installer offers to symlink `CLAUDE.md`, `skills/`,
`agents/` and `commands/` from `~/.claude`, so your instructions and tooling carry over.
Anything you decline, or create in `~/.claude` later, is invisible to claude-go.
`~/.claude/settings.json` is never shared, so its permission rules, hooks and sandbox
settings don't apply either: copy the ones you rely on into `~/.claude-go/settings.json`.
`claude-go` prints a one-line note when part of `~/.claude` doesn't apply, and
`claude-go-ctl doctor` names each part. To silence the `CLAUDE.md` note without sharing,
create an empty `~/.claude-go/CLAUDE.md`.

The linked files are shared, so a claude-go session could otherwise change instructions and
skills that your subscription sessions trust. `config/claude-settings.json` denies the
model's file tools (Read, Edit, Write) access to the key file. It also denies writes to
`~/.claude`, to claude-go's Claude Code settings, `CLAUDE.md`, `skills/`, `agents/` and
`commands/`, and to this checkout's `bin/`, `lib/`, `config/` and `claude/`. Claude Code
itself only asks before some of these writes, so a person could still approve one. A
deny rule cannot be approved. To change these files, edit them outside claude-go.

## How it works

`bin/claude-go` loads your config, starts the proxy if needed, and `exec`s Claude Code with:

- `ANTHROPIC_BASE_URL` pointing at the proxy and `ANTHROPIC_AUTH_TOKEN` set to the local
  master key (Bearer auth, so there's no login prompt and your subscription login stays out of it).
  `OPENCODE_GO_API_KEY` is removed from Claude Code's environment, because only the proxy
  needs it and Claude Code passes its environment to every command the model runs;
- `ANTHROPIC_MODEL` and `ANTHROPIC_DEFAULT_{OPUS,SONNET,HAIKU}_MODEL` mapped to Go models;
- `x-opencode-session: <uuid>` added via `ANTHROPIC_CUSTOM_HEADERS`. Go asks clients for a
  stable per-conversation session ID for routing and prompt caching. Your own
  `ANTHROPIC_CUSTOM_HEADERS` is **not** passed on. It is meant for Anthropic, often
  carries a gateway token, and the proxy forwards every `x-*` header to Go. Headers meant
  for Go go in `CLAUDE_GO_CUSTOM_HEADERS`;
- `CLAUDE_CODE_DISABLE_EXPERIMENTAL_BETAS=1` and `CLAUDE_CODE_ATTRIBUTION_HEADER=0`, so
  unknown betas don't cause errors and a per-request fingerprint doesn't defeat prefix caching.
- commit and PR attribution that names claude-go and the Go model the session started on
  (`Generated-by: claude-go … session started on minimax-m3`). Claude
  Code's default, `Co-Authored-By: Claude Code <noreply@anthropic.com>`, would send anyone
  tracing a bad change to the wrong model.

`config/litellm.yaml` is **generated** from `config/models.tsv` by `scripts/gen-config.sh`:

| protocol in catalog | LiteLLM model | upstream endpoint |
|---|---|---|
| `messages` | `anthropic/<id>` | `/anthropic/v1/messages` (forwarded as-is) |
| `chat` | `openai/<id>` | `/openai/v1/chat/completions` |
| `responses` | `openai/responses/<id>` | `/openai/v1/responses` |

`claude-go-ctl models` lists each model's protocol. The one model claude-go leaves to Go's
translation is one LiteLLM has no client for (Gemini): the catalog lists it as `messages`.

Every deployment sends `User-Agent: claude-go/<version>`, because Go asks clients to
identify themselves rather than use a generic SDK name. The proxy forwards client `x-*`
headers upstream, which carries the session headers. Two proxy settings matter:
`drop_params: true` discards Anthropic-only parameters that translated backends
reject, and `use_chat_completions_url_for_anthropic_messages: true` stops LiteLLM
1.10x from sending Chat Completions models to the Responses API.

## Guardrails

Claude Code's defaults assume a Claude model is driving it, and some of them hand safety
decisions to that model. Under claude-go the model is a Go model, so
`config/claude-settings.json` overrides those defaults for every claude-go session.
`bin/claude-go` passes the file with `--settings`. Flag settings outrank
`~/.claude-go/settings.json` and a repository's `.claude/settings*.json`, so neither can
switch these back. To change one, edit the file in your clone.

- **Auto mode is off** (`permissions.disableAutoMode`). Auto mode lets a classifier approve
  tool calls in your place, and Claude Code runs that classifier on the sonnet-tier model,
  which is `CLAUDE_GO_SONNET_MODEL` here. With a fresh `~/.claude-go`, Claude Code 2.1.288
  started `-p` runs in auto mode. Sessions now start in the ask-before-acting mode, and
  `claude-go` refuses `--permission-mode auto`.
- **Bypass mode is off** (`permissions.disableBypassPermissionsMode`). Under bypass mode,
  a Go model runs every command without asking. Claude Code would only downgrade the
  request without saying so, so `claude-go` itself refuses `--dangerously-skip-permissions`,
  `--allow-dangerously-skip-permissions` and `--permission-mode bypassPermissions`. For
  unattended runs, use `--permission-mode dontAsk` and list what the session may do under
  `permissions.allow` in `~/.claude-go/settings.json`. Claude Code still runs its own
  built-in read-only commands, such as `ls`, without a rule (inside the sandbox). Anything
  else that is not allowed is denied, and the session never waits on a prompt. A headless
  run whose tool call was denied still exits 0, so check its output, not only its status.
- **Hooks stay on** (`disableAllHooks: false`), so a cloned repository's settings cannot
  switch off your hooks.
- **Bash runs in Claude Code's sandbox** (`sandbox`). It contains commands you approve,
  including scripts whose contents Claude Code cannot inspect, such as `npm test`. Such
  commands can write inside the working directory but not elsewhere in your home
  directory, `~/.claude`, claude-go's settings or this checkout's `bin`, `lib`, `config`
  and `claude`. They cannot read the key file, and they do not see `OPENCODE_GO_API_KEY`
  or the proxy key. Network access needs approval per host. Allow hosts with
  `sandbox.network.allowedDomains` in `~/.claude-go/settings.json`. Sandboxed commands
  still need permission (`autoAllowBashIfSandboxed: false`), where Claude Code's default
  allows them all. Only its built-in read-only commands, such as `ls`, run without it. The model cannot opt a command out of the
  sandbox (`allowUnsandboxedCommands: false`). Under Claude Code's default, it could do
  that and run an allowed command unsandboxed without a prompt. List commands that
  cannot work sandboxed, such as `docker` or a Slurm client, under
  `sandbox.excludedCommands` in `~/.claude-go/settings.json`. They still ask for
  permission unless `permissions.allow` lists them. Claude Code ignores the entries in a
  project's `.claude/settings*.json` while `allowUnsandboxedCommands` is false, so a
  project cannot exempt its own commands. A call leaves the sandbox only when every
  command in it matches an entry and it has no `cd`, `$(...)` or redirect to a file:
  `sinfo -h 2>/dev/null` runs sandboxed. On Linux the sandbox needs `bubblewrap` and
  `socat`. Without them Claude Code warns and runs Bash unsandboxed, and
  `claude-go-ctl doctor` flags it.

**The claude-go skill is mandatory.** `claude/plugins/claude-go` is loaded into every
session with `--plugin-dir`. Normally the model decides whether to load a skill, and a
model that is drifting from its instructions is the one least likely to. So the plugin's
SessionStart hook puts the full text of `skills/claude-go/SKILL.md` in front of the model
at startup and again after compaction. Resumed sessions keep it in their history. The
rules cover following CLAUDE.md, treating permission denials as final, stopping before
destructive or outward-facing actions, keeping secrets, checking and honestly
reporting its own work, and writing to the path it means to (one absolute path per file,
read back after each write). Edit SKILL.md to change them. `claude-go` refuses `--bare` and
`--safe-mode`, and `CLAUDE_CODE_SIMPLE` / `CLAUDE_CODE_SAFE_MODE` in the environment,
because each switches off hooks, plugins and CLAUDE.md.

`claude-go` refuses a `--settings` argument, because Claude Code keeps only the last one
and would drop these. Put personal settings in `~/.claude-go/settings.json`.

**Destructive commands need a person.** `claude/plugins/claude-go-guard` adds a PreToolUse
hook (`hooks/guard.py`). It answers "ask" for Bash commands that destroy work or rewrite
shared history, so a person must approve them even where an allow rule, `acceptEdits` or
`dontAsk` would let them run. Headless runs refuse them and tell the model why. Claude
Code already asks before `rm -rf` outside the repo. It does not ask for git: with an
allow rule such as `Bash(git:*)`, it runs `git reset --hard`, `git checkout -- .`,
`git clean -fdx` and `git push --force` unasked. The guard covers those, plus `rm -r` of
the whole repo or anything outside it, `find -delete` outside it, recursive
`chmod`/`chown` of the home directory, `curl | sh`, `dd` onto devices and `mkfs`. It
catches mistakes. It is not a security boundary, because an obfuscated command can get
past any parser. Commands it cannot parse go to a person.

## Maintenance

**New or retired Go models.** Run `claude-go-ctl sync-models`. It reads Go's live model
list, prints the `config/models.tsv` line for each new model (protocol, and disabled when
the model trains on requests), and names the lines to delete or change. Edit the catalog,
run `claude-go-ctl regen` and `claude-go-ctl test <id>` for a new model, and commit. If a
default tier's model was retired, change the default in `lib/common.sh`;
`test/release.sh` then points at the two places that repeat it. A weekly CI run makes
the same comparison. It fails when the catalog lists a retired model, a changed protocol, or
an enabled model Go now marks as training on requests or free tier; a model Go has added
alone only shows in its log. GitHub stops a scheduled workflow after 60 days without
activity in the repository, so after a quiet spell check that the weekly run still happens.

**LiteLLM upgrades.** The version is pinned in `config/LITELLM_VERSION`. LiteLLM
1.82.7 and 1.82.8 on PyPI were compromised with a credential stealer in March 2026,
and the installer and doctor refuse them. Pinning LiteLLM alone doesn't pin its
~100 dependencies. Installed on 2026-10-03, 20 of them resolved to versions published
after 1.102.1 was tested. So `config/LITELLM_EXCLUDE_NEWER` also fixes the date that
every package is resolved as of (`uv tool install --exclude-newer`). A compromised
release published later is never picked up. To upgrade, bump both files: the date must
be after the new release and is the day you tested it. Then run `test/offline.sh` and
commit. Other machines pick it up with `claude-go-ctl update`, which regenerates the config
and restarts the proxy with the code it pulled. A proxy that an earlier version started
counts as stale, and `claude-go` says to restart it. After updating from 0.1.0, run
`claude-go-ctl restart`: 0.1.0's `update` restarts the proxy with its old upstream.

**New machine.** Clone, `./install.sh`, done. Only the key needs to be entered per machine.

## Testing

`test/offline.sh` needs no key and no network access to Go. It starts `test/mock_go.py`
(a fake Go API speaking all three protocols) and a real LiteLLM proxy with the generated
config, then asserts, per protocol and for streaming and non-streaming requests:

- the upstream path;
- the auth header;
- the `claude-go/*` User-Agent;
- the session headers;
- that the proxy key never leaks upstream.

If `claude` is installed, it also runs real headless Claude Code turns, including a
**tool call round-trip**. The mock requests `Bash`, Claude Code runs it, and the
result must make it back through the translation.

Run it after any change to the catalog, generator, or LiteLLM pin.

`test/instructions.sh` answers "does claude-go read my instructions?" It runs the real
Claude Code through `bin/claude-go` in fresh repositories, with `test/fake_proxy.py`
logging every request. It checks that `CLAUDE.md`, its `@imports`, `.claude/CLAUDE.md`,
`CLAUDE.local.md`, `AGENTS.md` (when there is no `CLAUDE.md`), a nested `CLAUDE.md` once
the model works in that directory, and `~/.claude-go/CLAUDE.md` all reach the model. It
also pins that plain claude's `~/.claude/CLAUDE.md` does **not**, unless it is linked.
`test/offline.sh` checks that `CLAUDE.md` survives LiteLLM's translation for every
protocol.
`test/catalog.sh` checks that the committed `config/litellm.yaml` matches
`config/models.tsv`. It also checks that malformed rows stop generation: spaces instead of
tabs, an `enabled` value other than `yes`/`no`, duplicate ids (LiteLLM would load-balance
between them), unknown protocols, and ids that would break the YAML. And it runs
`scripts/sync-models.py` on a saved copy of Go's model list: each kind of model must get
the right catalog line, and each way a catalog can differ must be named.
`test/release.sh` holds the version equal in `VERSION`, both plugin manifests and
`CHANGELOG.md`, and the default tiers equal in `lib/common.sh`, `config/env.example` and
this README.
`test/pin.sh` checks that `install.sh` resolves LiteLLM's dependencies as of
`config/LITELLM_EXCLUDE_NEWER`, and that it refuses a malformed date.

`test/lifecycle.sh` needs nothing installed besides `bash`, `curl` and `python3`. A fake
`litellm` and a fake `claude` exercise `bin/claude-go` and the proxy lifecycle: start on
demand and reuse, argument pass-through, `--once` teardown (including on Ctrl-C), the proxy
surviving a Ctrl-C to its terminal, PID-file checks, and the macOS path without `setsid`.
Run it after any change to `bin/claude-go` or `lib/common.sh`.

`test/settings.sh` checks the guardrails against the installed Claude Code, which also
catches a Claude Code upgrade that renames a setting. `test/fake_proxy.py` stands in for
the proxy and logs every request in full. The test needs `claude` and `python3`, but no
LiteLLM, key or network. Run it after any change to `config/claude-settings.json` and after
upgrading Claude Code. `test/bypass.sh` does the same for bypass mode and the `dontAsk`
mode that the Gas Town preset uses.
`test/excluded.sh` checks that `sandbox.excludedCommands` in `~/.claude-go/settings.json`
still takes a command out of the sandbox under `allowUnsandboxedCommands: false`, that a
project's list does not, and that an excluded command still needs permission.
`test/uninstall.sh` runs `install.sh` and `uninstall.sh` in a throwaway HOME with a fake
`uv`. It checks that `--purge` never deletes a home directory or `~/.claude`, and that
neither script removes or replaces a LiteLLM that claude-go didn't install.
`test/secrets.sh` samples `ps` while `claude-go-ctl status`, `sync-models` and `test`
talk to deliberately slow fake endpoints. Neither key may appear in any process's
arguments. It also round-trips a key containing `' & | \ $ ;` and spaces through
`install.sh`.

`test/all.sh [hermetic|claude|offline]` runs a tier of these scripts and names the ones
that failed. `hermetic` needs only bash, curl, git and python3; `claude` adds Claude Code
(and bubblewrap and socat on Linux); `offline` adds the installed LiteLLM. A test that
skips counts as a failure there. Run the `claude` and `offline` tiers from an ordinary
shell: inside a Claude Code session the tests' throwaway directories land in Claude
Code's own temporary directory, where its sandbox behaves differently, and the tests
refuse to start.

## Releases and CI

`pixi.toml` and `pixi.lock` pin the tools the checks use (shellcheck, actionlint, Python):
`pixi run lint`, `pixi run test`, `pixi run test-claude`, `pixi run test-offline`.
claude-go itself does not need pixi.

`.github/workflows/ci.yml` runs on every pull request and every push to `main`, and when
started by hand, on Ubuntu 24.04 and macOS 15. One job runs the lint and the hermetic
tests in the pixi environment. The other starts from a machine with nothing installed: it
installs Claude Code, runs `./install.sh --yes`, checks that the pinned LiteLLM serves the
committed config, and runs the `claude` and `offline` tiers. No Go key is used. A weekly
run repeats this against the newest Claude Code and compares the catalog with Go's live
model list.

The version is the `VERSION` file. To release, bump it in `VERSION` and both
`claude/plugins/*/.claude-plugin/plugin.json`, run `claude-go-ctl regen` (the version is
in the proxy's User-Agent), and move the *Unreleased* notes of `CHANGELOG.md` under the
new version. A release needs a person: once that commit is merged to `main`, run
`gh workflow run ci.yml --ref main`. When that run passes, `.github/workflows/release.yml`
tags the head of `main`, which must be that commit, `v<version>` and publishes that section as the release notes. Runs started
by a push, a pull request or the schedule never release. The dispatched run includes the
catalog check, so a release cannot go out with a catalog that is wrong.

## Rollout plan

1. **One machine, offline.** Clone, `./install.sh`, then `test/offline.sh` (confirms LiteLLM
   and Claude Code versions translate correctly on this machine).
2. **Live.** `claude-go-ctl doctor`, then `claude-go-ctl test` and
   `claude-go-ctl test qwen3.8-flash glm-5.3 deepseek-v4.1-flash gpt-5.6-luna` to sample
   each model family and all three protocols.
3. **Shadow use for a week.** Use `claude-go` for low-stakes work (docstrings, test
   scaffolding, log triage). Note which models handle Claude Code's tool use well, and
   adjust tiers in `~/.config/claude-go/env`. Watch usage at https://opencode.ai/auth.
4. **Commit the tuning.** Put good defaults in `config/env.example` or the catalog notes,
   push, and install on your other machines.
5. **Orchestration (optional).** `claude-go-ctl gastown` prints an agent preset. It uses
   `--permission-mode dontAsk` rather than the built-in Claude preset's
   `--dangerously-skip-permissions`, so first allow what polecats need in
   `~/.claude-go/settings.json`. Route
   polecats and witnesses to `claude-go` and keep the Mayor on your subscription. For
   Claude Code agent teams, note that teammates share one session's backend, so a team
   runs entirely on claude-go or entirely on your subscription.

## Limitations

- **Server-side Anthropic tools** such as Claude Code's web search run on Anthropic's API and
  are not available through Go models. Local tools (Bash, Read, Edit, Grep, WebFetch...) work.
- **Translation is not lossless.** Extended-thinking blocks, images for non-vision models,
  and some Anthropic-specific request fields are dropped for Chat Completions and Responses
  models. The Qwen and MiniMax models avoid translation entirely, so start there if
  a translated model misbehaves.
- **Context windows.** Claude Code does not know a Go model's window. It assumes 1M
  tokens and says so at the start of each run (`Claude Code doesn't recognize the model`).
  Most Go models have a 1M window. For one that does not, export
  `CLAUDE_CODE_MAX_CONTEXT_TOKENS=<tokens>` before `claude-go`, which also ends the notice,
  or set `CLAUDE_GO_COMPACT_WINDOW` to compact earlier.
- In `-p` mode Claude Code prints `[claude-code:unrecognized_model]` for non-Anthropic
  model IDs. This is informational only.
- **Privacy differs by model.** Models that train on your prompts (the "Contributor"
  models) are disabled in the catalog, and `sync-models` flags one that is enabled.
  `claude-go-ctl models` says which models Go serves with zero data retention. Go's
  privacy table gives the retention period of the others: 30 to 55 days for the Grok, GPT,
  Claude, Gemini and Muse models on 2026-12-16. Check it before sending proprietary code.

## Troubleshooting

| symptom | fix |
|---|---|
| `proxy exited during startup` | `claude-go-ctl logs`; usually a YAML typo after editing the catalog: `claude-go-ctl regen` |
| `port 4141 is in use` | set `CLAUDE_GO_PORT` in `~/.config/claude-go/env` |
| `Model ... isn't included in OpenCode Go` | Go retired that model. `claude-go-ctl doctor` names the tier that uses it: `claude-go-ctl update` fetches the current catalog and defaults, or set the tier in `~/.config/claude-go/env` |
| `This OpenCode Go model is hosted outside Europe and the United States` | your Go workspace blocks that model's hosting region: an owner can allow it in the Go console, or pick another model |
| 401 from upstream | wrong Go key: edit `~/.config/claude-go/env`, `claude-go-ctl restart` |
| `the running proxy still uses the env from before your last change` | the proxy reads keys and config only at start: `claude-go-ctl restart` (this ends in-flight requests of other claude-go sessions) |
| `the running proxy was started by another version of claude-go` | the proxy still runs the code and upstream of that version, e.g. after a `git pull` or an update from 0.1.0: `claude-go-ctl restart` |
| `… names a running LiteLLM (pid N) that is not on port …` | `CLAUDE_GO_PORT` changed while the proxy ran: `kill N`, then `claude-go-ctl restart` |
| 429 / usage limit | Go quota for that model is exhausted; switch model or wait for the 5-hour window |
| one translated model fails, others work | `claude-go-ctl test <model>` for the raw error; try the same task on a `messages` model |

## Repository layout

```
bin/claude-go          launcher (execs claude with proxy env)
bin/claude-go-ctl      management CLI
lib/common.sh          shared shell helpers (config, proxy lifecycle)
config/models.tsv      model catalog: the one file to edit when Go changes
config/litellm.yaml    generated proxy config (committed so installs need no generation step)
config/env.example     template for ~/.config/claude-go/env
config/LITELLM_VERSION pinned LiteLLM release
config/claude-settings.json  guardrails passed to every session with --settings
claude/plugins/        plugins loaded into every session (claude-go: the mandatory skill;
                       claude-go-guard: destructive commands)
config/LITELLM_EXCLUDE_NEWER  date LiteLLM's dependencies are resolved as of
scripts/gen-config.sh  catalog -> litellm.yaml
scripts/sync-models.py Go's live model list -> the catalog lines to add, delete or change
scripts/lint.sh        shellcheck and actionlint (pixi run lint)
pixi.toml, pixi.lock   the tools the checks run with
.github/workflows/     ci.yml (Linux and macOS), release.yml (tags VERSION once CI passes)
CHANGELOG.md           what each release changed
test/all.sh            runs a tier of the tests below: hermetic, claude or offline
test/offline.sh        offline end-to-end test (mock Go + real LiteLLM + real Claude Code)
test/mock_go.py        fake Go API (Messages, Chat Completions, Responses, tool calls)
test/instructions.sh   which instruction files reach the model (fake proxy + real Claude Code)
test/lifecycle.sh      proxy lifecycle test (fake LiteLLM + fake Claude Code)
test/settings.sh       guardrail test (fake proxy + real Claude Code)
test/bypass.sh         bypass mode stays off; dontAsk preset (real Claude Code)
test/skill.sh          the mandatory claude-go skill reaches the model (real Claude Code)
test/guard.sh          destructive-command guard: decision table + real Claude Code
test/sandbox.sh        the Bash sandbox contains an allowed script (real Claude Code)
test/deny.sh           file tools cannot touch the key file or guardrails (real Claude Code)
test/attribution.sh    commit/PR attribution names claude-go and the model (real Claude Code)
test/excluded.sh       sandbox.excludedCommands under strict mode (real Claude Code)
test/catalog.sh        catalog -> litellm.yaml, malformed rows, sync-models
test/release.sh        version, default tiers and example models agree with their sources;
                       every test is in a tier
test/tiers             the tests each tier of test/all.sh runs
test/pin.sh            LiteLLM's dependencies resolve as of the pinned date
test/secrets.sh        keys never appear in process arguments
test/uninstall.sh      install and uninstall in a throwaway HOME
test/fake_proxy.py     fake proxy that logs every request Claude Code sends
test/claude_harness.sh shared harness for the real-Claude-Code tests
test/realclaude.sh     work directory and timeout for the tests that run Claude Code
test/fixtures/         Go's model list as served on 2026-12-16, cut to the fields used
install.sh / uninstall.sh   (uninstall.sh --purge also deletes keys, state and sessions)
```
