# Onboarding a claude-go agent to cradle experiments (2026-11-01)

A claude-go session in `~/code/projects/compchem/2026-11-01-mace-patrick-demo` could not set up
a cradle MD run. The diagnosis is that directory's `docs/blockers-diagnosis.md`. This plan
covers the claude-go side; the cradle side (K1-K6) is the library's.

## G1 Library read-only, GPU hidden in the sandbox

Correct for a restricted agent. No change. The library steps that needed a write or a GPU
(`pixi install -e cueq`, a frozen worktree in the library's `.git`) leave the agent's path on
the cradle side (K3, K4). Granting `allowWrite` on the library is rejected.

## G2 Slurm and the GPUs unreachable

Cause: `config/claude-settings.json` sets `sandbox.allowUnsandboxedCommands: false` (strict
mode), and under strict mode Claude Code **ignores** a project's `sandbox.excludedCommands`
(its own message: "excludedCommands restricted to trusted settings tiers"). The library's
`.claude/settings.json` would not have helped even with the agent in the library, and a
`.claude/settings.json` shipped in an experiment template (K2) will not either.

Change, in `~/.claude-go/settings.json` (machine-specific: Slurm and the GPUs are this
machine's; the repo's generic config stays as it is):

- `sandbox.excludedCommands`: `sinfo *`, `squeue *`, `scontrol show *`, `nvidia-smi *`,
  `sbatch *`, `srun *`, `salloc *`, `scancel *`, `scripts/cradle.sh *`, `bash scripts/cradle.sh *`.
- `permissions.allow`: the four read-only queries, and `scripts/cradle.sh` /
  `bash scripts/cradle.sh` with `jobs list`, `jobs dead`, `status`, `runs`, `chain`,
  `protocols`, `presets lint`.
- `permissions.ask`: `sbatch`, `srun`, `salloc`, `scancel`. Everything else under the wrapper
  (`md`, `run`, `converge`, `analyse`, `validate-mlip`, `combine`, `judge-timestep`,
  `jobs cancel|retry|reconcile`, `init`, `presets bump`) is unlisted, so it asks, and a
  headless `dontAsk` run refuses it. Excluded, an approved submission can reach slurmctld.

Repo change: `test/excluded.sh` pins the behaviour against the installed Claude Code; README
states it.

Test: `test/excluded.sh` (fake proxy); a fake-proxy run of the real rules on the real
commands; one real claude-go `-p --permission-mode dontAsk` run in the demo directory.

## G3 The model wrote one file to two paths

Change: a short section 6 in the mandatory skill (`claude/plugins/claude-go/skills/claude-go/SKILL.md`):
one absolute path per file, read back the same path, no unnamed directories, check for a path
mismatch before blaming the tool, and recognise sandbox errors (including that an exempted
command must run without `cd`, `$(...)` or a file redirect).

Test: `test/skill.sh` (the full text reaches the model); one real claude-go run that writes
and reads back a scratch file under the demo's `001-.../`, then deletes it.

## G4 cradle's skills never loaded

The library's `k1-k4-agent-onboarding` branch merged into its local main as `db09882` on
2026-11-01, so the install commands below now apply. Before that, the checkout was passed per run:
`claude-go --plugin-dir <worktree> ...` (claude-go passes it through, beside its own). Tested:
the session lists all ten `comp-chem-cradle:*` skills and loads `mlip-md`. After the merge,
with Patrick's go-ahead:

    CLAUDE_CONFIG_DIR=~/.claude-go claude plugin marketplace add /home/patrick/code/library/comp-chem-cradle
    CLAUDE_CONFIG_DIR=~/.claude-go claude plugin install comp-chem-cradle@comp-chem-cradle

Headless onboarding finding: Claude Code asks for every `cp` with flags ("cp with flags
requires manual approval to ensure path safety"), whatever the allow rules say, so a `dontAsk`
run cannot copy the project template with `cp -r`; an interactive session asks once.

## M1 pixi not on a non-interactive PATH

`~/.bashrc` returns at lines 6-8 for non-interactive shells before line 145 exports
`~/.pixi/bin`. Proposal for Patrick (dotfiles are not edited here): move that export above
the guard, or into `~/.profile`.
