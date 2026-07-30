#!/bin/bash
# ABOUTME: Claude Code session-start hook for tmux-beads-loops multi-agent orchestration.
# ABOUTME: Resolves agent role pane-scoped, stamps it, and reports the worker worktree.
#
# Role comes from (most specific first): CLAUDE_ROLE env, pane/window/global
# @claude_role, the registered manager pane, then the window name. See
# agent-context.sh — this previously inferred role from window names only, which
# made every pane-mode worker "unknown" and left the pre-bash guardrails inert,
# and it wrote @claude_role globally so panes clobbered each other.

# Don't use set -e here - we want graceful handling of missing tmux

# Exit cleanly if not running inside tmux
if [ -z "${TMUX:-}" ]; then
    exit 0
fi

hook_dir="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
# shellcheck source=/dev/null
. "${hook_dir}/agent-context.sh"

role="$(agent_resolve_role)"

# Stamp pane-scoped so sibling panes in the same window keep distinct roles.
tmux_set_pane_option "@claude_role" "$role"

# A fresh session in this pane gets a fresh wakeup budget. See
# scripts/tmux-beads-loops/stop.sh — this hook and the agent-run.sh EXIT trap
# both call it, and the guard is what keeps the manager from being woken twice.
tmux_set_pane_option "@beads_stop_sent" ""

# For workers, surface the worktree so the session lands in the right tree.
if [ "$role" = "worker" ]; then
    worktree_path="$(agent_resolve_worktree)"
    if [ -n "$worktree_path" ] && [ -d "$worktree_path" ]; then
        tmux_set_pane_option "@worktree_path" "$worktree_path"
        echo "cwd: $worktree_path"
    fi
fi

exit 0
