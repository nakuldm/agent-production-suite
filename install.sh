#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

TOOL=""
MODE=""
SCOPE=""
OPENCODE_V1=false
FORCE_CONFIG=false
SKIP_CONFIG=false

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
  --force-config                Overwrite the target config file instead of merging into it
  --skip-config                 Never touch the target config file
  -h, --help                    Show this help message

Examples:
  ./install.sh --tool opencode --mode autonomous --scope project
  ./install.sh --tool claude --mode interactive --scope global

Config safety:
  By default this installer MERGES the suite defaults into an existing config file.
  It never removes or overwrites your existing settings (providers, models, agent
  maps, permission rules). A timestamped backup is written before any change.
  Use --force-config to replace the config outright, or --skip-config to leave it alone.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --tool)  TOOL="${2:-}"; shift 2 ;;
    --mode)  MODE="${2:-}"; shift 2 ;;
    --scope) SCOPE="${2:-}"; shift 2 ;;
    --v1)    OPENCODE_V1=true; shift ;;
    --force-config) FORCE_CONFIG=true; shift ;;
    --skip-config)  SKIP_CONFIG=true; shift ;;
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
    echo "  backup: $(basename "$target") -> $(basename "$bak")"
  fi
}

# ---------------------------------------------------------------------------
# Non-destructive config merging
#
# The suite ships a minimal config template (default_agent + permission gates).
# Blindly copying that over a user's config destroys their providers, models,
# agent maps and custom permission rules. Instead we merge:
#
#   * every existing top-level key is preserved
#   * existing values always win over template values
#   * missing template keys are added
#   * permission rule maps are merged per-rule; a template rule is skipped when
#     an existing rule already governs that command family (e.g. a user's
#     "git push --force *": deny is not weakened by the template's
#     "git push*": ask)
#   * permission lists are unioned
#   * default_agent is only set when absent or when it currently holds a value
#     owned by this suite (orchestrator / 01-product-manager), so switching
#     between the two modes keeps working and custom choices are respected
#
# If no JSON runtime is available, or the target file is not valid JSON, the
# target is left completely untouched.
# ---------------------------------------------------------------------------

MERGE_HELPER_DIR=""

cleanup() {
  if [[ -n "$MERGE_HELPER_DIR" && -d "$MERGE_HELPER_DIR" ]]; then
    rm -rf "$MERGE_HELPER_DIR"
  fi
}
trap cleanup EXIT

write_merge_helpers() {
  [[ -n "$MERGE_HELPER_DIR" ]] && return 0
  MERGE_HELPER_DIR="$(mktemp -d)"

  cat > "$MERGE_HELPER_DIR/merge.py" <<'PY'
import json
import sys
import collections

SUITE_DEFAULT_AGENTS = ("orchestrator", "01-product-manager")


def load(path):
    with open(path, "r", encoding="utf-8-sig") as handle:
        return json.load(handle, object_pairs_hook=collections.OrderedDict)


def prefix(pattern):
    for index, char in enumerate(pattern):
        if char in "*?":
            return pattern[:index]
    return pattern


def covered(existing, new_key):
    if not isinstance(new_key, str):
        return False
    new_prefix = prefix(new_key)
    for existing_key in existing:
        if not isinstance(existing_key, str) or existing_key == "*":
            continue
        existing_prefix = prefix(existing_key)
        if existing_prefix and (new_prefix.startswith(existing_prefix)
                                or existing_prefix.startswith(new_prefix)):
            return True
    return False


def merge_rules(existing, incoming):
    changed = False
    for key, value in incoming.items():
        if key in existing:
            current = existing[key]
            if isinstance(current, dict) and isinstance(value, dict):
                if merge_rules(current, value):
                    changed = True
            elif isinstance(current, list) and isinstance(value, list):
                for item in value:
                    if item not in current:
                        current.append(item)
                        changed = True
        else:
            if covered(existing, key):
                print("SKIPPED:" + key)
                continue
            existing[key] = value
            changed = True
            print("ADDED_RULE:" + key)
    return changed


def main():
    template_path, dest_path = sys.argv[1], sys.argv[2]
    try:
        template = load(template_path)
        dest = load(dest_path)
    except Exception as error:
        print("PARSE_ERROR:%s" % error)
        return 2
    if not isinstance(dest, dict) or not isinstance(template, dict):
        print("NOT_OBJECT")
        return 3

    changed = False

    suite_default = template.get("default_agent")
    if suite_default:
        current = dest.get("default_agent")
        if current is None:
            dest["default_agent"] = suite_default
            changed = True
            print("ADDED:default_agent=%s" % suite_default)
        elif current in SUITE_DEFAULT_AGENTS and current != suite_default:
            dest["default_agent"] = suite_default
            changed = True
            print("UPDATED:default_agent=%s -> %s" % (current, suite_default))
        elif current != suite_default:
            print("KEPT:default_agent=%s (custom value left untouched)" % current)

    for key in ("permission", "permissions"):
        if key not in template:
            continue
        if key not in dest:
            dest[key] = template[key]
            changed = True
            print("ADDED:%s" % key)
        elif isinstance(dest[key], dict) and isinstance(template[key], dict):
            if merge_rules(dest[key], template[key]):
                changed = True
                print("MERGED:%s" % key)

    for key, value in template.items():
        if key in ("default_agent", "permission", "permissions"):
            continue
        if key not in dest:
            dest[key] = value
            changed = True
            print("ADDED:%s" % key)

    if changed:
        with open(dest_path, "w", encoding="utf-8", newline="\n") as handle:
            json.dump(dest, handle, indent=2, ensure_ascii=False)
            handle.write("\n")

    print("STATUS:%s" % ("CHANGED" if changed else "UNCHANGED"))
    return 0


sys.exit(main())
PY

  cat > "$MERGE_HELPER_DIR/merge.js" <<'JS'
const fs = require("fs");

const SUITE_DEFAULT_AGENTS = ["orchestrator", "01-product-manager"];

function load(path) {
  let raw = fs.readFileSync(path, "utf8");
  if (raw.charCodeAt(0) === 0xfeff) raw = raw.slice(1);
  return JSON.parse(raw);
}

function prefix(pattern) {
  for (let i = 0; i < pattern.length; i++) {
    if (pattern[i] === "*" || pattern[i] === "?") return pattern.slice(0, i);
  }
  return pattern;
}

function covered(existing, newKey) {
  if (typeof newKey !== "string") return false;
  const newPrefix = prefix(newKey);
  for (const existingKey of Object.keys(existing)) {
    if (typeof existingKey !== "string" || existingKey === "*") continue;
    const existingPrefix = prefix(existingKey);
    if (existingPrefix && (newPrefix.startsWith(existingPrefix)
        || existingPrefix.startsWith(newPrefix))) return true;
  }
  return false;
}

function mergeRules(existing, incoming) {
  let changed = false;
  for (const key of Object.keys(incoming)) {
    const value = incoming[key];
    if (Object.prototype.hasOwnProperty.call(existing, key)) {
      const current = existing[key];
      const currentIsObject = current && typeof current === "object" && !Array.isArray(current);
      const valueIsObject = value && typeof value === "object" && !Array.isArray(value);
      if (currentIsObject && valueIsObject) {
        if (mergeRules(current, value)) changed = true;
      } else if (Array.isArray(current) && Array.isArray(value)) {
        for (const item of value) {
          if (!current.includes(item)) {
            current.push(item);
            changed = true;
          }
        }
      }
    } else {
      if (covered(existing, key)) {
        console.log("SKIPPED:" + key);
        continue;
      }
      existing[key] = value;
      changed = true;
      console.log("ADDED_RULE:" + key);
    }
  }
  return changed;
}

function main() {
  const templatePath = process.argv[2];
  const destPath = process.argv[3];
  let template;
  let dest;
  try {
    template = load(templatePath);
    dest = load(destPath);
  } catch (error) {
    console.log("PARSE_ERROR:" + error.message);
    process.exit(2);
  }
  if (typeof dest !== "object" || dest === null || Array.isArray(dest)
      || typeof template !== "object" || template === null || Array.isArray(template)) {
    console.log("NOT_OBJECT");
    process.exit(3);
  }

  let changed = false;

  const suiteDefault = template.default_agent;
  if (suiteDefault) {
    const current = dest.default_agent;
    if (current === undefined) {
      dest.default_agent = suiteDefault;
      changed = true;
      console.log("ADDED:default_agent=" + suiteDefault);
    } else if (SUITE_DEFAULT_AGENTS.includes(current) && current !== suiteDefault) {
      dest.default_agent = suiteDefault;
      changed = true;
      console.log("UPDATED:default_agent=" + current + " -> " + suiteDefault);
    } else if (current !== suiteDefault) {
      console.log("KEPT:default_agent=" + current + " (custom value left untouched)");
    }
  }

  for (const key of ["permission", "permissions"]) {
    if (!Object.prototype.hasOwnProperty.call(template, key)) continue;
    if (!Object.prototype.hasOwnProperty.call(dest, key)) {
      dest[key] = template[key];
      changed = true;
      console.log("ADDED:" + key);
    } else if (isPlainObject(dest[key]) && isPlainObject(template[key])) {
      if (mergeRules(dest[key], template[key])) {
        changed = true;
        console.log("MERGED:" + key);
      }
    }
  }

  for (const key of Object.keys(template)) {
    if (key === "default_agent" || key === "permission" || key === "permissions") continue;
    if (!Object.prototype.hasOwnProperty.call(dest, key)) {
      dest[key] = template[key];
      changed = true;
      console.log("ADDED:" + key);
    }
  }

  if (changed) {
    fs.writeFileSync(destPath, JSON.stringify(dest, null, 2) + "\n", "utf8");
  }

  console.log("STATUS:" + (changed ? "CHANGED" : "UNCHANGED"));
}

function isPlainObject(value) {
  return value && typeof value === "object" && !Array.isArray(value);
}

main();
JS
}

pick_json_runner() {
  if command -v python3 >/dev/null 2>&1 && python3 -c 'import json' >/dev/null 2>&1; then
    echo "python3"; return 0
  fi
  if command -v python >/dev/null 2>&1 && python -c 'import json' >/dev/null 2>&1; then
    echo "python"; return 0
  fi
  if command -v node >/dev/null 2>&1 && node -e 'JSON.parse("{}")' >/dev/null 2>&1; then
    echo "node"; return 0
  fi
  echo ""
}

# merge_config <template> <dest> <label>
merge_config() {
  local template="$1"
  local dest="$2"
  local label="$3"

  if [[ "$SKIP_CONFIG" == true ]]; then
    echo "Config: skipped -- $label left untouched: $dest"
    return 0
  fi

  if [[ ! -f "$dest" ]]; then
    cp "$template" "$dest"
    echo "Config: created $dest (no existing config found)"
    return 0
  fi

  if [[ "$FORCE_CONFIG" == true ]]; then
    backup_if_exists "$dest"
    cp "$template" "$dest"
    echo "Config: REPLACED $dest (--force-config)"
    return 0
  fi

  local runner
  runner="$(pick_json_runner)"
  if [[ -z "$runner" ]]; then
    echo "Config: WARNING - no JSON runtime (python3/python/node) found."
    echo "         Existing $dest left UNTOUCHED."
    echo "         Add the suite default manually if you want it:"
    echo '           "default_agent": "orchestrator"'
    return 0
  fi

  write_merge_helpers
  backup_if_exists "$dest"

  local output rc=0
  case "$runner" in
    python3) output="$(python3 "$MERGE_HELPER_DIR/merge.py" "$template" "$dest" 2>&1)" || rc=$? ;;
    python)  output="$(python  "$MERGE_HELPER_DIR/merge.py" "$template" "$dest" 2>&1)" || rc=$? ;;
    node)    output="$(node    "$MERGE_HELPER_DIR/merge.js" "$template" "$dest" 2>&1)" || rc=$? ;;
  esac

  if [[ $rc -ne 0 ]]; then
    echo "Config: WARNING - could not merge into $dest (invalid or unreadable JSON)."
    echo "         Existing file left UNTOUCHED."
    printf '%s\n' "$output" | sed 's/^/         /'
    return 0
  fi

  local details
  details="$(printf '%s\n' "$output" | grep -E '^(ADDED|UPDATED|MERGED|KEPT|SKIPPED)' || true)"
  if [[ -n "$details" ]]; then
    printf '%s\n' "$details" | sed 's/^/         /'
  fi

  if printf '%s\n' "$output" | grep -q '^STATUS:CHANGED'; then
    echo "Config: merged suite defaults into $dest"
    echo "         Existing settings (providers, models, agents, permissions) preserved."
  else
    echo "Config: already up to date - $dest unchanged"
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

  merge_config "$SRC/opencode.json" "$CONFIG_DEST" "OpenCode config"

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

  merge_config "$SRC/settings.json" "$DEST_DIR/settings.json" "Claude Code settings"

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
