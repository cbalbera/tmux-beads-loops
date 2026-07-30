# Orchestrate Skill

Activate tmux multi-agent orchestration mode.

## When User Says
- "lets use tmux and get some work done"
- "orchestrate"
- "start orchestration"
- "multi-agent mode"

## What You Do

### 1. Bootstrap Current Window as Coordinator

```bash
# Rename current window to coordinator
tmux rename-window coordinator

# Register this pane as the beads manager. Do NOT set these options by hand:
# manager-init.sh records the pane id and stamps @claude_role pane-scoped, so
# workers in the same window keep their own role.
scripts/tmux-beads-loops/manager-init.sh
```

### 2. Create Worktree Manager Window (Same Session)

```bash
# Spawn the worktree manager in the manager's session. --role keeps it out of
# the worker guardrails, which would otherwise block its git and cd commands.
scripts/tmux-beads-loops/spawn-agent.sh claude \
  --mode window --name wt-manager --role wt-manager
```

### 3. Confirm Setup

Tell user:
- You are now the **coordinator** in window `coordinator`
- Worktree manager is starting in window `wt-manager`
- Use `bd ready` to find work
- Ask wt-manager to create worktrees for beads
- Workers spawn as `beads-*` windows

## Your Role as Coordinator

You manage work via beads and delegate to workers:

1. `bd ready` - find available work
2. Ask wt-manager: "Create a worktree for beads-XXX"
3. Wait for wt-manager to confirm window is ready
4. Send work: `scripts/tmux-beads-loops/delegate.sh --window beads-XXX -- "Work on beads-XXX: <description>"`
5. Wait for worker to report completion
6. `bd sync --from-main` to pull updates
7. Repeat

## Rules
- Never implement code yourself - delegate to workers
- One bead per worker at a time
- Natural language communication, sent with `delegate.sh` (it appends Enter and
  refuses to target your own pane or the manager pane)
- If you do call `tmux send-keys` directly, it must end with `Enter` — the
  pre-bash hook blocks it otherwise
