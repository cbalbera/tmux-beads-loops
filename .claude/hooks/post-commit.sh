#!/bin/bash
# ABOUTME: Claude Code post-commit hook for tmux-beads-loops multi-agent orchestration.
# ABOUTME: After git commit, auto-runs `bd sync --from-main` for workers to pull bead updates.
#
# Claude Code PostToolUse hooks receive JSON via stdin with tool_input.command
# Silent for non-workers (coordinator, wt-manager).

# Don't use set -e - we want graceful failure

# Read JSON from stdin
input="$(cat)"

# Parse command from JSON (requires jq)
if command -v jq &>/dev/null; then
    bash_command="$(echo "$input" | jq -r '.tool_input.command // ""' 2>/dev/null)"

    # Only proceed if this was a git commit
    if ! echo "$bash_command" | grep -q "git commit"; then
        exit 0
    fi
fi

# Exit cleanly if not running inside tmux
if [ -z "${TMUX:-}" ]; then
    exit 0
fi

hook_dir="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
# shellcheck source=/dev/null
. "${hook_dir}/agent-context.sh"

role="$(agent_resolve_role)"

# Only run bd sync for workers
if [ "$role" != "worker" ]; then
    exit 0
fi

# Check if bd command exists
if ! command -v bd &>/dev/null; then
    # Silent exit - bd not available
    exit 0
fi

# Run bd sync --from-main to pull updates from main beads db
# This ensures worker beads stay in sync after commits
bd sync --from-main 2>/dev/null || true

exit 0
