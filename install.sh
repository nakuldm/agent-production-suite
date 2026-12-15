#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

TOOL=""
MODE=""
SCOPE=""
OPENCODE_V1=false

usage() {
  cat <<'EOF'
Agent Production Suite Installer (OpenCode & Claude Code)

Usage:
  ./install.sh [options]

Options:
  --tool  opencode|claude       Target coding agent CLI
  --mode  autonomous|interactive Pipeline mode
  --scope global|project        Install globally (~/) or in current project (./)
  --v1                          OpenCode v1 compatibility (uses agent/ instead of agents/)
  -h, --help                    Show this help message

Examples:
  ./install.sh --tool opencode --mode autonomous --scope project
  ./install.sh --tool claude --mode interactive --scope global
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --tool)  TOOL="${2:-}"; shift 2 ;;
    --mode)  MODE="${2:-}"; shift 2 ;;
    --scope) SCOPE="${2:-}"; shift 2 ;;
    --v1)    OPENCODE_V1=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

# Interactive prompts when flags are omitted
if [[ -z "$TOOL" ]]; then
  echo "Select target tool:"
  echo "  1) OpenCode"
  echo "  2) Claude Code"
  read -r -p "Choice [1/2]: " c
  case "$c" in
    1) TOOL="opencode" ;;
    2) TOOL="claude" ;;
    *) echo "Invalid choice." >&2; exit 1 ;;
  esac
fi

if [[ -z "$MODE" ]]; then
  echo "Select suite mode:"
  echo "  1) Autonomous Orchestrator (one prompt -> full app)"
  echo "  2) Interactive Step-by-Step (verify each stage before proceeding)"
  read -r -p "Choice [1/2]: " c
  case "$c" in
    1) MODE="autonomous" ;;
    2) MODE="interactive" ;;
    *) echo "Invalid choice." >&2; exit 1 ;;
  esac
fi

if [[ -z "$SCOPE" ]]; then
  echo "Select install scope:"
  echo "  1) Project (current directory)"
  echo "  2) Global (all projects)"
  read -r -p "Choice [1/2]: " c
  case "$c" in
    1) SCOPE="project" ;;
    2) SCOPE="global" ;;
    *) echo "Invalid choice." >&2; exit 1 ;;
  esac
fi

case "$MODE" in
  autonomous)  MODE_DIR="01-autonomous-orchestrator" ;;
  interactive) MODE_DIR="02-interactive-suite" ;;
  *) echo "Invalid --mode: $MODE (use autonomous or interactive)" >&2; exit 1 ;;
esac

backup_if_exists() {
  local target="$1"
  if [[ -f "$target" ]]; then
    local bak="${target}.bak.$(date +%Y%m%d%H%M%S)"
    cp "$target" "$bak"
    echo "Backed up existing $(basename "$target") -> $bak"
  fi
}

if [[ "$TOOL" == "opencode" ]]; then
  SRC="$SCRIPT_DIR/opencode/$MODE_DIR"
  if [[ "$SCOPE" == "global" ]]; then
    DEST_DIR="$HOME/.config/opencode"
    CONFIG_DEST="$HOME/.config/opencode/opencode.json"
  elif [[ "$SCOPE" == "project" ]]; then
    DEST_DIR="$PWD/.opencode"
    CONFIG_DEST="$PWD/opencode.json"
  else
    echo "Invalid --scope: $SCOPE (use global or project)" >&2; exit 1
  fi

  AGENT_SUBDIR="agents"
  if [[ "$OPENCODE_V1" == true ]]; then
    AGENT_SUBDIR="agent"
  fi

  mkdir -p "$DEST_DIR/$AGENT_SUBDIR"
  cp -R "$SRC/.opencode/agents/." "$DEST_DIR/$AGENT_SUBDIR/"

  if [[ -d "$SRC/.opencode/commands" ]]; then
    mkdir -p "$DEST_DIR/commands"
    cp -R "$SRC/.opencode/commands/." "$DEST_DIR/commands/"
  fi

  backup_if_exists "$CONFIG_DEST"
  cp "$SRC/opencode.json" "$CONFIG_DEST"

  echo ""
  echo "Installed OpenCode ($MODE) to: $DEST_DIR"
  if [[ "$MODE" == "autonomous" ]]; then
    echo "Start OpenCode and prompt the 'orchestrator' agent with your app idea."
  else
    echo "Start OpenCode and use Tab to switch agents, or run /01-plan <idea>."
  fi

elif [[ "$TOOL" == "claude" ]]; then
  SRC="$SCRIPT_DIR/claude-code/$MODE_DIR/.claude"
  if [[ "$SCOPE" == "global" ]]; then
    DEST_DIR="$HOME/.claude"
  elif [[ "$SCOPE" == "project" ]]; then
    DEST_DIR="$PWD/.claude"
  else
    echo "Invalid --scope: $SCOPE (use global or project)" >&2; exit 1
  fi

  mkdir -p "$DEST_DIR/agents" "$DEST_DIR/commands"
  cp -R "$SRC/agents/." "$DEST_DIR/agents/"
  cp -R "$SRC/commands/." "$DEST_DIR/commands/"

  backup_if_exists "$DEST_DIR/settings.json"
  cp "$SRC/settings.json" "$DEST_DIR/settings.json"

  echo ""
  echo "Installed Claude Code ($MODE) to: $DEST_DIR"
  if [[ "$MODE" == "autonomous" ]]; then
    echo "Start Claude Code and run: /orchestrate <your app idea>"
  else
    echo "Start Claude Code and run: /01-plan <your app idea>"
  fi

else
  echo "Invalid --tool: $TOOL (use opencode or claude)" >&2; exit 1
fi
