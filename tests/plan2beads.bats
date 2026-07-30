#!/usr/bin/env bats
# ABOUTME: Tests for plan2beads, the implementation_plan.json -> beads converter.
# ABOUTME: Uses --dry-run throughout so nothing here needs bd or a database.

setup() {
  PLAN2BEADS="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)/scripts/tmux-beads-loops/plan2beads"
  PLAN="${BATS_TEST_TMPDIR}/plan.json"
}

# Write a plan and dry-run it in one step.
plan() {
  printf '%s' "$1" > "$PLAN"
  shift
  run "$PLAN2BEADS" "$PLAN" --dry-run "$@"
}

# Creation order as a space-separated list of plan task ids.
order_ids() {
  echo "$output" | sed -n 's/^ *[0-9]*\. task \([^ ]*\) .*/\1/p' | tr '\n' ' '
}

# =============================================================================
# Ordering
# =============================================================================

@test "declared depends drive the creation order" {
  plan '[{"id":1,"description":"first","depends":[2]},
         {"id":2,"description":"second","depends":[]}]'
  [ "$status" -eq 0 ]
  [ "$(order_ids)" = "2 1 " ]
}

@test "a diamond orders both middles before the join" {
  plan '[{"id":1,"description":"root","depends":[]},
         {"id":2,"description":"left","depends":[1]},
         {"id":3,"description":"right","depends":[1]},
         {"id":4,"description":"join","depends":[2,3]}]'
  [ "$status" -eq 0 ]
  [ "$(order_ids)" = "1 2 3 4 " ]
}

@test "independent tasks keep plan id order for determinism" {
  plan '[{"id":3,"description":"c"},{"id":1,"description":"a"},{"id":2,"description":"b"}]'
  [ "$status" -eq 0 ]
  [ "$(order_ids)" = "1 2 3 " ]
}

@test "blockers become blocks deps on the dependent bead" {
  plan '[{"id":1,"description":"root"},{"id":2,"description":"leaf","depends":[1]}]'
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "blocks:<bead-for-task-1>"
}

# =============================================================================
# Validation refuses to create anything
# =============================================================================

@test "a dependency cycle is rejected and the loop is named" {
  plan '[{"id":1,"description":"a","depends":[2]},
         {"id":2,"description":"b","depends":[3]},
         {"id":3,"description":"c","depends":[1]}]'
  [ "$status" -eq 1 ]
  echo "$output" | grep -q 'cycle'
  echo "$output" | grep -q '1 -> 2 -> 3 -> 1'
}

@test "a self dependency is rejected" {
  plan '[{"id":1,"description":"a","depends":[1]}]'
  [ "$status" -eq 1 ]
  echo "$output" | grep -q 'depends on itself'
}

@test "an unknown task id is rejected" {
  plan '[{"id":1,"description":"a","depends":[99]}]'
  [ "$status" -eq 1 ]
  echo "$output" | grep -q 'unknown task id 99'
}

@test "duplicate task ids are rejected" {
  plan '[{"id":1,"description":"a"},{"id":1,"description":"b"}]'
  [ "$status" -eq 1 ]
  echo "$output" | grep -q 'duplicate task id'
}

@test "an empty description is rejected" {
  plan '[{"id":1,"description":"   "}]'
  [ "$status" -eq 1 ]
}

@test "a non-list depends is rejected" {
  plan '[{"id":1,"description":"a","depends":"2"}]'
  [ "$status" -eq 1 ]
  echo "$output" | grep -q 'must be a list'
}

@test "malformed JSON is rejected" {
  plan '{'
  [ "$status" -eq 1 ]
  echo "$output" | grep -q 'not valid JSON'
}

@test "a missing plan file is rejected" {
  run "$PLAN2BEADS" "${BATS_TEST_TMPDIR}/nope.json" --dry-run
  [ "$status" -eq 1 ]
  echo "$output" | grep -q 'plan not found'
}

# =============================================================================
# completion_status
# =============================================================================

@test "completed tasks are skipped" {
  plan '[{"id":1,"description":"done already","completion_status":true},
         {"id":2,"description":"still open"}]'
  [ "$status" -eq 0 ]
  [ "$(order_ids)" = "2 " ]
}

@test "a dependency on a completed task is treated as satisfied" {
  plan '[{"id":1,"description":"done","completion_status":true},
         {"id":2,"description":"open","depends":[1]}]'
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'dependency satisfied'
  # No blocker, so nothing gates it.
  ! echo "$output" | grep -q 'bead-for-task-1'
}

@test "--include-done creates completed tasks too" {
  plan '[{"id":1,"description":"done","completion_status":true},
         {"id":2,"description":"open"}]' --include-done
  [ "$status" -eq 0 ]
  [ "$(order_ids)" = "1 2 " ]
}

@test "an all-complete plan exits rather than creating nothing silently" {
  plan '[{"id":1,"description":"done","completion_status":true}]'
  [ "$status" -eq 1 ]
  echo "$output" | grep -q 'every task is complete'
}

# =============================================================================
# Schema tolerance
# =============================================================================

@test "a wrapper object with a tasks array is accepted" {
  plan '{"tasks":[{"id":1,"description":"wrapped"}]}'
  [ "$status" -eq 0 ]
  [ "$(order_ids)" = "1 " ]
}

@test "depends_on is accepted as an alias" {
  plan '[{"id":1,"description":"a"},{"id":2,"description":"b","depends_on":[1]}]'
  [ "$status" -eq 0 ]
  [ "$(order_ids)" = "1 2 " ]
}

@test "string task ids and string deps are normalized" {
  plan '[{"id":"1","description":"a"},{"id":2,"description":"b","depends":["1"]}]'
  [ "$status" -eq 0 ]
  [ "$(order_ids)" = "1 2 " ]
}

@test "a bead id in depends passes through as an external blocker" {
  plan '[{"id":1,"description":"a","depends":["bd-abc123"]}]'
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'blocks:bd-abc123'
}

@test "a depends entry that is neither task id nor bead id is rejected" {
  plan '[{"id":1,"description":"a","depends":["nonsense"]}]'
  [ "$status" -eq 1 ]
  echo "$output" | grep -q 'neither a task id nor a bead id'
}

# =============================================================================
# Bead content
# =============================================================================

@test "touch points become the design section" {
  plan '[{"id":1,"description":"a","touch_points":[
           {"file":"src/x.py","location":"fn","status":"new"}]}]'
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'Touch points:'
  echo "$output" | grep -q 'src/x.py @ fn — new'
}

@test "a touch point with only a file still renders" {
  plan '[{"id":1,"description":"a","touch_points":[{"file":"src/x.py"}]}]'
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- '- src/x.py'
}

@test "--verify lands in acceptance criteria" {
  plan '[{"id":1,"description":"a"}]' --verify 'pytest -q'
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'Verify: pytest -q'
}

@test "the title is derived from the first sentence" {
  plan '[{"id":1,"description":"Add a Token model. Also handles refresh."}]'
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "'Add a Token model'"
}

@test "no epic means no --parent is passed" {
  plan '[{"id":1,"description":"a"}]'
  [ "$status" -eq 0 ]
  ! echo "$output" | grep -q -- '--parent'
}

@test "--epic adds an epic create and parents every task" {
  plan '[{"id":1,"description":"a"}]' --epic 'My epic'
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- "-t epic"
  echo "$output" | grep -q -- '--parent'
}

@test "per-task priority overrides the default" {
  plan '[{"id":1,"description":"a","priority":0}]' --priority 3
  [ "$status" -eq 0 ]
  echo "$output" | grep -q -- '-p 0'
}

# =============================================================================
# Worktree grouping
# =============================================================================

# Write a plan and group it, rather than dry-running the create commands.
batches() {
  printf '%s' "$1" > "$PLAN"
  shift
  run "$PLAN2BEADS" "$PLAN" --batches "$@"
}

worktree_count() {
  echo "$output" | sed -n 's/^\([0-9]*\) worktree(s).*/\1/p'
}

TWO_CHAINS='[{"id":1,"description":"auth model","touch_points":[{"file":"src/auth/model.py"}]},
             {"id":2,"description":"auth api","touch_points":[{"file":"src/auth/api.py"}],"depends":[1]},
             {"id":3,"description":"billing model","touch_points":[{"file":"src/billing/model.py"}]},
             {"id":4,"description":"billing api","touch_points":[{"file":"src/billing/api.py"}],"depends":[3]}]'

@test "independent chains on disjoint files get one worktree each" {
  batches "$TWO_CHAINS"
  [ "$status" -eq 0 ]
  [ "$(worktree_count)" = "2" ]
}

@test "a dependency chain is one sequential worktree, not one per bead" {
  batches '[{"id":1,"description":"a","touch_points":[{"file":"a.py"}]},
            {"id":2,"description":"b","touch_points":[{"file":"b.py"}],"depends":[1]},
            {"id":3,"description":"c","touch_points":[{"file":"c.py"}],"depends":[2]}]'
  [ "$status" -eq 0 ]
  [ "$(worktree_count)" = "1" ]
  echo "$output" | grep -q 'longest chain 3'
  echo "$output" | grep -q 'task-1 -> task-2 -> task-3'
}

@test "a shared file collapses otherwise independent chains" {
  batches '[{"id":1,"description":"a","touch_points":[{"file":"a.py"},{"file":"shared.py"}]},
            {"id":2,"description":"b","touch_points":[{"file":"b.py"},{"file":"shared.py"}]}]'
  [ "$status" -eq 0 ]
  [ "$(worktree_count)" = "1" ]
  echo "$output" | grep -q 'both touch shared.py'
}

@test "file paths are normalized before comparison" {
  batches '[{"id":1,"description":"a","touch_points":[{"file":"./src/x.py"}]},
            {"id":2,"description":"b","touch_points":[{"file":"src/x.py"}]}]'
  [ "$status" -eq 0 ]
  [ "$(worktree_count)" = "1" ]
}

@test "tasks with no deps and no shared files are fully parallel" {
  batches '[{"id":1,"description":"a","touch_points":[{"file":"a.py"}]},
            {"id":2,"description":"b","touch_points":[{"file":"b.py"}]},
            {"id":3,"description":"c","touch_points":[{"file":"c.py"}]}]'
  [ "$status" -eq 0 ]
  [ "$(worktree_count)" = "3" ]
  echo "$output" | grep -q 'longest chain 1'
}

@test "tasks with no touch points at all stay independent" {
  batches '[{"id":1,"description":"a"},{"id":2,"description":"b"}]'
  [ "$status" -eq 0 ]
  [ "$(worktree_count)" = "2" ]
}

@test "grouping explains each reason it merged tasks" {
  batches '[{"id":1,"description":"a","touch_points":[{"file":"a.py"}]},
            {"id":2,"description":"b","touch_points":[{"file":"a.py"}],"depends":[1]}]'
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'task-1 blocks task-2'
  echo "$output" | grep -q 'both touch a.py'
}

@test "an external bead blocker is surfaced as a wait" {
  batches '[{"id":1,"description":"a","depends":["bd-abc123"]}]'
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'waits on existing beads: bd-abc123'
}

@test "the runbook emits one worktree and one spawn per group" {
  batches "$TWO_CHAINS"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | grep -c 'worktree-create.sh')" -eq 2 ]
  [ "$(echo "$output" | grep -c 'spawn-agent.sh')" -eq 2 ]
}

@test "completed tasks are excluded from grouping" {
  batches '[{"id":1,"description":"done","touch_points":[{"file":"a.py"}],"completion_status":true},
            {"id":2,"description":"open","touch_points":[{"file":"b.py"}]}]'
  [ "$status" -eq 0 ]
  [ "$(worktree_count)" = "1" ]
}

@test "--batches with a mapping labels groups by bead id" {
  printf '%s' "$TWO_CHAINS" > "$PLAN"
  printf '{"1":"bd-x.1","2":"bd-x.2","3":"bd-x.3","4":"bd-x.4"}' > "${BATS_TEST_TMPDIR}/map.json"
  run "$PLAN2BEADS" "$PLAN" --batches --resume "${BATS_TEST_TMPDIR}/map.json"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q 'bd-x.1 -> bd-x.2'
  echo "$output" | grep -q -- '--bead bd-x.1'
}

@test "--batches-json reports worktrees, chain length and members" {
  printf '%s' "$TWO_CHAINS" > "$PLAN"
  run "$PLAN2BEADS" "$PLAN" --batches-json
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c "
import json,sys
d=json.load(sys.stdin)
assert d['worktrees']==2, d
assert d['longest_chain']==2, d
assert sorted(len(g['tasks']) for g in d['groups'])==[2,2], d
assert all(g['sequential'] for g in d['groups']), d
"
}

@test "--batches creates nothing even without a bd on PATH" {
  batches '[{"id":1,"description":"a"}]'
  [ "$status" -eq 0 ]
  ! echo "$output" | grep -q 'bd create'
}
