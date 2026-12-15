# Agent Production Suite (OpenCode & Claude Code)

A production-grade multi-agent software engineering suite compatible with both **OpenCode** and **Claude Code**. It takes a product idea from 7-competitor market research and locked technical architecture all the way through premium UI design, backend & frontend implementation, parallel dual-track QA, DevOps verification, and secret-scanned GitHub publishing.

## Two Ready-to-Use Modes

1. **Autonomous Orchestrator (`01-autonomous-orchestrator`)** — Give one prompt; the orchestrator delegates through every specialist stage, runs `qa-engineer` + `qa-mini` simultaneously in parallel, loops critical fixes (capped at 2 passes), verifies the production build, and pauses to ask your permission before pushing to GitHub.
2. **Interactive Step-by-Step Suite (`02-interactive-suite`)** — Run one stage at a time, inspect every artifact in `.suite/`, request changes, and proceed only when satisfied.

## Pipeline & Shared `.suite/` Workspace

| Phase | Agent | Output Artifact |
| :--- | :--- | :--- |
| 1 | Product Manager & Tech Architect | `.suite/01-prd.md`, `.suite/02-architecture.md` |
| 2 | Principal UX/UI Designer | `.suite/03-design-system.md` |
| 3 | Staff Backend Engineer | Backend code + tests + `.suite/04-backend-handoff.md` |
| 4 | Staff Frontend Engineer | Premium UI wired to APIs + `.suite/05-frontend-handoff.md` |
| 5 | QA Engineer + QA Mini *(parallel)* | `.suite/06-qa-deep-report.md`, `.suite/06-qa-mini-report.md` |
| 6 | DevOps & Release Engineer | CI/CD + `.suite/07-devops-report.md` + GitHub prompt |
| 7 | Repo Builder *(on user approval)* | Secret scan, `.gitignore`, `README.md`, GitHub push |

## Quick Install

Clone this repository and run `./install.sh`:

```bash
git clone https://github.com/nakuldm/agent-production-suite.git
cd agent-production-suite

# Interactive installer (prompts for tool, mode, and scope)
./install.sh

# Or pass flags directly:
./install.sh --tool opencode --mode autonomous --scope project
./install.sh --tool opencode --mode interactive --scope global
./install.sh --tool claude --mode autonomous --scope project
./install.sh --tool claude --mode interactive --scope global
```

> **OpenCode v1 note**: If your OpenCode build expects `.opencode/agent/` (singular) instead of `.opencode/agents/`, add `--v1` to `./install.sh`.

### Installer flags

| Flag | Effect |
| :--- | :--- |
| `--tool opencode\|claude` | Target CLI |
| `--mode autonomous\|interactive` | Which suite to install |
| `--scope global\|project` | `~/.config/opencode` / `~/.claude` vs. the current project |
| `--v1` | OpenCode v1 layout (`.opencode/agent/` instead of `.opencode/agents/`) |
| `--force-config` | Replace the config file with the suite template instead of merging |
| `--skip-config` | Never touch the config file at all |

### Your config is safe

The installer **merges** into an existing config rather than replacing it. Your
providers, models, agent map, compaction settings and permission rules are all
preserved; only the suite's own additions are written. A timestamped
`opencode.json.bak.<YYYYMMDDHHMMSS>` backup is created before any change.

Concretely, on an existing `~/.config/opencode/opencode.json`:

- every existing top-level key is kept exactly as it was;
- `default_agent` is added only if you did not already set one (and is updated
  when switching between the two suite modes);
- permission rules are merged per-rule — a template rule is **skipped** when
  you already have a rule covering that command family, so your own
  `"git push --force *": "deny"` is never weakened by the template's
  `"git push*": "ask"`;
- if the target file is not valid JSON, or no JSON runtime (`python3`,
  `python` or `node`) is available, the file is left completely untouched.

The merge is idempotent — running the installer twice changes nothing the
second time.

## Usage

### OpenCode
- **Autonomous**: Launch OpenCode and prompt the default `orchestrator` agent with your app idea.
- **Interactive**: Press `Tab` to switch between `01-product-manager` → `08-repo-builder`, or run `/01-plan <idea>` through `/07-publish`.
- **Faster Parallel QA**: Uncomment `model:` in `qa-mini.md` / `06-qa-mini.md` to route `qa-mini` to a fast, low-cost model.

### Claude Code
- **Autonomous**: Launch Claude Code and run `/orchestrate <your app idea>`.
- **Interactive**: Run `/01-plan <your app idea>`, review `.suite/`, then continue with `/02-design`, `/03-backend`, `/04-frontend`, `/05-qa`, `/06-devops`, and `/07-publish`.
- **Faster Parallel QA**: `qa-mini` is pre-configured with `model: haiku` so it runs fast and cheaply alongside `qa-engineer`.

## Built-In Safety Guardrails
- Planning and design agents cannot run shell commands.
- Engineering, QA, and DevOps agents cannot push to GitHub.
- `repo-builder` runs an automated regex secret scan (blocking `.env`, API keys, private keys, and credentials) and enforces a confirmation gate on `git push*` and `gh repo create*`.
