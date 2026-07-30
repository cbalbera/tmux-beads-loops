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
