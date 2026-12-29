# configure

**English** | [中文](README.zh-CN.md)

Versioned shell and dotfile configuration for multi-machine use (workstation, laptop, HPC cluster,
container, cloud). It provides a shared shell environment, deployment scripts, tool commands, agent
skills and runtime helpers.

## What is included

| Path | Purpose |
|---|---|
| `env.sh` | Main shell entry (sourced by `~/.zshrc` and `~/.bashrc`): PATH, LD_LIBRARY_PATH, locale, git aliases, common aliases |
| `bin/` | Tool scripts added to PATH; `agent.sh` and its `cl`/`op`/`co`/`cm`/`ops`/`cos`/`cms` links drive agent CLIs; `sh_init.sh` deploys dotfiles |
| `skills/` | Agent skill library, triggered by `{~skill-name}` (see [skills/AGENTS.md](skills/AGENTS.md)) |
| `lib/` | Versioned shell configuration, templates, requirements lists and `refer`-style submodule assets |
| `hooks/` `plugins/` `tools/` | Agent hook adapters, plugin index/installer and repository maintenance tools |
| `docs/` `logs/` `data/` | Reference documents, task logs and local runtime data |
| `refer/` | Read-only external references; Git reference libraries are submodules under `refer/git-rep/` |

## Quick start

Source the shared environment in `~/.bashrc` / `~/.zshrc`:

```bash
source ~/configure/env.sh
```

Deploy dotfiles (backups use a timestamp suffix; default is `-z`):

```bash
bin/sh_init.sh -b    # bashrc only
bin/sh_init.sh -z    # zshrc + oh-my-zsh
bin/sh_init.sh -a    # all
```

Install optional dependencies from the versioned lists when needed:

```bash
bash bin/apt_install.sh   # reads lib/requirements/apt.txt
bash bin/pip_install.sh   # reads lib/requirements/pip.txt
```

Launch agents through the unified launcher (providers `pay/go/cgo/zen/gt/tgo/dgo/cpa`, see
[bin/AGENTS.md](bin/AGENTS.md)):

```bash
cl          # Claude Code
op          # OpenCode
co          # Codex
cm          # Command Code
```

## Data boundary

`data/` is local runtime data only; Git tracks only `data/.gitignore`, `data/AGENTS.md` and
`data/README.md`. Runtime information goes to `AGENT_DATA_DIR` (default `<configure>/data`); scratch
files go to the current Git root's `data/tmp/` (never `/tmp` for anything that must survive a turn or
restart). Do not commit runtime data, caches or credentials.

## Validation

```bash
bash skills/form/scripts/form-audit.sh --root . --strict --quiet
bash skills/form/scripts/form-snapshot-verify.sh --quiet
bash tools/configure-check.sh
bash skills/form/scripts/form-data-tracking-check.sh --root . --quiet
```

Changes to shell scripts should also pass `bash -n <script>`; relevant targeted tests live next to
their scripts as `*.test.sh` or `*.test.py`.

## Documentation

- [AGENTS.md](AGENTS.md) — complete repository overview, loading chain, directory contract and rules
- [skills/AGENTS.md](skills/AGENTS.md) — skill index and shared execution contract
- [docs/AGENTS.md](docs/AGENTS.md) — reference documents and image assets
- [bin/AGENTS.md](bin/AGENTS.md) — launcher, dispatch and model catalog details
- [refer/git-rep/README.md](refer/git-rep/README.md) — read-only reference submodules

## License

MIT. See [LICENSE](LICENSE). Third-party notices and pinned upstream sources are recorded in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and `refer/git-rep/README.md`.

## For developers

Development material is kept out of the first screen:

- Top-level business directories are restricted to `bin/data/docs/hooks/lib/logs/plugins/refer/skills/tools`.
- Versioned environment configurations use `lib/<name>-v<YYYYMMDD>/`; do not edit old version directories.
- Skills are maintained in `skills/` (the authoritative source); `skills/AGENTS.md` tracks the skill table
  and shared contract. Form rules live in the `form 格式约定` section of [AGENTS.md](AGENTS.md).
- `refer/git-rep/**` submodules are read-only external content; analysis documents for them belong in
  `refer/git-rep/docs/`.
- Task logs are archived by the `log` skill under `logs/`, with the index in `logs/AGENTS.md`.
