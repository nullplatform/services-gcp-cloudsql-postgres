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
LOCKED='{"deletion_protection":true,"name":"db-1","settings":[{"tier":"db-g1-small","deletion_protection_enabled":true}]}'
UNLOCKED='{"deletion_protection":false,"name":"db-1","settings":[{"tier":"db-g1-small","deletion_protection_enabled":false}]}'

# run_unlock [VAR=value...] — prints the exit code.
run_unlock() {
  rm -rf "$TMP/out"; mkdir -p "$TMP/out"; : > "$TMP/tofu.log"
  printf 'bucket = "b"\nprefix = "p"\n' > "$TMP/out/backend.hcl"
  (
    export PATH="$SCRIPT_DIR/stub-bin:$PATH" TOFU_STUB_LOG="$TMP/tofu.log"
    export OUTPUT_DIR="$TMP/out" TOFU_MODULE_DIR="$TMP/module"
    export TOFU_VARIABLES='{"service_id":"svc-1","deletion_protection":false}'
    export TOFU_STUB_STATE_LIST="$INSTANCE"
    local kv
    for kv in "$@"; do export "${kv?}"; done
    bash "$SERVICE_PATH/scripts/unlock_deletion_protection" >/dev/null 2>&1
  ) && echo 0 || echo 1
}

echo "== a plan that only flips the two guards is applied =="
assert_eq "0" "$(run_unlock "TOFU_STUB_PLAN_JSON=$(change '["update"]' "$LOCKED" "$UNLOCKED")")" "unlock passes"
assert_contains "$(cat "$TMP/tofu.log")" "apply -auto-approve -input=false unlock.tfplan" "applies the checked plan"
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

echo "== no instance in the state: nothing to unlock =="
assert_eq "0" "$(run_unlock TOFU_STUB_STATE_LIST=)" "exits 0"
assert_eq "0" "$(grep -c '^tofu plan' "$TMP/tofu.log" || true)" "no plan, no apply"

echo "== it never runs outside the delete action =="
assert_eq "1" "$(run_unlock 'TOFU_VARIABLES={"deletion_protection":true}')" "refuses with deletion_protection on"

finish_tests
