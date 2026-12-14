#!/bin/bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVICE_PATH="$(dirname "$SCRIPT_DIR")"
source "$SCRIPT_DIR/lib/assert.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# A fake module so the test never touches a real provider.
mkdir -p "$TMP/module"
echo 'output "noop" { value = "noop" }' > "$TMP/module/main.tf"
echo 'marker' > "$TMP/module/MARKER"

run_do_tofu() {
  local action="$1"
  (
    export PATH="$SCRIPT_DIR/stub-bin:$PATH"
    export TOFU_STUB_LOG="$TMP/tofu.log"
    export OUTPUT_DIR="$TMP/out"
    mkdir -p "$OUTPUT_DIR"
    export TOFU_MODULE_DIR="$TMP/module"
    printf 'bucket = "np-services-tfstate"\nprefix = "cloud-sql-postgresql/svc-1/deployment"\n' > "$OUTPUT_DIR/backend.hcl"
    export TOFU_VARIABLES='{"service_id":"svc-1","disk_size_gb":10,"high_availability":false,"labels":{"a":"b"}}'
    export TOFU_ACTION="$action"
    bash "$SERVICE_PATH/scripts/do_tofu" >/dev/null 2>&1
  )
}

echo "== apply =="
: > "$TMP/tofu.log"
run_do_tofu apply
LOG=$(cat "$TMP/tofu.log")
assert_contains "$LOG" "init" "runs tofu init"
assert_contains "$LOG" "-backend-config=backend.hcl" "init reads the backend settings from the file"
assert_contains "$LOG" "apply -auto-approve" "runs apply with -auto-approve"
assert_contains "$LOG" "-var-file=terraform.tfvars.json" "passes the tfvars file"

echo "== the module is copied into OUTPUT_DIR, not executed in place =="
assert_eq "marker" "$(cat "$TMP/out/MARKER" 2>/dev/null || echo missing)" "module files copied to OUTPUT_DIR"
if grep -q -- "-chdir" "$TMP/tofu.log"; then
  echo "  FAIL do_tofu used -chdir into the shared module directory" >&2
  FAILURES=$((FAILURES + 1))
else
  echo "  ok   no -chdir into the shared module directory"
fi

echo "== tfvars are written as JSON =="
assert_eq "ok" "$(jq -e . "$TMP/out/terraform.tfvars.json" >/dev/null 2>&1 && echo ok || echo bad)" "terraform.tfvars.json is valid JSON"
assert_eq "svc-1" "$(jq -r '.service_id' "$TMP/out/terraform.tfvars.json")" "tfvars content written verbatim"
assert_eq "number" "$(jq -r '.disk_size_gb | type' "$TMP/out/terraform.tfvars.json")" "numeric types survive"

echo "== destroy =="
: > "$TMP/tofu.log"
run_do_tofu destroy
assert_contains "$(cat "$TMP/tofu.log")" "destroy -auto-approve" "runs destroy with -auto-approve"

echo "== a copied module never clobbers a file only OUTPUT_DIR has =="
: > "$TMP/tofu.log"
echo 'local_only = true' > "$TMP/out/sensitive.auto.tfvars"
run_do_tofu apply
assert_eq "local_only = true" "$(cat "$TMP/out/sensitive.auto.tfvars")" "OUTPUT_DIR-only files survive the copy"

echo "== NP_SKIP_TOFU=true skips tofu entirely =="
: > "$TMP/tofu.log"
(
  export PATH="$SCRIPT_DIR/stub-bin:$PATH" TOFU_STUB_LOG="$TMP/tofu.log"
  export OUTPUT_DIR="$TMP/out3"; mkdir -p "$OUTPUT_DIR"
  # Deliberately point at a module dir that does not exist, and an action of
  # destroy — exactly what the environment would look like inherited from an
  # earlier build_context after build_permissions_context's early exit. If
  # NP_SKIP_TOFU did not short-circuit, do_tofu's own module-dir check would
  # also refuse this, but the point of the test is that tofu is never even
  # considered: the stub log must stay empty.
  export TOFU_MODULE_DIR="$TMP/does-not-exist"
  printf 'bucket = "b"\nprefix = "p"\n' > "$OUTPUT_DIR/backend.hcl"; export TOFU_VARIABLES='{}'
  export TOFU_ACTION=destroy
  export NP_SKIP_TOFU=true
  bash "$SERVICE_PATH/scripts/do_tofu" >/dev/null 2>&1
) && SKIP_RC=0 || SKIP_RC=$?
assert_eq "0" "$SKIP_RC" "do_tofu exits 0 when NP_SKIP_TOFU=true"
assert_eq "0" "$(wc -l < "$TMP/tofu.log" | tr -d '[:space:]')" "tofu was never invoked when NP_SKIP_TOFU=true"

echo "== do_tofu refuses to run against a TOFU_MODULE_DIR that does not exist (defence in depth) =="
: > "$TMP/tofu.log"
(
  export PATH="$SCRIPT_DIR/stub-bin:$PATH" TOFU_STUB_LOG="$TMP/tofu.log"
  export OUTPUT_DIR="$TMP/out4"; mkdir -p "$OUTPUT_DIR"
  export TOFU_MODULE_DIR="$TMP/does-not-exist"
  printf 'bucket = "b"\nprefix = "p"\n' > "$OUTPUT_DIR/backend.hcl"; export TOFU_VARIABLES='{}'
  export TOFU_ACTION=destroy
  unset NP_SKIP_TOFU
  bash "$SERVICE_PATH/scripts/do_tofu" >/dev/null 2>&1
) && MISSING_RC=0 || MISSING_RC=$?
assert_eq "1" "$MISSING_RC" "do_tofu fails when TOFU_MODULE_DIR does not exist"
assert_eq "0" "$(wc -l < "$TMP/tofu.log" | tr -d '[:space:]')" "tofu was never invoked against a missing module dir"

echo "== TOFU_ACTION defaults to apply =="
: > "$TMP/tofu.log"
(
  export PATH="$SCRIPT_DIR/stub-bin:$PATH" TOFU_STUB_LOG="$TMP/tofu.log"
  export OUTPUT_DIR="$TMP/out2"; mkdir -p "$OUTPUT_DIR"
  printf 'bucket = "b"\nprefix = "p"\n' > "$OUTPUT_DIR/backend.hcl"
  export TOFU_MODULE_DIR="$TMP/module" TOFU_VARIABLES='{}'
  unset TOFU_ACTION
  bash "$SERVICE_PATH/scripts/do_tofu" >/dev/null 2>&1
)
assert_contains "$(cat "$TMP/tofu.log")" "apply -auto-approve" "missing TOFU_ACTION defaults to apply"

echo "== a missing backend.hcl fails hard, without running tofu =="
: > "$TMP/tofu.log"
(
  export PATH="$SCRIPT_DIR/stub-bin:$PATH" TOFU_STUB_LOG="$TMP/tofu.log"
  export OUTPUT_DIR="$TMP/out-nobackend"; mkdir -p "$OUTPUT_DIR"
  export TOFU_MODULE_DIR="$TMP/module" TOFU_VARIABLES='{}' TOFU_ACTION=apply
  bash "$SERVICE_PATH/scripts/do_tofu" >/dev/null 2>&1
) && RC=0 || RC=1
assert_eq "1" "$RC" "do_tofu fails when backend.hcl is missing"
assert_eq "0" "$(grep -c "apply" "$TMP/tofu.log" || true)" "never reaches tofu apply without a backend"

echo "== the real modules ship no backend.hcl the copy could clobber =="
for m in deployment permissions; do
  assert_eq "absent" "$([ -e "$SERVICE_PATH/$m/backend.hcl" ] && echo present || echo absent)" "$m/ has no backend.hcl"
done

echo "== a value that looks like a flag stays data =="
: > "$TMP/tofu.log"
(
  export PATH="$SCRIPT_DIR/stub-bin:$PATH" TOFU_STUB_LOG="$TMP/tofu.log"
  export OUTPUT_DIR="$TMP/out-flag"; mkdir -p "$OUTPUT_DIR"
  printf 'bucket = "b"\nprefix = "p"\n' > "$OUTPUT_DIR/backend.hcl"
  export TOFU_MODULE_DIR="$TMP/module" TOFU_ACTION=apply
  export TOFU_VARIABLES='{"database_name":"x -destroy -var-file=/etc/passwd"}'
  bash "$SERVICE_PATH/scripts/do_tofu" >/dev/null 2>&1
)
assert_eq "tofu apply -auto-approve -var-file=terraform.tfvars.json" "$(grep '^tofu apply' "$TMP/tofu.log")" "apply argv is fixed"
assert_eq "x -destroy -var-file=/etc/passwd" "$(jq -r '.database_name' "$TMP/out-flag/terraform.tfvars.json")" "the value lands in the tfvars file verbatim"

# plan_with <type> <actions JSON> — a one-resource plan, as `tofu show -json` prints it.
plan_with() {
  jq -nc --arg t "$1" --argjson a "$2" \
    '{resource_changes: [{address: ($t + ".x"), type: $t, change: {actions: $a}}]}'
}

echo "== without TOFU_PROTECTED_TYPES (link actions) apply runs directly =="
: > "$TMP/tofu.log"
run_do_tofu apply
assert_eq "0" "$(grep -c "^tofu plan" "$TMP/tofu.log" || true)" "no plan without protected types"

export TOFU_PROTECTED_TYPES='["google_sql_database_instance","google_sql_database"]'

echo "== apply checks a saved plan, then applies exactly that plan =="
: > "$TMP/tofu.log"
run_do_tofu apply
LOG=$(cat "$TMP/tofu.log")
assert_contains "$LOG" "plan -input=false -out=tfplan -var-file=terraform.tfvars.json" "plans into a file first"
assert_contains "$LOG" "show -json tfplan" "reads the saved plan"
assert_contains "$LOG" "apply -auto-approve -input=false tfplan" "applies the saved plan, not a fresh one"
assert_eq "absent" "$([ -e "$TMP/out/tfplan" ] && echo present || echo absent)" "the saved plan (secrets in clear text) is removed"

echo "== an in-place version upgrade is applied =="
: > "$TMP/tofu.log"
export TOFU_STUB_PLAN_JSON
TOFU_STUB_PLAN_JSON=$(plan_with google_sql_database_instance '["update"]')
run_do_tofu apply && RC=0 || RC=$?
assert_eq "0" "$RC" "an update-in-place plan on the instance passes"

echo "== a plan that replaces the instance is refused =="
: > "$TMP/tofu.log"
TOFU_STUB_PLAN_JSON=$(plan_with google_sql_database_instance '["delete","create"]')
run_do_tofu apply && RC=0 || RC=$?
assert_eq "1" "$RC" "do_tofu fails when the plan replaces the instance"
assert_eq "0" "$(grep -c "^tofu apply" "$TMP/tofu.log" || true)" "tofu apply never runs"

echo "== a plan that destroys the database is refused =="
: > "$TMP/tofu.log"
TOFU_STUB_PLAN_JSON=$(plan_with google_sql_database '["delete"]')
run_do_tofu apply && RC=0 || RC=$?
assert_eq "1" "$RC" "do_tofu fails when the plan destroys the database"

echo "== replacing an unprotected resource (the admin user) is still applied =="
TOFU_STUB_PLAN_JSON=$(plan_with google_sql_user '["delete","create"]')
run_do_tofu apply && RC=0 || RC=$?
assert_eq "0" "$RC" "a user replacement passes"

echo "== destroy is not routed through the plan check =="
: > "$TMP/tofu.log"
TOFU_STUB_PLAN_JSON=$(plan_with google_sql_database_instance '["delete"]')
run_do_tofu destroy && RC=0 || RC=$?
assert_eq "0" "$RC" "destroy still runs"
assert_eq "0" "$(grep -c "^tofu plan" "$TMP/tofu.log" || true)" "no plan on destroy"
unset TOFU_STUB_PLAN_JSON TOFU_PROTECTED_TYPES

echo "== sourced like a workflow step, do_tofu lets the next step run =="
# The workflow runs `KEY=value source "step" && ...` in one shell: an exit on
# success would skip every later step (write link outputs) and still succeed.
# sourced_then_next <protected types json or empty> [TOFU_STUB_FAIL value]
#   — prints what ran after the step and the exit code. The engine sources each
#   step in the middle of an && chain, where bash 4+ ignores set -e inside the
#   sourced file; a copy without -e behaves that way on any bash, so a failed
#   tofu command has to stop the step on its own. "plan-left" means the saved
#   plan was still on disk when the next step started.
sed 's/^set -euo pipefail$/set -uo pipefail/' "$SERVICE_PATH/scripts/do_tofu" > "$TMP/do_tofu-no-e"
sourced_then_next() {
  rm -rf "$TMP/out-src"
  (
    export PATH="$SCRIPT_DIR/stub-bin:$PATH" TOFU_STUB_LOG="$TMP/tofu-src.log"
    export OUTPUT_DIR="$TMP/out-src" TOFU_MODULE_DIR="$TMP/module" TOFU_ACTION=apply
    mkdir -p "$OUTPUT_DIR"
    printf 'bucket = "b"\nprefix = "p"\n' > "$OUTPUT_DIR/backend.hcl"
    export TOFU_VARIABLES='{"service_id":"svc-1"}'
    if [ -n "$1" ]; then export TOFU_PROTECTED_TYPES="$1"; fi
    export TOFU_STUB_FAIL="${2:-}"
    bash -c 'source "$1" >/dev/null 2>&1 && { [ -e "$OUTPUT_DIR/tfplan" ] && echo plan-left; echo next-step-ran; }' _ "$TMP/do_tofu-no-e"
    echo "rc=$?"
  )
}
# went_on <output> — yes when the next step ran or the step exited with 0.
went_on() {
  case "$1" in
    *next-step-ran*|*rc=0*) echo yes ;;
    *) echo no ;;
  esac
}
PROTECTED='["google_sql_database_instance"]'
assert_eq "$(printf 'next-step-ran\nrc=0')" "$(sourced_then_next '')" "a plain apply (link actions) lets the next step run"
assert_eq "$(printf 'next-step-ran\nrc=0')" "$(sourced_then_next "$PROTECTED")" "a checked apply lets the next step run, with the saved plan already removed"
for failing in plan show show-empty apply; do
  out=$(sourced_then_next "$PROTECTED" "$failing")
  assert_eq "no" "$(went_on "$out")" "a failed tofu $failing stops the workflow with an error"
  assert_eq "absent" "$([ -e "$TMP/out-src/tfplan" ] && echo present || echo absent)" "a failed tofu $failing leaves no plan behind"
done
for failing in init apply; do
  out=$(sourced_then_next '' "$failing")
  assert_eq "no" "$(went_on "$out")" "a failed tofu $failing on a plain apply stops the workflow with an error"
done

finish_tests
