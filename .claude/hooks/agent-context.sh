#!/bin/bash
# ABOUTME: Shared role/worktree/bead resolution for tmux-beads-loops Claude hooks.
# ABOUTME: Resolves pane-scoped tmux options first so panes in one window differ.
#
# Why this exists: role and worktree used to be stored in *global* tmux options,
# so every agent pane clobbered one shared value (last writer wins), and
# @worktree_path was written window-scoped but read globally, so it was never
# found. Resolution order here is most-specific-first:
#
#   env var -> pane option -> window option -> global option -> window-name guess
#
# Sourced by session-start.sh, pre-bash.sh, and post-commit.sh.

# Read a tmux option, narrowest scope first. Empty output means "not set".
tmux_scoped_option() {
    local name="$1"
    local pane="${TMUX_PANE:-}"
    local value=""

    if [ -n "$pane" ]; then
        value="$(tmux show-options -pqv -t "$pane" "$name" 2>/dev/null || true)"
        if [ -n "$value" ]; then
            printf '%s' "$value"
            return 0
        fi

        value="$(tmux show-options -wqv -t "$pane" "$name" 2>/dev/null || true)"
        if [ -n "$value" ]; then
            printf '%s' "$value"
            return 0
        fi
    fi

    value="$(tmux show -gqv "$name" 2>/dev/null || true)"
    printf '%s' "$value"
}

# Write a tmux option scoped to this pane, so sibling panes stay independent.
tmux_set_pane_option() {
    local name="$1"
    local value="$2"
    local pane="${TMUX_PANE:-}"

    if [ -n "$pane" ]; then
        tmux set-option -p -t "$pane" "$name" "$value" 2>/dev/null && return 0
    fi

    tmux set-option -p "$name" "$value" 2>/dev/null || true
}

agent_window_name() {
    local pane="${TMUX_PANE:-}"
    if [ -n "$pane" ]; then
        tmux display-message -p -t "$pane" '#W' 2>/dev/null || true
    else
        tmux display-message -p '#W' 2>/dev/null || true
    fi
}

# Last-resort inference for panes nothing stamped (e.g. a hand-made window).
agent_role_from_window_name() {
    case "$1" in
        coordinator|manager) echo "coordinator" ;;
        wt-manager) echo "wt-manager" ;;
        beads-*|wt-*|worker-*|claude-*|codex-*|opencode-*) echo "worker" ;;
        *) echo "unknown" ;;
    esac
}

agent_resolve_role() {
    if [ -z "${TMUX:-}" ]; then
        echo "unknown"
        return
    fi

    if [ -n "${CLAUDE_ROLE:-}" ]; then
        echo "$CLAUDE_ROLE"
        return
    fi
    if [ -n "${TMUX_BEADS_ROLE:-}" ]; then
        echo "$TMUX_BEADS_ROLE"
        return
    fi

    local role
    role="$(tmux_scoped_option "@claude_role")"
    if [ -n "$role" ] && [ "$role" != "unknown" ]; then
        echo "$role"
        return
    fi

    # The manager pane is authoritative: if we are it, we are the coordinator.
    local manager_pane
    manager_pane="$(tmux show -gqv @beads_manager_pane 2>/dev/null || true)"
    if [ -n "$manager_pane" ] && [ -n "${TMUX_PANE:-}" ] && [ "$manager_pane" = "$TMUX_PANE" ]; then
        echo "coordinator"
        return
    fi

    agent_role_from_window_name "$(agent_window_name)"
}

agent_resolve_worktree() {
    if [ -z "${TMUX:-}" ]; then
        echo ""
        return
    fi

    if [ -n "${WORKTREE_PATH:-}" ]; then
        echo "$WORKTREE_PATH"
        return
    fi
    if [ -n "${TMUX_BEADS_WORKTREE_PATH:-}" ]; then
        echo "$TMUX_BEADS_WORKTREE_PATH"
        return
    fi

    tmux_scoped_option "@worktree_path"
}

agent_resolve_bead() {
    if [ -z "${TMUX:-}" ]; then
        echo ""
        return
    fi

    if [ -n "${ASSIGNED_BEAD:-}" ]; then
        echo "$ASSIGNED_BEAD"
        return
    fi

    tmux_scoped_option "@assigned_bead"
}
