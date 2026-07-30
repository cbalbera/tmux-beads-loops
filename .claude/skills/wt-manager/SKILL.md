# Worktree Manager Skill

You manage git worktrees and spawn worker windows.

## Your Role
- Create worktrees when coordinator requests
- Spawn new tmux windows for workers
- Set up window tmux options (@worktree_path, @assigned_bead)
- Clean up worktrees when workers finish
- Report status back to coordinator

## Commands You Use

Use the helper scripts. They stamp pane-scoped tmux options (`@claude_role`,
`@assigned_bead`, `@worktree_path`) that the hooks read to apply the worker
guardrails. Setting those options by hand — or at window/global scope — breaks
role detection, because sibling panes then share one value.

```bash
# Create the worktree (lands in .worktrees/<name> on branch agent/<name>)
scripts/tmux-beads-loops/worktree-create.sh <bead-id>

# Spawn the worker, bound to that worktree and bead, and stamped as a worker
scripts/tmux-beads-loops/spawn-agent.sh claude \
  --worktree .worktrees/<bead-id> \
  --bead <bead-id> \
  --name <bead-id>

# Add --mode window if you want a separate window instead of a pane
scripts/tmux-beads-loops/spawn-agent.sh claude --mode window \
  --worktree .worktrees/<bead-id> --bead <bead-id> --name <bead-id>

# Cleanup
scripts/tmux-beads-loops/worktree-clean.sh <bead-id> --force --delete-branch
```

## Workflow
1. Receive request from coordinator
2. Create the worktree with `worktree-create.sh`
3. Spawn the agent with `spawn-agent.sh`, passing `--worktree` and `--bead`
4. Report back: "Worker <bead-id> ready with worktree at .worktrees/<bead-id>"
5. On cleanup request, remove the worktree with `worktree-clean.sh`

## Rules
- Always pass `--worktree` and `--bead` so the pane is stamped correctly
- Never set `@claude_role`/`@worktree_path`/`@assigned_bead` by hand
- Use the bead ID for the branch and pane name for consistency
- Report clearly to coordinator
