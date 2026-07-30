#!/usr/bin/env bash
# ABOUTME: Notify the tmux-beads-loops manager pane when a worker session exits.
# ABOUTME: Wakes the coordinator with bead/worktree context and clears stale pane state.

set -uo pipefail

if [ -z "${TMUX:-}" ]; then
  exit 0
fi

script_path="${BASH_SOURCE[0]:-$0}"
script_dir="$(cd "$(dirname "$script_path")" && pwd)"

if [ -z "${TMUX_BEADS_LOOPS_ROOT:-}" ]; then
  export TMUX_BEADS_LOOPS_ROOT="$script_dir"
fi

if [ -f "${script_dir}/env.sh" ]; then
  # shellcheck source=/dev/null
  source "${script_dir}/env.sh" 2>/dev/null || true
fi

current_pane_id="${TMUX_BEADS_PANE_ID:-$(tmux display-message -p '#{pane_id}' 2>/dev/null || true)}"
manager_pane_id="${TMUX_BEADS_MANAGER_PANE_ID:-$(tmux show -gqv @beads_manager_pane 2>/dev/null || true)}"
pane_option_target="${TMUX_PANE:-$current_pane_id}"

if [ -n "$manager_pane_id" ] && [ -n "$current_pane_id" ] && [ "$current_pane_id" = "$manager_pane_id" ]; then
  exit 0
fi

role="${TMUX_BEADS_ROLE:-${CLAUDE_ROLE:-}}"
if [ -z "$role" ]; then
  role="$(tmux show -gqv @claude_role 2>/dev/null || true)"
fi

if [ -z "$role" ] || [ "$role" = "unknown" ] || [ "$role" = "coordinator" ]; then
  if [ -n "$manager_pane_id" ] && [ -n "$current_pane_id" ] && [ "$current_pane_id" = "$manager_pane_id" ]; then
    role="manager"
  else
    role="worker"
  fi
fi

case "$role" in
  worker|wt-manager)
    ;;
  *)
    exit 0
    ;;
esac

# Two independent paths run this script for a single agent exit: the Claude
# SessionEnd hook and the EXIT trap in agent-run.sh. Either can be the only one
# that fires (a Codex worker has no SessionEnd hook; a Claude worker started
# outside agent-run.sh has no trap), so both stay wired and the first to arrive
# claims the wakeup. The guard is pane-scoped and cleared at session start, so a
# respawned agent in the same pane notifies again.
stop_sent="$(tmux show-options -pqv -t "$pane_option_target" @beads_stop_sent 2>/dev/null || true)"
if [ -z "$stop_sent" ]; then
  stop_sent="$(tmux show-options -pqv @beads_stop_sent 2>/dev/null || true)"
fi
if [ "$stop_sent" = "1" ]; then
  exit 0
fi

assigned_bead="${TMUX_BEADS_ASSIGNED_BEAD:-${ASSIGNED_BEAD:-}}"
if [ -z "$assigned_bead" ]; then
  assigned_bead="$(tmux show -qv @assigned_bead 2>/dev/null || true)"
fi
if [ -z "$assigned_bead" ] && [ -n "${TMUX_PANE:-}" ]; then
  assigned_bead="$(tmux show-options -pqv -t "${TMUX_PANE}" @assigned_bead 2>/dev/null || true)"
fi
if [ -z "$assigned_bead" ]; then
  assigned_bead="none"
fi

worktree_path="${TMUX_BEADS_WORKTREE_PATH:-${WORKTREE_PATH:-}}"
if [ -z "$worktree_path" ]; then
  worktree_path="$(tmux show -qv @worktree_path 2>/dev/null || true)"
fi
if [ -z "$worktree_path" ] && [ -n "${TMUX_PANE:-}" ]; then
  worktree_path="$(tmux show-options -pqv -t "${TMUX_PANE}" @worktree_path 2>/dev/null || true)"
fi
if [ -z "$worktree_path" ]; then
  worktree_path="$(pwd 2>/dev/null || true)"
fi
if [ -z "$worktree_path" ]; then
  worktree_path="unknown"
fi

pane_target="${TMUX_BEADS_PANE_TARGET:-$(tmux display-message -p '#S:#I.#P' 2>/dev/null || true)}"
if [ -z "$pane_target" ]; then
  pane_target="${current_pane_id:-unknown}"
fi

agent_kind="${TMUX_BEADS_AGENT_KIND:-agent}"
# Keep this message free of shell metacharacters (quotes, backticks, $): it is
# typed into the manager pane, which may be a plain shell rather than an agent
# TUI, and an unmatched quote leaves that shell stuck in continuation mode.
message="Sub-agent finished. Resume orchestration now. Role: ${role}. Agent: ${agent_kind}. Pane: ${pane_target}. Bead: ${assigned_bead}. Worktree: ${worktree_path}. Review the pane output, update task state, and delegate the next step."

tmux set -pt "${TMUX_PANE:-}" @assigned_bead "" 2>/dev/null || tmux set @assigned_bead "" 2>/dev/null || true
tmux set -pt "${TMUX_PANE:-}" @worktree_path "" 2>/dev/null || tmux set @worktree_path "" 2>/dev/null || true

# Claim the wakeup only once it actually landed: if notify fails (no manager
# registered yet) the other path is still free to try.
if [ -x "${script_dir}/notify.sh" ]; then
  if "${script_dir}/notify.sh" "$message" 2>/dev/null; then
    tmux set-option -p -t "$pane_option_target" @beads_stop_sent 1 2>/dev/null \
      || tmux set-option -p @beads_stop_sent 1 2>/dev/null || true
  fi
fi

exit 0
