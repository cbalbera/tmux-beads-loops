#!/usr/bin/env bats
# ABOUTME: Integration tests for pane-scoped role/worktree resolution and guardrails.
# ABOUTME: Runs against a real tmux server, because the mock conflates option scopes.
#
# These complement hooks.bats, which mocks tmux. A mock cannot catch scope bugs
# (pane vs window vs global) or platform regex differences, and both classes of
# bug shipped undetected. Everything here drives the real binaries.

STATE_DIR="${BATS_FILE_TMPDIR:-/tmp}/roles-state"

repo_root() {
  cd "${BATS_TEST_DIRNAME}/../.." && pwd
}

# Ambient identity beats every tmux option in agent_resolve_role. Running the
# suite from inside an orchestrated pane therefore made every pane resolve to
# that pane's role, so the coordinator cases failed. Scrub before resolving.
scrub_agent_env() {
  unset CLAUDE_ROLE TMUX_BEADS_ROLE
  unset WORKTREE_PATH TMUX_BEADS_WORKTREE_PATH
  unset ASSIGNED_BEAD TMUX_BEADS_ASSIGNED_BEAD
}

# The scripts only test that $TMUX is non-empty; targeting uses $TMUX_PANE. That
# lets the suite drive them without running inside a tmux client.
fake_tmux_env() {
  export TMUX="$(tmux display-message -p '#{socket_path}'),0,0"
}

setup_file() {
  if ! command -v tmux >/dev/null 2>&1; then
    return 0
  fi

  scrub_agent_env

  mkdir -p "$STATE_DIR"
  local root session worktree mgr wkr
  root="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  session="bd-roles-$$"
  worktree="$(mktemp -d)"
  mkdir -p "${worktree}/sub"

  tmux new-session -d -s "$session" -c "$root" -x 200 -y 50
  mgr="$(tmux list-panes -t "$session" -F '#{pane_id}' | head -1)"

  export TMUX="$(tmux display-message -p '#{socket_path}'),0,0"
  export TMUX_PANE="$mgr"
  "${root}/scripts/tmux-beads-loops/manager-init.sh" >/dev/null 2>&1

  "${root}/scripts/tmux-beads-loops/spawn-agent.sh" bash \
    --cmd "sleep 300" --name worker-test \
    --worktree "$worktree" --bead bd-test1 >/dev/null 2>&1

  wkr="$(tmux list-panes -t "$session" -F '#{pane_id}' | grep -v "^${mgr}$" | head -1)"

  {
    echo "SESSION=$session"
    echo "WORKTREE=$worktree"
    echo "MGR=$mgr"
    echo "WKR=$wkr"
  } > "${STATE_DIR}/env"
}

teardown_file() {
  if [ -f "${STATE_DIR}/env" ]; then
    # shellcheck source=/dev/null
    . "${STATE_DIR}/env"
    tmux kill-session -t "$SESSION" 2>/dev/null || true
    [ -n "${WORKTREE:-}" ] && rm -rf "$WORKTREE"
  fi
}

setup() {
  if ! command -v tmux >/dev/null 2>&1; then
    skip "tmux not installed"
  fi
  if [ ! -f "${STATE_DIR}/env" ]; then
    skip "tmux session setup failed"
  fi
  # shellcheck source=/dev/null
  . "${STATE_DIR}/env"
  ROOT="$(repo_root)"
  scrub_agent_env
  fake_tmux_env
}

# Run pre-bash.sh as if invoked from a given pane.
run_pre_bash() {
  local pane="$1"
  local cmd="$2"
  TMUX_PANE="$pane" run bash -c \
    "printf '%s' '{\"tool_input\":{\"command\":\"$cmd\"}}' | bash '${ROOT}/.claude/hooks/pre-bash.sh'"
}

resolve_role_in() {
  local pane="$1"
  TMUX_PANE="$pane" bash -c ". '${ROOT}/.claude/hooks/agent-context.sh'; agent_resolve_role"
}

# =============================================================================
# Pane-scoped identity
# =============================================================================

@test "spawn-agent stamps role, bead, and worktree on the new pane" {
  [ "$(tmux show-options -pqv -t "$WKR" @claude_role)" = "worker" ]
  [ "$(tmux show-options -pqv -t "$WKR" @assigned_bead)" = "bd-test1" ]
  [ "$(tmux show-options -pqv -t "$WKR" @worktree_path)" = "$WORKTREE" ]
}

@test "spawn-agent stores an absolute worktree path" {
  case "$(tmux show-options -pqv -t "$WKR" @worktree_path)" in
    /*) ;;
    *) false ;;
  esac
}

@test "manager-init stamps the manager pane as coordinator" {
  [ "$(tmux show-options -pqv -t "$MGR" @claude_role)" = "coordinator" ]
}

@test "sibling panes in one window resolve to different roles" {
  # The regression this whole change exists for: role used to live in a single
  # global option, so panes could not disagree.
  [ "$(resolve_role_in "$MGR")" = "coordinator" ]
  [ "$(resolve_role_in "$WKR")" = "worker" ]
}

# =============================================================================
# Worker guardrails actually engage
# =============================================================================

@test "worker cannot cd to an absolute path outside the worktree" {
  run_pre_bash "$WKR" "cd /tmp"
  [ "$status" -eq 2 ]
}

@test "worker cannot escape the worktree with a relative path" {
  run_pre_bash "$WKR" "cd ../../.."
  [ "$status" -eq 2 ]
}

@test "worker cannot cd home via tilde" {
  run_pre_bash "$WKR" "cd ~"
  [ "$status" -eq 2 ]
}

@test "bare cd is blocked for workers because it targets HOME" {
  run_pre_bash "$WKR" "cd"
  [ "$status" -eq 2 ]
}

@test "worker may cd within the worktree" {
  run_pre_bash "$WKR" "cd ./sub"
  [ "$status" -eq 0 ]
}

@test "worker may cd to the worktree itself" {
  run_pre_bash "$WKR" "cd ."
  [ "$status" -eq 0 ]
}

@test "worker cannot switch branches" {
  run_pre_bash "$WKR" "git checkout main"
  [ "$status" -eq 2 ]
}

@test "worker may restore files with git checkout --" {
  run_pre_bash "$WKR" "git checkout -- file.txt"
  [ "$status" -eq 0 ]
}

@test "benign worker commands are untouched" {
  run_pre_bash "$WKR" "ls -la"
  [ "$status" -eq 0 ]
}

# =============================================================================
# Coordinator is exempt
# =============================================================================

@test "coordinator may cd anywhere" {
  run_pre_bash "$MGR" "cd /tmp"
  [ "$status" -eq 0 ]
}

@test "coordinator may switch branches" {
  run_pre_bash "$MGR" "git checkout main"
  [ "$status" -eq 0 ]
}

# =============================================================================
# Platform regex portability
# =============================================================================

@test "cd guard survives leading whitespace and trailing command chains" {
  run_pre_bash "$WKR" "  cd /tmp ; echo hi"
  [ "$status" -eq 2 ]
}

@test "send-keys without Enter is blocked for every role" {
  run_pre_bash "$MGR" "tmux send-keys -t foo 'hello'"
  [ "$status" -eq 2 ]
  run_pre_bash "$WKR" "tmux send-keys -t foo 'hello'"
  [ "$status" -eq 2 ]
}

@test "send-keys with Enter is allowed" {
  run_pre_bash "$MGR" "tmux send-keys -t foo 'hello' Enter"
  [ "$status" -eq 0 ]
}

# =============================================================================
# session-start
#
# These replace five hooks.bats tests that asserted on variables the mock helper
# had just exported and never ran the hook at all. They passed unconditionally,
# which is how the global-vs-pane option scope bug shipped green.
# =============================================================================

# Run session-start.sh as if invoked from a given pane.
run_session_start() {
  local pane="$1"
  TMUX_PANE="$pane" run bash "${ROOT}/.claude/hooks/session-start.sh"
}

@test "session-start tells a worker pane to cd to its worktree" {
  run_session_start "$WKR"
  [ "$status" -eq 0 ]
  [ "$output" = "cwd: $WORKTREE" ]
}

@test "session-start stamps the worker role pane-scoped, never globally" {
  # Clear both scopes so the assertion proves this run wrote the pane option,
  # rather than reading back what spawn-agent stamped earlier.
  tmux set -gu @claude_role 2>/dev/null || true
  tmux set-option -pu -t "$WKR" @claude_role 2>/dev/null || true

  TMUX_PANE="$WKR" CLAUDE_ROLE=worker run bash "${ROOT}/.claude/hooks/session-start.sh"
  [ "$status" -eq 0 ]
  [ "$(tmux show-options -pqv -t "$WKR" @claude_role)" = "worker" ]
  [ -z "$(tmux show -gqv @claude_role)" ]
}

@test "session-start stamps the coordinator pane and emits no cwd directive" {
  tmux set -gu @claude_role 2>/dev/null || true
  tmux set-option -pu -t "$MGR" @claude_role 2>/dev/null || true

  run_session_start "$MGR"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(tmux show-options -pqv -t "$MGR" @claude_role)" = "coordinator" ]
  [ -z "$(tmux show -gqv @claude_role)" ]
}

@test "session-start emits no cwd directive when the worktree is missing" {
  TMUX_PANE="$WKR" CLAUDE_ROLE=worker WORKTREE_PATH="${WORKTREE}/does-not-exist" \
    run bash "${ROOT}/.claude/hooks/session-start.sh"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "session-start is a silent no-op outside tmux" {
  run env -u TMUX -u TMUX_PANE bash "${ROOT}/.claude/hooks/session-start.sh"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
