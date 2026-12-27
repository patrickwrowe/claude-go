# claude-go

Run Claude Code on OpenCode Go models: MiniMax, Qwen, Kimi, GLM, DeepSeek, MiMo, Grok
and more, while plain `claude` keeps using your Anthropic subscription.

```
claude      ->  api.anthropic.com                     (your subscription, unchanged)
claude-go   ->  opencode.ai/inference/go/anthropic    (Go's Anthropic Messages endpoint)
```

Claude Code speaks the Anthropic Messages API. Go's gateway accepts Messages requests for
every text model and translates them for a model that speaks another API, so Claude Code can
be pointed at Go with two environment variables ([Go's Claude Code
page](https://opencode.ai/docs/console/harnesses/claude-code)). claude-go does that, and adds:

- guardrails for a model that may not be Claude: a settings layer passed to every session,
  the Bash sandbox, a mandatory skill and a guard on destructive commands (see Guardrails);
- the Go key supplied through Claude Code's `apiKeyHelper` setting, so it is not in the
  environment of Claude Code or of the commands a session runs;
- a check against Go's live model list before Claude Code starts, which refuses a model that
  Go marks as training on requests or as free tier. It covers each tier that is set (the
  startup model and those behind Claude Code's `opus`, `sonnet` and `haiku`) and a `--model`
  that differs from the default;
- a separate Claude Code config dir, so plain `claude` and your subscription stay as they are;
- `claude-go-ctl doctor`, which checks the install, and `claude-go-ctl test`, which sends one
  request to each model your tiers use.

Everything is plain bash and python3, installed per machine from this repo.

On 2026-12-16, with Claude Code 2.1.334, real claude-go sessions against Go ran tool calls
and streamed replies on nine models covering every API family Go serves: `minimax-m3`,
`qwen3.8-flash`, `claude-haiku-5-5`, `gemini-4-argon`, `glm-5.3`, `kimi-k3.1-pro`,
`hy4-flash`, `gpt-5.6-luna` and `grok-4.7`.

## Quick start

```bash
git clone https://github.com/patrickwrowe/claude-go.git ~/src/claude-go
cd ~/src/claude-go
./install.sh                  # prompts for your OpenCode Go key (https://opencode.ai/auth)
export PATH="$HOME/.local/bin:$PATH"   # only if install.sh says ~/.local/bin is not on your PATH
claude-go-ctl doctor          # dependencies, config, key, model table and tiers
claude-go-ctl test            # one request to Go per model your tiers use, a few tokens
claude-go                     # Claude Code on Go (default model: see claude-go-ctl models)
```

Without a terminal, pass the key in the environment: `OPENCODE_GO_API_KEY=... ./install.sh --yes`.

Requirements: Linux or macOS (WSL on Windows), `bash`, `curl`, `git`, `python3` and Claude
Code. `install.sh` stops if one of them is missing. On Linux, also `bubblewrap` and `socat`
for the Bash sandbox (see Guardrails). On Ubuntu 23.10 and later, AppArmor stops bubblewrap
from building a sandbox until it has an AppArmor profile or
`kernel.apparmor_restrict_unprivileged_userns=0` is set; `claude-go-ctl doctor` checks for
this. CI runs this install and the tests on Ubuntu 24.04 and macOS 15 (see Releases and CI).

## Daily use

```bash
claude-go                               # interactive, default model
claude-go --model kimi-k3.1-pro         # any enabled id from `claude-go-ctl models`
claude-go -p "summarize this repo"      # headless
claude-go --resume                      # resume an earlier claude-go session
```

Every argument is passed to `claude`. Inside a session, `/model` lists the models that the
model table enables, each with its Go allowance and data-retention note. `/model opus`,
`/model sonnet` and `/model haiku` switch between the three tier models, and `/model <id>`
switches to any other enabled model. Claude Code refuses an id that the list does not allow
(see Guardrails).

| command | what it does |
|---|---|
| `claude-go-ctl models` | refresh the model table from Go's model list, print each model with its note, and the tier mapping (needs no key) |
| `claude-go-ctl test [MODEL...]` | one request per model straight to Go (default: the models your tiers use). `OK` only when Go answers with the model asked for. A model the table disables or does not list is a `FAIL` with the reason, and gets no request |
| `claude-go-ctl doctor` | dependencies, config, the key, the model table and the tiers |
| `claude-go-ctl update` | `git pull --ff-only`, then the pulled `claude-go-ctl doctor` |
| `claude-go-ctl env` | the config file path, the settings it sets (not the key) and the upstream |
| `claude-go-ctl gastown` | print a Gas Town agent preset for claude-go |

### Gas Town and agent teams

If you run Gas Town, a multi-agent orchestrator for Claude Code, `claude-go-ctl gastown` prints
an agent preset for it. The preset uses `--permission-mode dontAsk` where the built-in Claude
preset uses `--dangerously-skip-permissions`. Because `dontAsk` denies anything that is not
under `permissions.allow` (see Guardrails), first allow what the agents need in
`~/.claude-go/settings.json`. In one of Claude Code's own agent teams, teammates share one
session's backend, so a team runs entirely on claude-go or entirely on your subscription.

## Configuration

Secrets and personal settings live outside the repo in `~/.config/claude-go/env`
(mode 600, created by `install.sh` from `config/env.example`):

| variable | default | meaning |
|---|---|---|
| `OPENCODE_GO_API_KEY` | (required) | your Go key, read only from this file |
| `CLAUDE_GO_MODEL` | `glm-5.3` | model at startup |
| `CLAUDE_GO_OPUS_MODEL` | `glm-5.3` | `opus` alias, plan mode, opus-tier subagents |
| `CLAUDE_GO_SONNET_MODEL` | `kimi-k3.1-pro` | `sonnet` alias, sonnet-tier subagents |
| `CLAUDE_GO_HAIKU_MODEL` | `hy4-flash` | background work (titles, summaries), Explore agent |
| `CLAUDE_GO_SUBAGENT_MODEL` | unset | force every subagent onto one model |
| `CLAUDE_GO_COMPACT_WINDOW` | unset | compact earlier for smaller-context models |
| `OPENCODE_GO_BASE` | `https://opencode.ai/inference/go` | upstream |
| `CLAUDE_GO_CONFIG_DIR` | `~/.claude-go` | Claude Code state for claude-go sessions |
| `CLAUDE_GO_CUSTOM_HEADERS` | unset | extra request headers for Go, one `name: value` per line |

The file is sourced, but none of its variables reaches Claude Code's environment, or the
commands a session runs, as it is. `claude-go` passes each setting above in the form Claude
Code reads (see [How it works](#how-it-works)) and the key only through `apiKeyHelper` (see
Security). Any other variable you set there, exported or not, stays out of the session.

`claude-go` checks each tier that is set, and a `--model` that differs from the default,
against a table of Go's model list (`~/.local/state/claude-go/models.tsv`). It refuses a
model that Go does not list, and one the table marks disabled. A model is disabled when Go
marks it as training on requests or as free tier (which Go serves to OpenCode only), or when
Go's list does not say whether it trains on requests. A disabled model cannot be enabled.
Without this check a typo or a retired model would only surface when that tier is first used,
and for the haiku tier that happens out of sight, in background work. The aliases `opus`,
`sonnet` and `haiku` resolve through the tiers, so `CLAUDE_GO_MODEL`,
`CLAUDE_GO_SUBAGENT_MODEL` and `--model` accept them, and `--model` also accepts `opusplan`
and `default`. Each of the three tier settings must name a model, because Claude Code sends
its value to Go as it is. A `[1m]` suffix is accepted. `best` and `fable` name Claude models
that the tiers do not map, and are refused.

When there is no table yet, when it is more than a day old, or when a model is missing from
it, `claude-go` fetches Go's public model list (`<base>/v1/models`, no key sent) once and
checks again. If that fetch fails, it says so and checks against the table it has; if there is
no table at all, it warns and starts without the check. `claude-go-ctl test` makes the same
check, and `claude-go-ctl models` and `claude-go-ctl doctor` refresh the table too.

Go gives each model a monthly figure, which `claude-go-ctl models` shows as
`Go allowance $N/month`. The smaller the figure, the faster that model uses up the one
allowance all models share. A $15 model uses it up four times as fast as a $60 model, so avoid
$15 models as the default or haiku tier. Models also differ in how well they handle Claude
Code's tool use, so try one on low-stakes work (docstrings, test scaffolding, log triage)
before you make it a tier, and watch usage at https://opencode.ai/auth.

### The separate Claude Code config dir

Settings, session history and `/model` choices live in Claude Code's config dir, so sharing
`~/.claude` would risk a Go model ID like `kimi-k3.1-pro` ending up in plain `claude` sessions,
where it fails, and would mix the two setups' session histories. The installer offers to
symlink `CLAUDE.md`, `skills/`, `agents/` and `commands/` from `~/.claude`, so your
instructions and tooling carry over. Anything you decline, or create in `~/.claude` later, is
invisible to claude-go. `~/.claude/settings.json` is never shared, so its permission rules,
hooks and sandbox settings don't apply either. Copy the ones you rely on into
`~/.claude-go/settings.json`. `claude-go` prints a one-line note when part of `~/.claude`
doesn't apply, and `claude-go-ctl doctor` names each part. To silence the `CLAUDE.md` note
without sharing, create an empty `~/.claude-go/CLAUDE.md`.

The linked files are shared, so a claude-go session could change instructions and skills that
your subscription sessions trust. To prevent that, `config/claude-settings.json` denies writes
to `~/.claude`, to claude-go's Claude Code settings, `CLAUDE.md`, `skills/`, `agents/` and
`commands/`, and to this checkout's `bin/`, `lib/`, `config/`, `scripts/` and `claude/`. It also denies
the model's file tools (Read, Edit and Write) access to the key file. Claude Code itself only
asks before some of these writes, so a person could still approve one, but a deny rule cannot
be approved. To change these files, edit them outside claude-go.

### Files and where they live

| path | what it holds | made by |
|---|---|---|
| `~/.config/claude-go/env` | the key and your settings, mode 600 | `install.sh` |
| `~/.local/state/claude-go/models.tsv` | the model table: id, enabled, note | `claude-go`, `models`, `doctor` |
| `~/.claude-go/` | Claude Code's config dir for claude-go sessions | `install.sh`, Claude Code |
| `~/.local/bin/claude-go`, `~/.local/bin/claude-go-ctl` | links to `bin/` in your clone | `install.sh` |

`XDG_CONFIG_HOME` and `XDG_STATE_HOME` move the first two, `CLAUDE_GO_CONFIG_DIR` the third,
and `CLAUDE_GO_BIN_DIR` the links.

## How it works

`bin/claude-go` loads your config, checks the models, and `exec`s Claude Code with:

- `ANTHROPIC_BASE_URL` set to `$OPENCODE_GO_BASE/anthropic`, and the key supplied through
  `apiKeyHelper` (see Security);
- `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, `CLAUDE_CODE_OAUTH_TOKEN`,
  `OPENCODE_GO_API_KEY`, the 0.1.0 proxy's `LITELLM_MASTER_KEY` and the Bedrock, Vertex and
  Foundry switches unset, so an Anthropic token in your shell is never sent to Go, and
  neither the Go key nor the old proxy's key is in the environment Claude Code passes to every
  command the model runs. The sandbox also denies four of them to commands (see Guardrails);
- `ANTHROPIC_MODEL` and `ANTHROPIC_DEFAULT_{OPUS,SONNET,HAIKU}_MODEL` mapped to Go models;
- your own `ANTHROPIC_CUSTOM_HEADERS` not passed on, because it is meant for Anthropic and
  often carries a gateway token. Headers meant for Go go in `CLAUDE_GO_CUSTOM_HEADERS`;
- `CLAUDE_CODE_DISABLE_EXPERIMENTAL_BETAS=1` and `CLAUDE_CODE_ATTRIBUTION_HEADER=0`, so
  unknown betas don't cause errors and a per-request fingerprint doesn't defeat prefix caching;
- `CLAUDE_CONFIG_DIR` set to `~/.claude-go` (or `CLAUDE_GO_CONFIG_DIR`), and `CLAUDE_GO=1`
  for statuslines and hooks;
- commit and PR attribution that names claude-go and the Go model the session started on
  (`Generated-by: claude-go 0.2.1 (Claude Code on OpenCode Go; session started on glm-5.3)`).
  Claude Code's default, `Co-Authored-By: Claude Code <noreply@anthropic.com>`, would send
  anyone tracing a bad change to the wrong model.

## Guardrails

Claude Code's defaults assume a Claude model is driving it, and some of them hand safety
decisions to that model. Under claude-go the model is a Go model, so
`config/claude-settings.json` overrides those defaults for every claude-go session.
`bin/claude-go` passes the file with `--settings`. Flag settings outrank
`~/.claude-go/settings.json` and a repository's `.claude/settings*.json`, so neither can
switch these back. Claude Code keeps only the last `--settings` it is given, so `claude-go`
refuses one of your own, which would drop the guardrails. Put personal settings in
`~/.claude-go/settings.json`, and to change a guardrail, edit the file in your clone.

- **`/model` is limited to the enabled models** (`availableModels`, `modelPicker`).
  `claude-go` writes both settings from the model table when a session starts, so the picker
  shows the enabled Go models in place of Claude Code's own lineup, and a switch to a model
  that trains on requests is refused. Three limits apply:
  - Claude Code adds to the list any `availableModels` entry in `~/.claude-go/settings.json`
    or in a repository's `.claude/settings.json`.
  - Claude Code reads an entry as a prefix, so a listed `x` also allows `x-free`. `claude-go`
    therefore leaves an enabled model out of `/model` when a disabled model's id begins with
    its id and a hyphen. Such a model still works as a tier or with `--model`, and in that
    session its disabled sibling can be picked.
  - The list is written when a session starts. After Go adds a model, run
    `claude-go-ctl models` and start a new session. With no model table (Go's list could not
    be fetched), `/model` is not limited.
- **Auto mode is off** (`permissions.disableAutoMode`). Auto mode lets a classifier approve
  tool calls in your place, and Claude Code runs that classifier on the sonnet-tier model,
  which is `CLAUDE_GO_SONNET_MODEL` here. Claude Code 2.1.288 was seen to start `-p` runs in
  auto mode with a new `~/.claude-go`, which is why the setting exists. Sessions start in the
  ask-before-acting mode, and `claude-go` refuses `--permission-mode auto`.
- **Bypass mode is off** (`permissions.disableBypassPermissionsMode`). Under bypass mode,
  a Go model runs every command without asking. With the setting alone, Claude Code would
  fall back to prompting without saying so when asked for bypass mode, which hangs an
  unattended run. `claude-go` therefore refuses `--dangerously-skip-permissions`,
  `--allow-dangerously-skip-permissions` and `--permission-mode bypassPermissions` itself. For
  unattended runs, use `--permission-mode dontAsk` and list what the session may do under
  `permissions.allow` in `~/.claude-go/settings.json`. Anything else is denied, apart from
  Claude Code's built-in read-only commands (see the Bash sandbox), and the session never
  waits on a prompt. A headless run whose tool call was denied still exits 0, so check its
  output, not only its status.
- **Hooks stay on** (`disableAllHooks: false`), so a cloned repository's settings cannot
  switch off your hooks.

### The Bash sandbox

Bash runs in Claude Code's sandbox (`sandbox`), which contains the commands you approve,
including scripts whose contents Claude Code cannot inspect, such as `npm test`. A sandboxed
command can write inside the working directory but not elsewhere in your home directory, and
not to `~/.claude`, claude-go's Claude Code config dir, the key file or this checkout's `bin`,
`lib`, `config`, `scripts` and `claude`. It cannot read the key file, and it does not see
`ANTHROPIC_AUTH_TOKEN`, `CLAUDE_CODE_OAUTH_TOKEN`, `OPENCODE_GO_API_KEY` or
`LITELLM_MASTER_KEY`. Network access needs approval per host; allow hosts with
`sandbox.network.allowedDomains` in `~/.claude-go/settings.json`.

A sandboxed command still needs permission (`autoAllowBashIfSandboxed: false`), where Claude
Code's default allows every sandboxed command. Only its built-in read-only commands, such as
`ls`, run without a rule, and they run inside the sandbox. The model cannot opt a command out
of the sandbox either (`allowUnsandboxedCommands: false`). Under Claude Code's default it
could, and would then run an allowed command unsandboxed without a prompt.

List commands that cannot work sandboxed, such as `docker` or a Slurm client, under
`sandbox.excludedCommands` in `~/.claude-go/settings.json`. They still ask for permission
unless `permissions.allow` lists them. Claude Code ignores the entries in a project's
`.claude/settings*.json` while `allowUnsandboxedCommands` is false, so a project cannot exempt
its own commands. A call leaves the sandbox only when every command in it matches an entry
and it has no `cd`, `$(...)` or redirect to a file, so `sinfo -h 2>/dev/null` runs sandboxed.

On Linux the sandbox needs `bubblewrap` and `socat`. Without them Claude Code warns and runs
Bash unsandboxed, and `claude-go-ctl doctor` flags it.

### The mandatory skill

`claude/plugins/claude-go` is loaded into every session with `--plugin-dir`. Normally the
model decides whether to load a skill, and a model that is drifting from its instructions is
the one least likely to, so the plugin's SessionStart hook puts the full text of
`skills/claude-go/SKILL.md` in front of the model at startup and again after compaction.
Resumed sessions keep it in their history. The rules cover following CLAUDE.md, treating
permission denials as final, stopping before destructive or outward-facing actions, keeping
secrets, checking and honestly reporting its own work, and writing to the path it means to
(one absolute path per file, read back after each write). Edit SKILL.md to change them.
`claude-go` refuses `--bare` and `--safe-mode`, and `CLAUDE_CODE_SIMPLE` /
`CLAUDE_CODE_SAFE_MODE` in the environment, because each switches off hooks, plugins and
CLAUDE.md.

### The destructive-command guard

`claude/plugins/claude-go-guard` adds a PreToolUse hook (`hooks/guard.py`) that answers "ask"
for Bash commands that destroy work or rewrite shared history, so a person must approve them
even where an allow rule, `acceptEdits` or `dontAsk` would let them run. Headless runs refuse
them and tell the model why. Claude Code already asks before `rm -rf` outside the repo, but
with an allow rule such as `Bash(git:*)` it runs `git reset --hard`, `git checkout -- .`,
`git clean -fdx` and `git push --force` unasked. The guard covers those, plus `rm -r` of the
whole repo or anything outside it, `find -delete` outside it, recursive `chmod`/`chown` of the
home directory, `curl | sh`, `dd` onto devices and `mkfs`. It catches mistakes but is not a
security boundary, because an obfuscated command can get past any parser. Commands it cannot
parse go to a person, and so does every Bash command when `python3` is missing.

## Security

- **What holds the key.** `~/.config/claude-go/env`, mode 600. `claude-go` warns when other
  users can read it. When Claude Code needs the key, it runs `lib/go-key.sh` (the
  `apiKeyHelper` in `config/claude-settings.json`), which reads `OPENCODE_GO_API_KEY` from the
  env file and prints it. `claude-go-ctl test` and `doctor` pass the key to `curl` on standard
  input. It is never in a process's arguments, and never in Claude Code's environment. A
  session cannot change `lib/go-key.sh`, because neither the model's file tools nor a
  sandboxed command can write to `lib/`.
- **What can read it.** Your own user, outside a session. Inside a session, the model's
  Read, Edit and Write tools are denied the key file, and sandboxed Bash commands can neither
  read the file nor see `OPENCODE_GO_API_KEY`. A command that runs outside the sandbox (an
  entry in `sandbox.excludedCommands`, or every command on Linux without bubblewrap) runs as
  you and can read the file.
- **What else reaches Go.** Only the Go key. An Anthropic key, token or custom header in your
  shell is dropped before Claude Code starts (How it works names the variables).

## Maintenance

The model table follows Go's live list (see Configuration), so new and retired Go models need
no edit. If Go retires a model one of your tiers uses, `claude-go` refuses to start and names
the tier. Set another model for it in `~/.config/claude-go/env`. If a default tier's model
was retired, change the default in `lib/common.sh`; `test/release.sh` then points at the two
places that repeat it, and checks that each default is enabled in
`test/fixtures/go-models.json`, a saved copy of Go's list.

On a new machine, follow Quick start; only the key is entered there. To update a clone, run
`claude-go-ctl update` (see Daily use).

## Upgrading from the 0.1.0 proxy install

0.1.0 ran a local LiteLLM proxy. Stop it with the old version's `claude-go-ctl stop` before
you pull. 0.1.0's `claude-go-ctl update` expects the LiteLLM files that the pull deletes, so
update with `git pull --ff-only` in your clone, then run `claude-go-ctl doctor`. Doctor warns
about the files the proxy left in `~/.local/state/claude-go` until you delete them, as
`uninstall.sh` does before it removes anything, and `uv tool uninstall litellm` removes the
old LiteLLM. If you pulled before stopping the proxy, stop the process whose id 0.1.0 wrote to
`~/.local/state/claude-go/proxy.pid` before you delete that file. claude-go ignores the
`LITELLM_MASTER_KEY` and `CLAUDE_GO_PORT` lines of an old env file; delete them.

## Testing

The tests need no Go key and no network access to Go, because `test/mock_go.py` stands in for it.
`test/all.sh [hermetic|claude]` runs a tier of them and names the ones that failed. A test
that skips counts as a failure there.

The `hermetic` tier needs only bash, curl, git and python3:

- `test/launcher.sh` runs `bin/claude-go` and `bin/claude-go-ctl` against a fake `claude`
  and the mock Go. It checks the environment Claude Code gets, every refusal, the model check
  and table refresh, and each `claude-go-ctl` command. Run it after any change to
  `bin/claude-go`, `bin/claude-go-ctl` or `lib/common.sh`.
- `test/catalog.sh` runs `scripts/models-table.py` on a saved copy of Go's model list. Each
  kind of model must get the right row, and an answer that is not a model list must change
  nothing.
- `test/release.sh` holds the version equal in `VERSION`, both plugin manifests and
  `CHANGELOG.md`, and the default tiers equal in `lib/common.sh`, `config/env.example` and
  this README. It checks that each default tier and each model an example names is enabled,
  and that every test is in a tier.
- `test/secrets.sh` checks that the key never appears in any process's arguments during
  `claude-go-ctl doctor`, `claude-go-ctl test` and a `claude-go` run, and round-trips a key
  containing `' & | \ $ ;` and spaces through `install.sh` and `lib/go-key.sh`.
- `test/uninstall.sh` runs `install.sh` and `uninstall.sh` in a throwaway HOME. It checks
  that `--purge` never deletes a home directory or `~/.claude`.

The `claude` tier adds Claude Code (and bubblewrap and socat on Linux), and runs the real
Claude Code through `bin/claude-go` against the mock Go:

- `test/direct.sh` checks what reaches Go on every request, whatever its method (the path,
  the Go key and no Anthropic token, the headers and the models), and that a command the
  session runs does not see the key.
- `test/settings.sh` checks the guardrails, which also catches a Claude Code upgrade that
  renames a setting. Run it after any change to `config/claude-settings.json` and after
  upgrading Claude Code. `test/bypass.sh` does the same for bypass mode and the `dontAsk`
  mode that the Gas Town preset uses.
- `test/instructions.sh` answers "does claude-go read my instructions?" in fresh
  repositories. It checks that `CLAUDE.md`, its `@imports`, `.claude/CLAUDE.md`,
  `CLAUDE.local.md`, `AGENTS.md` (when there is no `CLAUDE.md`), a nested `CLAUDE.md` once
  the model works in that directory, and `~/.claude-go/CLAUDE.md` all reach the model. It
  also checks that plain claude's `~/.claude/CLAUDE.md` does not, unless it is linked.
- `test/excluded.sh` checks that `sandbox.excludedCommands` in `~/.claude-go/settings.json`
  still takes a command out of the sandbox under `allowUnsandboxedCommands: false`, that a
  project's list does not, and that an excluded command still needs permission.
- `test/guard.sh`, `test/skill.sh`, `test/sandbox.sh`, `test/deny.sh` and
  `test/attribution.sh` cover the guard, the mandatory skill, the sandbox, the deny rules
  and the attribution.

Run the `claude` tier from an ordinary shell. Inside a Claude Code session the tests'
throwaway directories land in Claude Code's own temporary directory, where its sandbox
behaves differently, so the tests refuse to start there.

## Releases and CI

`pixi.toml` and `pixi.lock` pin the tools the checks use (shellcheck, actionlint, Python):
`pixi run lint`, `pixi run test` (the `hermetic` tier), `pixi run test-claude` (the
`claude` tier). claude-go itself does not need pixi.

`.github/workflows/ci.yml` runs on every pull request and every push to `main`, and when
started by hand, on Ubuntu 24.04 and macOS 15. One job runs the lint and the `hermetic`
tier in the pixi environment. The other starts from a machine with no Claude Code, installs
it, runs `./install.sh --yes` with a placeholder key, and runs the `claude` tier. No real Go
key is used.

The version is the `VERSION` file. To release, bump it in `VERSION` and both
`claude/plugins/*/.claude-plugin/plugin.json`, and move the *Unreleased* notes of
`CHANGELOG.md` under that version. A release needs a person. Once that commit is merged to
`main`, run `gh workflow run ci.yml --ref main`. When that run passes,
`.github/workflows/release.yml` gives the tag `v<version>` to the commit that run was on,
which is the head of `main` when you dispatch it, and publishes that section as the release
notes. Runs started by a push or a pull request never release.

## Limitations

- **Server-side Anthropic tools** such as Claude Code's web search run on Anthropic's API and
  are not available through Go models. Local tools (Bash, Read, Edit, Grep, WebFetch...) work.
- **Go translates for most models.** Claude Code sends every request as Messages, and Go
  translates it for a model that speaks another API. What survives that translation is up to
  Go. If one model misbehaves where others work, try a model of another family.
- **Context windows.** Claude Code does not know a Go model's window. It assumes 1M
  tokens and says so at the start of each run (`Claude Code doesn't recognize the model`).
  In `-p` mode it prints `[claude-code:unrecognized_model]` for non-Anthropic model IDs,
  which is informational only. Most Go models have a 1M window. For one that does not, export
  `CLAUDE_CODE_MAX_CONTEXT_TOKENS=<tokens>` before `claude-go`, which also ends the notice,
  or set `CLAUDE_GO_COMPACT_WINDOW` to compact earlier.
- **Privacy differs by model.** Models that train on your prompts (the "Contributor"
  models) and free-tier models are disabled in the model table. `claude-go` refuses them as
  a tier or `--model`, and Claude Code refuses them for `/model` inside a session unless a
  settings file adds them to `availableModels` (see Guardrails), so look for that key in a
  repository's `.claude/settings.json` before you trust the folder.
  `claude-go-ctl models` says which models Go serves with zero
  data retention. Go's privacy table gives the retention period of the others. Check it
  before sending proprietary code.

## Troubleshooting

| symptom | fix |
|---|---|
| `... is not a model OpenCode Go lists` | a typo, or Go retired that model. `claude-go-ctl models` lists what Go serves: set the tier in `~/.config/claude-go/env`, or `claude-go-ctl update` for the current defaults |
| `... is listed by OpenCode Go but disabled in claude-go` | Go marks that model as training on requests or as free tier: pick another model |
| `Model ... isn't included in OpenCode Go` | Go retired a model you picked with `/model` inside a session: pick another |
| `This OpenCode Go model is hosted outside Europe and the United States` | your Go workspace blocks that model's hosting region: an owner can allow it in the Go console, or pick another model |
| `rejected the key (HTTP 401)` from `claude-go-ctl doctor`, or 401 in a session | wrong Go key: edit `~/.config/claude-go/env`, then start `claude-go` again |
| `OPENCODE_GO_API_KEY missing from ...` | the key is read only from the env file, not from your shell: put it in `~/.config/claude-go/env` |
| `OPENCODE_GO_BASE=... is Go's old base URL` | delete the `OPENCODE_GO_BASE` line from `~/.config/claude-go/env` |
| `warning: no model table, so the models this session uses are not checked` | Go's model list could not be fetched: `claude-go-ctl models` says why |
| `bubblewrap cannot build a sandbox here` from `claude-go-ctl doctor` | Bash would run unsandboxed: on Ubuntu 23.10 and later, install an AppArmor profile for bubblewrap or set `kernel.apparmor_restrict_unprivileged_userns=0` |
| `cannot put a path containing " \ \| & or ' into claude-go's settings` | move the clone, the env file or `CLAUDE_GO_CONFIG_DIR` to a path without those characters |
| 429 / usage limit | Go quota for that model is exhausted; switch model or wait for the 5-hour window |
| one model fails, others work | `claude-go-ctl test <model>` for the raw error; try a model of another family |

## Uninstall

`./uninstall.sh` removes the `claude-go` and `claude-go-ctl` links and keeps your key and
sessions. `./uninstall.sh --purge` also deletes `~/.config/claude-go` (the key),
`~/.local/state/claude-go` (the model table) and `~/.claude-go` (sessions). It refuses to
delete a home directory or `~/.claude`.

## Repository layout

```
bin/claude-go          launcher (execs claude with Go's endpoint and the guardrails)
bin/claude-go-ctl      management CLI
lib/common.sh          shared shell helpers (config, model table, settings layer)
lib/go-key.sh          Claude Code's apiKeyHelper: prints the key from the env file
config/env.example     template for ~/.config/claude-go/env
config/claude-settings.json  guardrails passed to every session with --settings
claude/plugins/        plugins loaded into every session (claude-go: the mandatory skill;
                       claude-go-guard: destructive commands)
scripts/models-table.py  Go's model list -> the model table
scripts/model-settings.py  the model table -> the settings that limit /model
scripts/lint.sh        shellcheck and actionlint (pixi run lint)
pixi.toml, pixi.lock   the tools the checks run with
.github/workflows/     ci.yml (Linux and macOS), release.yml (tags VERSION once CI passes)
CHANGELOG.md           what each release changed
LICENSE                MIT
test/all.sh            runs a tier of the tests below: hermetic or claude
test/tiers             the tests each tier of test/all.sh runs
test/mock_go.py        stand-in for OpenCode Go (Messages, the model list, tool calls)
test/fixtures/         Go's model list as served on 2026-12-16, cut to the fields used
test/launcher.sh       bin/claude-go and claude-go-ctl (fake Claude Code + mock Go)
test/catalog.sh        Go's model list -> the model table
test/release.sh        version, default tiers and example models agree with their sources;
                       every test is in a tier
test/secrets.sh        the key never appears in process arguments
test/uninstall.sh      install and uninstall in a throwaway HOME
test/direct.sh         what a real Claude Code sends to Go
test/instructions.sh   which instruction files reach the model (real Claude Code)
test/settings.sh       guardrails (real Claude Code)
test/bypass.sh         bypass mode stays off; dontAsk preset (real Claude Code)
test/skill.sh          the mandatory claude-go skill reaches the model (real Claude Code)
test/guard.sh          destructive-command guard: decision table + real Claude Code
test/sandbox.sh        the Bash sandbox contains an allowed script (real Claude Code)
test/deny.sh           file tools cannot touch the key file or guardrails (real Claude Code)
test/attribution.sh    commit/PR attribution names claude-go and the model (real Claude Code)
test/excluded.sh       sandbox.excludedCommands under strict mode (real Claude Code)
test/claude_harness.sh shared harness for the real-Claude-Code tests
test/realclaude.sh     work directory and timeout for the tests that run Claude Code
install.sh / uninstall.sh   (uninstall.sh --purge also deletes the key, the model table and sessions)
```

## Licence

claude-go is released under the MIT licence (`LICENSE`).
