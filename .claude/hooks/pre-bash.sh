#!/bin/bash
# ABOUTME: Claude Code pre-bash hook for tmux-beads-loops multi-agent orchestration.
# ABOUTME: Guards worker agents from escaping worktree, blocks unsafe tmux commands.
#
# Rules enforced:
#   - For workers: block cd outside worktree
#   - For workers: block git checkout to other branches (allow checkout -- files)
#   - For all: block tmux send-keys without trailing "Enter"
#
# Claude Code PreToolUse hooks receive JSON via stdin with tool_input.command
# Exit 0 = allow, Exit 2 = block (with stderr message)

set -uo pipefail

# Read JSON from stdin
input="$(cat)"

# Parse command from JSON (requires jq)
if ! command -v jq &>/dev/null; then
    # No jq, can't parse - allow by default
    exit 0
fi

command="$(echo "$input" | jq -r '.tool_input.command // ""' 2>/dev/null)"

# If no command provided, allow
if [ -z "$command" ]; then
    exit 0
fi

hook_dir="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
# shellcheck source=/dev/null
. "${hook_dir}/agent-context.sh"

# Role and worktree resolution is shared with the other hooks; see
# agent-context.sh. Reading them pane-scoped is what makes these guardrails
# apply to pane-mode workers at all.
get_role() {
    agent_resolve_role
}

get_worktree_path() {
    agent_resolve_worktree
}

# Check if command is tmux send-keys without Enter
check_tmux_send_keys() {
    local cmd="$1"

    # Match tmux send-keys without "Enter" at end
    if echo "$cmd" | grep -qE '^[[:space:]]*tmux[[:space:]]+send-keys'; then
        # Check if it ends with "Enter" (case insensitive for safety)
        if ! echo "$cmd" | grep -qEi '[[:space:]]+Enter[[:space:]]*$'; then
            echo "ERROR: tmux send-keys must end with 'Enter' to complete the command."
            echo "Use: tmux send-keys -t <target> \"<message>\" Enter"
            return 1
        fi
    fi
    return 0
}

# Collapse . and .. lexically and make the path absolute. Done in-shell rather
# than with realpath because the target need not exist yet, and without arrays
# because macOS ships bash 3.2.
normalize_path() {
    local path="$1"
    local base="${2:-$PWD}"
    local abs part result=""

    case "$path" in
        /*) abs="$path" ;;
        "~") abs="$HOME" ;;
        "~/"*) abs="$HOME/${path#\~/}" ;;
        *) abs="$base/$path" ;;
    esac

    local OLD_IFS="$IFS"
    IFS='/'
    for part in $abs; do
        case "$part" in
            ''|.) ;;
            ..) result="${result%/*}" ;;
            *) result="$result/$part" ;;
        esac
    done
    IFS="$OLD_IFS"

    echo "${result:-/}"
}

# Check if cd command goes outside worktree
check_cd_command() {
    local cmd="$1"
    local worktree="$2"

    # POSIX classes, not \s: BSD sed silently ignores \s, which left the target
    # path unextracted and made this guard a no-op on macOS.
    if ! echo "$cmd" | grep -qE '^[[:space:]]*cd([[:space:]]|$)'; then
        return 0
    fi

    # If no worktree defined, allow all
    if [ -z "$worktree" ]; then
        return 0
    fi

    # Extract the target path from cd command
    local target_path
    target_path="$(echo "$cmd" \
        | sed -E 's/^[[:space:]]*cd[[:space:]]*//' \
        | sed -E 's/[[:space:]]*[;&|].*$//' \
        | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//' \
        | sed 's/^"//' | sed 's/"$//' | sed "s/^'//" | sed "s/'$//")"

    # Bare `cd` goes to $HOME, which is outside the worktree.
    if [ -z "$target_path" ]; then
        target_path="$HOME"
    fi

    # Resolve against the worktree, then compare canonical paths: a relative
    # target such as ../.. escapes just as surely as an absolute one, and the
    # previous version waved every relative path through.
    local normalized_worktree normalized_target
    normalized_worktree="$(normalize_path "$worktree")"
    normalized_target="$(normalize_path "$target_path" "$normalized_worktree")"

    if [ "$normalized_target" = "$normalized_worktree" ]; then
        return 0
    fi
    case "$normalized_target" in
        "$normalized_worktree"/*) return 0 ;;
    esac

    echo "ERROR: Workers cannot cd outside their worktree."
    echo "Worktree: $normalized_worktree"
    echo "Blocked path: $normalized_target"
    return 1
}

# Check if git checkout is trying to switch branches
check_git_checkout() {
    local cmd="$1"

    # Only check git checkout commands
    if ! echo "$cmd" | grep -qE '^[[:space:]]*git[[:space:]]+checkout'; then
        return 0
    fi

    # Allow git checkout -- (file checkout)
    if echo "$cmd" | grep -qE '^[[:space:]]*git[[:space:]]+checkout[[:space:]]+(--[[:space:]]|.*[[:space:]]--)'; then
        return 0
    fi

    # Allow git checkout with file paths (containing / or .)
    # This is a heuristic - branch names typically don't have / at start or .
    local args
    args="$(echo "$cmd" | sed -E 's/^[[:space:]]*git[[:space:]]+checkout[[:space:]]+//')"

    # If first non-flag arg looks like a file path, allow
    if echo "$args" | grep -qE '^(-[a-zA-Z]+[[:space:]]+)*[./]'; then
        return 0
    fi

    # Block branch checkout
    echo "ERROR: Workers should not checkout other branches."
    echo "Use 'git checkout -- <file>' to restore files."
    echo "Branch management is handled by the worktree manager."
    return 1
}

# Main logic
role="$(get_role)"

# Rule: tmux send-keys must have Enter (applies to all roles)
if ! check_tmux_send_keys "$command"; then
    exit 2  # Exit 2 = blocking error in Claude Code hooks
fi

# Worker-specific rules
if [ "$role" = "worker" ]; then
    worktree_path="$(get_worktree_path)"

    # Rule: no cd outside worktree
    if ! check_cd_command "$command" "$worktree_path"; then
        exit 2
    fi

    # Rule: no git checkout to other branches
    if ! check_git_checkout "$command"; then
        exit 2
    fi
fi

# Command allowed
exit 0
