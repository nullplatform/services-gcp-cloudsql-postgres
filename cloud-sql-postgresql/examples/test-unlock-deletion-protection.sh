#!/bin/bash
# unlock_deletion_protection: the first step of the delete action. Stubbed
# tofu; nothing reaches GCP.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVICE_PATH="$(dirname "$SCRIPT_DIR")"
source "$SCRIPT_DIR/lib/assert.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/module"
echo 'output "noop" { value = "noop" }' > "$TMP/module/main.tf"

INSTANCE="google_sql_database_instance.instance"

# change <actions JSON> <before JSON> <after JSON> — one instance change, as
# `tofu show -json` prints it.
change() {
  jq -nc --arg addr "$INSTANCE" --argjson a "$1" --argjson b "$2" --argjson af "$3" \
    '{resource_changes: [{address: $addr, type: "google_sql_database_instance", change: {actions: $a, before: $b, after: $af}}]}'
}
# state_with <tier> — the current state as `tofu show -json` prints it, with
# the instance as Cloud SQL has it.
state_with() {
  jq -nc --arg tier "$1" '{values: {root_module: {resources: [{address: "google_sql_database_instance.instance", values: {
    name: "db-real", project: "proj-real", region: "southamerica-east1", database_version: "POSTGRES_17",
    settings: [{tier: $tier, disk_size: 20, availability_type: "ZONAL",
                ip_configuration: [{private_network: "projects/p/global/networks/n"}],
                backup_configuration: [{backup_retention_settings: [{retained_backups: 5}]}],
                user_labels: {"managed-by": "nullplatform", "service-id": "svc-1", team: "x"}}]}}]}}}'
}
LOCKED='{"deletion_protection":true,"name":"db-1","settings":[{"tier":"db-g1-small","deletion_protection_enabled":true}]}'
UNLOCKED='{"deletion_protection":false,"name":"db-1","settings":[{"tier":"db-g1-small","deletion_protection_enabled":false}]}'

# run_unlock [VAR=value...] — prints the exit code.
run_unlock() {
  rm -rf "$TMP/out"; mkdir -p "$TMP/out"; : > "$TMP/tofu.log"; : > "$TMP/np.log"
  printf 'bucket = "b"\nprefix = "p"\n' > "$TMP/out/backend.hcl"
  (
    export PATH="$SCRIPT_DIR/stub-bin:$PATH" TOFU_STUB_LOG="$TMP/tofu.log" NP_STUB_LOG="$TMP/np.log"
    export OUTPUT_DIR="$TMP/out" TOFU_MODULE_DIR="$TMP/module"
    export TOFU_VARIABLES='{"service_id":"svc-1","deletion_protection":false}'
    export TOFU_STUB_STATE_LIST="$INSTANCE"
    TOFU_STUB_STATE_JSON=$(state_with db-g1-small); export TOFU_STUB_STATE_JSON
    local kv
    for kv in "$@"; do export "${kv?}"; done
    bash "$SERVICE_PATH/scripts/unlock_deletion_protection" >/dev/null 2>&1
  ) && echo 0 || echo 1
}

echo "== a plan that only flips the two guards is applied =="
assert_eq "0" "$(run_unlock "TOFU_STUB_PLAN_JSON=$(change '["update"]' "$LOCKED" "$UNLOCKED")")" "unlock passes"
assert_contains "$(cat "$TMP/tofu.log")" "apply -auto-approve -input=false unlock.tfplan" "applies the checked plan"
assert_contains "$(cat "$TMP/tofu.log")" "plan -input=false -target=google_sql_database_instance.instance -out=unlock.tfplan" "plans the instance alone, so a database or user a half-finished create left out is not created"
assert_eq "absent" "$([ -e "$TMP/out/unlock.tfplan" ] && echo present || echo absent)" "the saved plan is removed"

echo "== an instance already unlocked (created before this version) is a no-op =="
assert_eq "0" "$(run_unlock "TOFU_STUB_PLAN_JSON=$(change '["no-op"]' "$UNLOCKED" "$UNLOCKED")")" "no-op passes"

echo "== any other change on the instance is refused =="
DRIFT=$(echo "$UNLOCKED" | jq -c '.settings[0].tier = "db-f1-micro"')
assert_eq "1" "$(run_unlock "TOFU_STUB_PLAN_JSON=$(change '["update"]' "$LOCKED" "$DRIFT")")" "a tier change with the unlock is refused"
assert_eq "0" "$(grep -c '^tofu apply' "$TMP/tofu.log" || true)" "and nothing is applied"
assert_eq "1" "$(run_unlock "TOFU_STUB_PLAN_JSON=$(change '["delete","create"]' "$LOCKED" "$UNLOCKED")")" "a replacement is refused"
OTHER=$(jq -nc '{resource_changes: [{address: "google_sql_user.admin", type: "google_sql_user", change: {actions: ["update"], before: {}, after: {}}}]}')
assert_eq "1" "$(run_unlock "TOFU_STUB_PLAN_JSON=$OTHER")" "a change on another resource is refused"

echo "== a field removed or a list shortened with the unlock is refused =="
WITH_FLAGS=$(echo "$LOCKED" | jq -c '.settings[0].database_flags = [{"name":"a","value":"1"}] | .settings[0].user_labels = {"team":"x"}')
NO_FLAGS=$(echo "$UNLOCKED" | jq -c '.settings[0].database_flags = [] | .settings[0].user_labels = {"team":"x"}')
NO_LABEL=$(echo "$UNLOCKED" | jq -c '.settings[0].database_flags = [{"name":"a","value":"1"}] | .settings[0].user_labels = {}')
assert_eq "1" "$(run_unlock "TOFU_STUB_PLAN_JSON=$(change '["update"]' "$WITH_FLAGS" "$NO_FLAGS")")" "an emptied list is refused"
assert_eq "1" "$(run_unlock "TOFU_STUB_PLAN_JSON=$(change '["update"]' "$WITH_FLAGS" "$NO_LABEL")")" "a removed label is refused"
UNKNOWN=$(jq -nc --argjson b "$LOCKED" --argjson a "$(echo "$UNLOCKED" | jq -c 'del(.name)')" \
  '{resource_changes: [{address: "google_sql_database_instance.instance", type: "google_sql_database_instance", change: {actions: ["update"], before: $b, after: $a, after_unknown: {name: true}}}]}')
assert_eq "0" "$(run_unlock "TOFU_STUB_PLAN_JSON=$UNKNOWN")" "a value the plan does not know yet is not a difference"

echo "== the plan uses the instance as it is in the state, not the service attributes =="
# A create that failed leaves the attributes at the specification defaults
# (db-g1-small, 16, 10 GB) while the instance has what was asked for.
assert_eq "0" "$(run_unlock "TOFU_STUB_STATE_JSON=$(state_with db-f1-micro)" "TOFU_STUB_PLAN_JSON=$(change '["update"]' "$LOCKED" "$UNLOCKED")" 'TOFU_VARIABLES={"service_id":"svc-1","deletion_protection":false,"tier":"db-g1-small","postgres_version":"16","disk_size_gb":10,"high_availability":false,"backup_retention_days":7,"labels":{},"region":"","network":"","instance_name":"x","project_id":"p"}')" "unlock passes"
TFVARS=$(cat "$TMP/out/terraform.tfvars.json")
assert_eq "db-f1-micro" "$(printf '%s' "$TFVARS" | jq -r .tier)" "tier from the state"
assert_eq "17" "$(printf '%s' "$TFVARS" | jq -r .postgres_version)" "version from the state"
assert_eq "20 5 false" "$(printf '%s' "$TFVARS" | jq -r '"\(.disk_size_gb) \(.backup_retention_days) \(.high_availability)"')" "disk, backups and HA from the state"
assert_eq "db-real proj-real southamerica-east1 projects/p/global/networks/n" "$(printf '%s' "$TFVARS" | jq -r '"\(.instance_name) \(.project_id) \(.region) \(.network)"')" "names and network from the state, even when the delete brings them empty"
assert_eq '{"team":"x"}' "$(printf '%s' "$TFVARS" | jq -c .labels)" "labels from the state, without the ones the module adds"
assert_eq "false svc-1" "$(printf '%s' "$TFVARS" | jq -r '"\(.deletion_protection) \(.service_id)"')" "the guards stay off and the service id is kept"
assert_eq "1" "$(run_unlock TOFU_STUB_FAIL=show-state)" "a failed state read stops the unlock"
assert_eq "0" "$(grep -c '^tofu plan' "$TMP/tofu.log" || true)" "and nothing is planned"
assert_eq "1" "$(run_unlock 'TOFU_STUB_STATE_JSON={"values":{"root_module":{"resources":[]}}}')" "a state without the instance's values stops the unlock"

echo "== no instance in the state: nothing to unlock =="
assert_eq "0" "$(run_unlock TOFU_STUB_STATE_LIST=)" "exits 0"
assert_eq "0" "$(grep -c '^tofu plan' "$TMP/tofu.log" || true)" "no plan, no apply"

echo "== it never runs outside the delete action =="
assert_eq "1" "$(run_unlock 'TOFU_VARIABLES={"deletion_protection":true}')" "refuses with deletion_protection on"

echo "== sourced like a workflow step (bash 4+: no set -e), the destroy still runs =="
# The engine sources each step in an && chain, where bash 4+ ignores set -e in
# the sourced file; a copy without -e behaves that way on any bash.
sed 's/^set -euo pipefail$/set -uo pipefail/' "$SERVICE_PATH/scripts/unlock_deletion_protection" > "$TMP/unlock-no-e"
# sourced_unlock [VAR=value...] — prints what ran after the step and its exit code.
sourced_unlock() {
  rm -rf "$TMP/out"; mkdir -p "$TMP/out"; : > "$TMP/tofu.log"; : > "$TMP/np.log"
  printf 'bucket = "b"\nprefix = "p"\n' > "$TMP/out/backend.hcl"
  (
    export PATH="$SCRIPT_DIR/stub-bin:$PATH" TOFU_STUB_LOG="$TMP/tofu.log" NP_STUB_LOG="$TMP/np.log"
    export OUTPUT_DIR="$TMP/out" TOFU_MODULE_DIR="$TMP/module"
    export TOFU_VARIABLES='{"service_id":"svc-1","deletion_protection":false}'
    export TOFU_STUB_STATE_LIST="$INSTANCE"
    TOFU_STUB_STATE_JSON=$(state_with db-g1-small); export TOFU_STUB_STATE_JSON
    local kv
    for kv in "$@"; do export "${kv?}"; done
    bash -c 'source "$1" >/dev/null 2>&1 && { [ -e "$OUTPUT_DIR/unlock.tfplan" ] && echo plan-left; echo destroy-ran; }' _ "$TMP/unlock-no-e"
    echo "rc=$?"
  )
}
# went_on <output> — yes when the destroy ran or the step exited with 0.
went_on() {
  case "$1" in
    *destroy-ran*|*rc=0*) echo yes ;;
    *) echo no ;;
  esac
}
UNLOCK_PLAN_JSON="TOFU_STUB_PLAN_JSON=$(change '["update"]' "$LOCKED" "$UNLOCKED")"
assert_eq "$(printf 'destroy-ran\nrc=0')" "$(sourced_unlock "$UNLOCK_PLAN_JSON")" "after an unlock the destroy runs, with the saved plan already removed"
assert_eq "$(printf 'destroy-ran\nrc=0')" "$(sourced_unlock TOFU_STUB_STATE_LIST=)" "with no instance in the state the destroy still runs"
for failing in init state plan show show-state show-plan show-empty apply; do
  out=$(sourced_unlock "$UNLOCK_PLAN_JSON" "TOFU_STUB_FAIL=$failing")
  assert_eq "no" "$(went_on "$out")" "a failed tofu $failing stops the delete with an error"
  assert_eq "absent" "$([ -e "$TMP/out/unlock.tfplan" ] && echo present || echo absent)" "a failed tofu $failing leaves no plan behind"
done
assert_eq "no" "$(went_on "$(sourced_unlock "TOFU_STUB_PLAN_JSON=$(change '["delete","create"]' "$LOCKED" "$UNLOCKED")")")" "a refused plan stops the delete with an error"

echo "== the action's messages say when the guards are off =="
sourced_unlock "$UNLOCK_PLAN_JSON" >/dev/null || true
assert_contains "$(cat "$TMP/np.log")" '--messages [{"level":"info","message":"Deletion protection is now off on this instance. If the delete does not finish, the next update on the service turns it back on."}]' "after the unlock apply, the action says the guards are off and how to turn them back on"
assert_contains "$(sourced_unlock "$UNLOCK_PLAN_JSON" TOFU_STUB_FAIL=apply)" "rc=3" "a failed unlock apply exits with tofu's own exit code"
assert_contains "$(cat "$TMP/np.log")" '"level":"error","message":"The delete stopped while turning deletion protection off' "a failed unlock apply says the instance may be left without the guards"
sourced_unlock "TOFU_STUB_PLAN_JSON=$(change '["delete","create"]' "$LOCKED" "$UNLOCKED")" >/dev/null || true
assert_eq "0" "$(grep -c -- '--messages' "$TMP/np.log" || true)" "a refused plan applies nothing and says nothing about the guards"

finish_tests
