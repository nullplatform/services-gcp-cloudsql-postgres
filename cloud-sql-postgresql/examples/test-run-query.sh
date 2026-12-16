#!/bin/bash
# run-ddl-query / run-dml-query: validate_query_type, build_query_role_context and run_query with
# stubbed np, tofu and psql. Nothing connects anywhere.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVICE_PATH="$(dirname "$SCRIPT_DIR")"
source "$SCRIPT_DIR/lib/assert.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/module"
echo 'output "noop" { value = "noop" }' > "$TMP/module/main.tf"

SECRET="s3cr3t-admin-pw"
ROLE_SECRET="r0le-pw-not-admin"

# run_query <query_type> <query> [extra env assignments...] — prints the exit code.
run_query() {
  local qtype="$1" query="$2"; shift 2
  rm -rf "$TMP/out" "$TMP"/*.log; mkdir -p "$TMP/out"
  printf 'bucket = "b"\nprefix = "p"\n' > "$TMP/out/backend.hcl"
  (
    export PATH="$SCRIPT_DIR/stub-bin:$PATH"
    export NP_STUB_LOG="$TMP/np.log" TOFU_STUB_LOG="$TMP/tofu.log" PSQL_STUB_LOG="$TMP/psql.log"
    export SERVICE_PATH OUTPUT_DIR="$TMP/out" TOFU_MODULE_DIR="$TMP/module"
    export CONTEXT='{"id":"act-1"}'
    export QUERY="$query" QUERY_TYPE="$qtype"
    export TOFU_STUB_OUTPUT_hostname="10.0.0.5" TOFU_STUB_OUTPUT_port="5432"
    export TOFU_STUB_OUTPUT_database_name="appdb" TOFU_STUB_OUTPUT_admin_login="npadmin"
    export TOFU_STUB_OUTPUT_admin_password="$SECRET"
    if [ "$qtype" = "dml" ]; then
      # A DML runs in the query role's state: permissions/ outputs, no admin.
      unset TOFU_STUB_OUTPUT_admin_login TOFU_STUB_OUTPUT_admin_password
      export TOFU_STUB_OUTPUT_username="u_query_dml" TOFU_STUB_OUTPUT_password="$ROLE_SECRET"
    fi
    for kv in "$@"; do export "${kv?}"; done
    # "-" stands for a type that was never set.
    if [ "$qtype" = "-" ]; then unset QUERY_TYPE; fi
    bash "$SERVICE_PATH/scripts/run_query" > "$TMP/stdout.log" 2>&1
  ) && echo 0 || echo 1
}

echo "== DDL runs as the admin, over TLS, from a file =="
assert_eq "0" "$(run_query ddl 'CREATE TABLE t (id int);')" "ddl exits 0"
assert_eq "1" "$(grep -c 'psql -h 10.0.0.5 -p 5432 -U npadmin -d appdb -v ON_ERROR_STOP=1 --single-transaction -f ' "$TMP/psql.log")" "psql targets the state's host, database and admin; DDL in one transaction"
assert_eq "1" "$(grep -c 'PGSSLMODE=require PGPASSWORD_SET=yes' "$TMP/psql.log")" "TLS required and password passed by environment"
assert_eq "0" "$(grep -c -- ' -t -A' "$TMP/psql.log" || true)" "ddl output is not tuples-only"

echo "== the admin password never reaches the logs or the results =="
assert_eq "0" "$(cat "$TMP/stdout.log" "$TMP/np.log" "$TMP/psql.log" 2>/dev/null | grep -c "$SECRET" || true)" "password absent from stdout, np calls and psql argv"
assert_eq "absent" "$(compgen -G "$TMP/out/*.sql" >/dev/null && echo present || echo absent)" "the query file is removed"

echo "== the action id only names files =="
run_query ddl 'CREATE TABLE t (id int);' 'CONTEXT={"id":"../../x"}' >/dev/null
assert_eq "absent" "$([ -e "$TMP/x.txt" ] || compgen -G "$TMP/query-output-*" >/dev/null && echo present || echo absent)" "the output stays in the output directory"

echo "== a server notice does not end up in the result =="
run_query dml 'SELECT 1' 'PSQL_STUB_OUTPUT=[{"a":1}]' 'PSQL_STUB_STDERR=NOTICE:  something' >/dev/null
assert_eq '[{"a":1}]' "$(cat "$TMP/out/query-output-act-1.txt")" "only the rows are in the output file"

echo "== a DML connects as the query role, never as the administrator =="
run_query dml 'SELECT 1' >/dev/null
assert_eq "1" "$(grep -c -- '-U u_query_dml ' "$TMP/psql.log")" "dml connects as u_query_dml"
assert_eq "0" "$(grep -c -- '-U npadmin' "$TMP/psql.log" || true)" "dml never connects as the administrator"
assert_eq "0" "$(cat "$TMP/stdout.log" "$TMP/np.log" "$TMP/psql.log" 2>/dev/null | grep -c "$ROLE_SECRET" || true)" "the role password reaches no log"
assert_eq "1" "$(run_query dml 'SELECT 1' TOFU_STUB_OUTPUT_username= TOFU_STUB_OUTPUT_password= TOFU_STUB_OUTPUT_admin_login=npadmin "TOFU_STUB_OUTPUT_admin_password=$SECRET")" "a DML with no query role in its state fails"
assert_eq "absent" "$([ -s "$TMP/psql.log" ] && echo present || echo absent)" "and does not fall back to the administrator"

echo "== a missing or unknown query type stops before connecting =="
for qt in - "" "admin" "DDL"; do
  assert_eq "1" "$(run_query "$qt" 'CREATE TABLE t (id int);')" "QUERY_TYPE='$qt' fails"
  assert_eq "absent" "$([ -s "$TMP/tofu.log" ] && echo present || echo absent)" "QUERY_TYPE='$qt' reads no state"
  assert_eq "absent" "$([ -s "$TMP/psql.log" ] && echo present || echo absent)" "QUERY_TYPE='$qt' runs no psql"
done

echo "== build_query_role_context =="
# brc <context json> — runs the script, prints its exit code; exports land in $TMP/brc.env
brc() {
  rm -f "$TMP/brc.env" "$TMP/np-brc.log"
  (
    export PATH="$SCRIPT_DIR/stub-bin:$PATH" NP_STUB_LOG="$TMP/np-brc.log" SERVICE_PATH
    export TFSTATE_BUCKET="tf-bucket" TFSTATE_PREFIX="cloud-sql-postgresql/svc-1/deployment"
    export CONTEXT="$1"
    # shellcheck source=/dev/null
    source "$SERVICE_PATH/scripts/build_query_role_context" >/dev/null 2>&1
    printf 'OUTPUT_DIR=%s\nTOFU_MODULE_DIR=%s\nTOFU_VARIABLES=%s\n' "$OUTPUT_DIR" "$TOFU_MODULE_DIR" "$TOFU_VARIABLES" > "$TMP/brc.env"
  ) && echo 0 || echo 1
}
CTX='{"id":"act-9","service":{"id":"svc-1","attributes":{"hostname":"10.0.0.5"}}}'
assert_eq "0" "$(brc "$CTX")" "prepares the query role run"
BRC_DIR=$(sed -n 's/^OUTPUT_DIR=//p' "$TMP/brc.env")
BRC_VARS=$(sed -n 's/^TOFU_VARIABLES=//p' "$TMP/brc.env")
assert_eq "/tmp/np-query-svc-1" "$BRC_DIR" "one working directory per service, reused by every DML action"
assert_eq "$SERVICE_PATH/permissions" "$(sed -n 's/^TOFU_MODULE_DIR=//p' "$TMP/brc.env")" "uses the permissions module"
assert_eq 'prefix = "cloud-sql-postgresql/svc-1/query-roles/dml"' "$(grep prefix "$BRC_DIR/backend.hcl")" "in its own state, next to the links"
assert_eq "u_query_dml read-write cloud-sql-postgresql/svc-1/deployment" "$(jq -r '"\(.username) \(.access_level) \(.deployment_state_prefix)"' <<< "$BRC_VARS")" "read-write role that only reads the deployment state"
rm -rf "$BRC_DIR"
assert_eq "1" "$(brc '{"id":"act-9","service":{"id":"svc-1","attributes":{}}}')" "no hostname: refuses"
assert_eq "1" "$(grep -c 'no instance to run the query against' "$TMP/np-brc.log")" "and says why in the action results"
assert_eq "1" "$(brc '{"id":"../..","service":{"id":"svc-1","attributes":{"hostname":"10.0.0.5"}}}')" "an action id with no usable characters is refused"

echo "== query output stays out of the log =="
run_query dml 'SELECT 1' PSQL_STUB_OUTPUT=secret-row-value >/dev/null
assert_eq "0" "$(grep -c 'secret-row-value' "$TMP/stdout.log" || true)" "rows are not printed to the log"
assert_eq "600" "$(stat -c '%a' "$TMP/out/query-output-act-1.txt" 2>/dev/null || stat -f '%Lp' "$TMP/out/query-output-act-1.txt")" "the output file is owner-only"
(
  export PATH="$SCRIPT_DIR/stub-bin:$PATH" NP_STUB_LOG="$TMP/np.log"
  export QUERY_OUTPUT_FILE="$TMP/out/query-output-act-1.txt" QUERY_TYPE=dml
  bash "$SERVICE_PATH/scripts/emit_query_result" >/dev/null 2>&1
)
assert_eq "absent" "$([ -e "$TMP/out/query-output-act-1.txt" ] && echo present || echo absent)" "the output file is removed once published"

echo "== DML is tuples-only =="
assert_eq "0" "$(run_query dml 'INSERT INTO t VALUES (1);')" "dml exits 0"
assert_eq "1" "$(grep -c -- '-t -A -F' "$TMP/psql.log")" "dml uses -t -A -F"
assert_eq "1" "$(grep -c -- '-v ON_ERROR_STOP=1 --single-transaction -t -A -F' "$TMP/psql.log")" "several DML statements run in one transaction that stops on the first error"

echo "== a failing statement fails the action and reports the error =="
assert_eq "1" "$(run_query ddl 'DROP TABLE missing;' PSQL_STUB_FAIL=true)" "failing query exits 1"
assert_eq "1" "$(grep -c 'np service action update --results {"error": ".*does not exist' "$TMP/np.log")" "error sent to the action results"
assert_eq "0" "$(find "$TMP/out" -name 'query-*' | wc -l | tr -d ' ')" "a failed query leaves no query, output or error file behind"

echo "== no instance in the state: fails before psql =="
assert_eq "1" "$(run_query ddl 'CREATE TABLE t (id int);' TOFU_STUB_OUTPUT_hostname=)" "missing hostname exits 1"
assert_eq "absent" "$([ -s "$TMP/psql.log" ] && echo present || echo absent)" "psql never ran"

echo "== validate_query_type: allowlist per statement, query read as data =="
# vq <type> <query> — prints the exit code; the exported QUERY lands in a file.
vq() {
  (
    export PATH="$SCRIPT_DIR/stub-bin:$PATH" NP_STUB_LOG="$TMP/np-vq.log"
    export QUERY_TYPE="$1"
    CONTEXT=$(jq -nc --arg q "$2" '{parameters: {query: $q}}')
    export CONTEXT
    # shellcheck source=/dev/null
    source "$SERVICE_PATH/scripts/validate_query_type" >/dev/null 2>&1
    printf '%s' "$QUERY" > "$TMP/vq-query.txt"
  ) && echo 0 || echo 1
}
assert_eq "0" "$(vq ddl 'ALTER TABLE t ADD COLUMN c int')" "ddl accepts ALTER"
assert_eq "0" "$(vq ddl $'CREATE TABLE t (id int);\nCREATE INDEX i ON t (id);')" "ddl accepts several DDL statements"
assert_eq "1" "$(vq ddl 'DELETE FROM t')" "ddl refuses DML"
assert_eq "1" "$(vq ddl 'GRANT ALL ON t TO someone')" "ddl refuses GRANT"
assert_eq "1" "$(vq ddl 'CREATE ROLE intruder LOGIN')" "ddl refuses role statements"
assert_eq "1" "$(vq ddl 'ALTER USER npadmin WITH PASSWORD x')" "ddl refuses user statements"
assert_eq "1" "$(vq ddl 'ALTER DEFAULT PRIVILEGES GRANT ALL ON TABLES TO PUBLIC')" "ddl refuses default privileges"
assert_eq "1" "$(vq ddl 'CREATE EXTENSION dblink')" "ddl refuses extensions"
assert_eq "1" "$(vq ddl 'ALTER TABLE t OWNER TO someone')" "ddl refuses ownership changes"
assert_eq "1" "$(vq ddl 'DROP OWNED BY someone')" "ddl refuses DROP OWNED"
assert_eq "1" "$(vq ddl $'drop\n  owned by someone CASCADE')" "ddl refuses DROP OWNED in any case or spacing"
assert_eq "0" "$(vq ddl 'ALTER SEQUENCE s OWNED BY t.id')" "a sequence OWNED BY its column is fine"
assert_eq "0" "$(vq ddl 'ALTER TABLE t DROP owned_by')" "dropping a column named owned_by is fine"
assert_eq "0" "$(vq ddl 'ALTER TABLE t DROP user_id')" "dropping a column whose name starts with user is fine"
assert_eq "0" "$(vq ddl 'ALTER TABLE t DROP COLUMN group_name, ADD COLUMN role_name text')" "column names that start with group or role are fine"
assert_eq "1" "$(vq ddl 'DROP USER someone')" "ddl still refuses DROP USER"
assert_eq "1" "$(vq ddl 'CREATE RULE r AS ON INSERT TO t DO INSTEAD NOTHING')" "ddl refuses rules"
assert_eq "1" "$(vq ddl 'create or replace rule r as on update to t do also nothing')" "ddl refuses rules in any case"
rm -f "$TMP/np-vq.log"; vq ddl 'DROP OWNED BY someone' >/dev/null
assert_eq "1" "$(grep -c 'found: DROP OWNED\.' "$TMP/np-vq.log" || true)" "the DROP OWNED refusal names the statement"
rm -f "$TMP/np-vq.log"; vq ddl 'DROP ROLE someone' >/dev/null
assert_eq "1" "$(grep -c 'found: DROP ROLE\.' "$TMP/np-vq.log" || true)" "the refusal names the statement"
assert_eq "1" "$(vq ddl "CREATE FUNCTION f() RETURNS void LANGUAGE sql AS 'GRANT r TO u'")" "ddl refuses GRANT inside a function body"
assert_eq "1" "$(vq ddl "CREATE FUNCTION f() RETURNS void LANGUAGE sql AS 'REVOKE r FROM u'")" "ddl refuses REVOKE inside a function body"
assert_eq "1" "$(vq ddl 'CREATE SCHEMA s AUTHORIZATION someone')" "ddl refuses AUTHORIZATION"
assert_eq "1" "$(vq ddl "CREATE FUNCTION f() RETURNS int LANGUAGE sql AS 'SELECT 1'")" "ddl refuses functions"
assert_eq "1" "$(vq ddl "CREATE OR REPLACE PROCEDURE p() LANGUAGE sql AS 'SELECT 1'")" "ddl refuses procedures"
assert_eq "1" "$(vq ddl "CREATE TABLE t (c text DEFAULT U&'!0041' UESCAPE '!')")" "ddl refuses UESCAPE"
assert_eq "0" "$(vq ddl 'CREATE TABLE grants_log (id int)')" "a table named grants_log is fine"
assert_eq "0" "$(vq ddl 'CREATE TABLE users (id int)')" "a table named users is fine"
assert_eq "0" "$(vq dml 'INSERT INTO t VALUES (1)')" "dml accepts INSERT"
assert_eq "1" "$(vq dml 'DROP TABLE t')" "dml refuses DDL"
assert_eq "1" "$(vq dml $'SELECT 1;\nDROP TABLE t')" "a DDL on a later line is refused"
assert_eq "1" "$(vq dml 'INSERT INTO t VALUES (1); /* hidden */ DROP TABLE t')" "a DDL after a comment is refused"
assert_eq "1" "$(vq dml "INSERT INTO t VALUES ('--'); DROP TABLE t")" "a comment marker inside a string cannot hide a statement"
assert_eq "1" "$(vq dml "INSERT INTO t VALUES ('/*'); DROP TABLE t; SELECT '*/'")" "nor a block-comment marker"
assert_eq "1" "$(vq dml "INSERT INTO t VALUES ('a;b')")" "a semicolon inside a string fails closed"
assert_eq "1" "$(vq dml "DO \$\$ BEGIN EXECUTE 'DROP TABLE t'; END \$\$")" "DO blocks are refused"
assert_eq "1" "$(vq dml "COPY t FROM PROGRAM 'id'")" "COPY is refused"
assert_eq "1" "$(vq dml 'SELECT 1 \! id')" "a psql meta-command is refused"
assert_eq "1" "$(vq dml 'SELECT 1; SELECT 2')" "a SELECT runs alone"
assert_eq "1" "$(vq dml '   ')" "an empty query is refused"
assert_eq "1" "$(vq dml 'SELECT 1; (DROP TABLE t)')" "a statement not starting with a word is refused"
assert_eq "0" "$(vq dml 'select * from t;')" "a lower-case SELECT passes"
assert_eq "SELECT COALESCE(json_agg(row_to_json(t)), '[]'::json) FROM (select * from t) t;" "$(cat "$TMP/vq-query.txt")" "and is wrapped to return JSON"
: > "$TMP/np-vq.log"
vq dml 'INSERT INTO t VALUES ($(touch '"$TMP"'/pwned))' >/dev/null
assert_eq "absent" "$([ -e "$TMP/pwned" ] && echo present || echo absent)" "the query is never run by the shell"

echo "== every error payload fits both action result schemas =="
# run-dml-query declares results as an array of objects and run-ddl-query as a
# string: an error payload carries only "error", or the API rejects it and the
# action fails with no message.
# run_query clears $TMP/*.log: collect every case's np calls in a .txt.
: > "$TMP/payloads.txt"
run_query dml 'SELECT 1' TOFU_STUB_OUTPUT_username= TOFU_STUB_OUTPUT_password= >/dev/null
cat "$TMP/np.log" >> "$TMP/payloads.txt"
for qt in dml ddl; do
  run_query "$qt" 'SELECT * FROM missing' PSQL_STUB_FAIL=true >/dev/null
  cat "$TMP/np.log" >> "$TMP/payloads.txt"
done
rm -f "$TMP/np-vq.log"
vq dml 'DROP TABLE t' >/dev/null; vq ddl 'CREATE ROLE x' >/dev/null
cat "$TMP/np-vq.log" >> "$TMP/payloads.txt"
PAYLOADS=$(sed -n 's/^np service action update --results //p' "$TMP/payloads.txt")
assert_eq "5" "$(printf '%s\n' "$PAYLOADS" | grep -c .)" "five error payloads were sent"
assert_eq "0" "$(printf '%s\n' "$PAYLOADS" | jq -c 'select(has("results"))' | grep -c . || true)" "no error payload carries results"

finish_tests
