# Commands that cannot run sandboxed, and one file written to two paths (2026-11-01)

A claude-go session set to work in a project that submits jobs to Slurm could not reach the
scheduler, and wrote one file to two paths. This note records the two changes that followed.

## Commands that cannot work sandboxed

Cause: `config/claude-settings.json` sets `sandbox.allowUnsandboxedCommands: false` (strict
mode), and under strict mode Claude Code ignores a project's `sandbox.excludedCommands`
(its own message: "excludedCommands restricted to trusted settings tiers"). A
`.claude/settings.json` in the project, or in a template the project was made from, does not
help.

Change, in `~/.claude-go/settings.json` (machine-specific: the scheduler and the GPUs are the
machine's, and the repository's generic config stays as it is):

- `sandbox.excludedCommands`: the commands that need a socket the sandbox blocks, such as
  `sinfo *`, `squeue *`, `sbatch *`, `scancel *` and `nvidia-smi *`.
- `permissions.allow`: the read-only queries among them.
- `permissions.ask`: the ones that submit or cancel work. Anything unlisted asks, and a
  headless `dontAsk` run refuses it. Excluded, an approved submission can reach the scheduler.

Repo change: `test/excluded.sh` pins the behaviour against the installed Claude Code; README
states it.

## The model wrote one file to two paths

Change: section 6 of the mandatory skill (`claude/plugins/claude-go/skills/claude-go/SKILL.md`):
one absolute path per file, read back the same path, no unnamed directories, check for a path
mismatch before blaming the tool, and recognise sandbox errors (including that an exempted
command must run without `cd`, `$(...)` or a file redirect).

Test: `test/skill.sh` (the whole text reaches the model).

## `cp` with flags always asks

Claude Code asks for every `cp` with flags ("cp with flags requires manual approval to ensure
path safety"), whatever the allow rules say, so a `dontAsk` run cannot copy a directory with
`cp -r`; an interactive session asks once.
