#!/bin/bash
#
# This file is part of openmediavault-rclone.
#
# @license   https://www.gnu.org/licenses/gpl.html GPL Version 3
# @copyright Copyright (c) 2026 openmediavault-rclone contributors
#
# Live tests of the Rclone RPC service. Run as root on an openmediavault
# system with the plugin installed and at least one shared folder and one
# rclone remote:
#
#     sudo ./tests/test-rpc.sh
#
# Creates throw-away jobs (never applied, never run), checks what setJob
# accepts and refuses and what getJobList returns, deletes them, and applies
# the module again so no pending change is left behind. No remote is
# contacted and no existing job is changed.

set -uo pipefail

PASS=0
FAIL=0
CREATED=()

rpc() { omv-rpc -u admin Rclone "$1" "${2:-{\}}" 2>&1; }

ok() { PASS=$((PASS + 1)); echo "  ok    $1"; }
bad() { FAIL=$((FAIL + 1)); echo "  FAIL  $1"; echo "        $2" | head -3; }

cleanup() {
    for uuid in "${CREATED[@]}"; do
        rpc deleteJob "{\"uuid\":\"${uuid}\"}" >/dev/null
    done
    if [ "${WAS_DIRTY}" = "no" ]; then
        omv-rpc -u admin Config applyChanges \
            '{"modules":["rclone"],"force":false}' >/dev/null 2>&1
    fi
}

if [ "$(id -u)" -ne 0 ]; then
    echo "Run as root." >&2
    exit 2
fi
grep -q '"rclone"' /var/lib/openmediavault/dirtymodules.json && WAS_DIRTY=yes || WAS_DIRTY=no
trap cleanup EXIT

SF=$(omv-rpc -u admin ShareMgmt getList '{"start":0,"limit":1}' |
    python3 -I -c 'import json,sys; print(json.load(sys.stdin)["data"][0]["uuid"])')
REMOTE=$(rpc enumerateRemotes | python3 -I -c 'import json,sys; print(json.load(sys.stdin)[0]["name"])')
. /etc/default/openmediavault
NEWUUID="${OMV_CONFIGOBJECT_NEW_UUID}"
echo "shared folder ${SF}, remote ${REMOTE}"

# job JSON with overrides: job key=value ... (values are JSON)
job() {
    python3 -I - "$NEWUUID" "$SF" "$REMOTE" "$@" <<'EOF'
import json, sys
new, sf, remote, *pairs = sys.argv[1:]
job = {"uuid": new, "enable": False, "comment": "rpc test", "sharedfolderref": sf,
       "subpath": "", "remote": remote, "remotepath": "rpc-test", "mode": "copy",
       "schedule": "daily", "time": "03:00", "oncalendar": "", "persistent": True,
       "bwlimit": "", "fastlist": True, "timeout": 1, "excludes": "",
       "extraargs": "", "sendemail": False}
for pair in pairs:
    key, value = pair.split("=", 1)
    job[key] = json.loads(value)
print(json.dumps(job))
EOF
}

accept() {
    local name="$1"; shift
    local out
    out=$(rpc setJob "$(job "$@")")
    if uuid=$(echo "${out}" | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["uuid"])' 2>/dev/null); then
        CREATED+=("${uuid}")
        LAST="${out}"
        ok "${name}"
    else
        bad "${name}" "${out}"
    fi
}

refuse() {
    local name="$1"; shift
    local out
    out=$(rpc setJob "$(job "$@")")
    if echo "${out}" | python3 -I -c 'import json,sys; json.load(sys.stdin)["uuid"]' 2>/dev/null; then
        CREATED+=("$(echo "${out}" | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["uuid"])')")
        bad "${name}" "accepted: ${out}"
    else
        ok "${name}"
    fi
}

field() { echo "${LAST}" | python3 -I -c "import json,sys; print(json.load(sys.stdin)[\"$1\"])"; }

echo "setJob accepts"
accept "a plain job"
accept "trailing whitespace and newline are trimmed" 'comment="  spaced \n"' 'remotepath="dir \n"'
[ "$(field comment)" = "spaced" ] && ok "  comment stored trimmed" || bad "  comment stored trimmed" "$(field comment)"
accept "a custom schedule" 'schedule="custom"' 'oncalendar="Mon..Fri *-*-* 22:30:00"'
accept "allowed extra options" 'extraargs="--transfers 4 --drive-chunk-size=64M --max-depth=-1"'
accept "a disabled job on a missing remote" 'remote="no-such-remote"'

echo "setJob refuses"
refuse "a backslash in the name (unit line continuation)" 'comment="a\\\\b"'
refuse "a control character in the name" 'comment="a\u0007b"'
refuse "a name over 100 characters" "comment=\"$(printf 'x%.0s' $(seq 101))\""
refuse "an enabled job on a missing remote" 'enable=true' 'remote="no-such-remote"'
refuse "a '..' sub-folder" 'subpath="a/../../etc"'
refuse "a remote path starting with '-'" 'remotepath="--config=/tmp/x"'
refuse "an invalid calendar expression" 'schedule="custom"' 'oncalendar="not a date"'
refuse "a calendar expression starting with '-'" 'schedule="custom"' 'oncalendar="-x"'
refuse "a calendar that never elapses again" 'schedule="custom"' 'oncalendar="2020-01-01 00:00:00"'
refuse "an empty custom calendar" 'schedule="custom"' 'oncalendar=""'
refuse "a short option (-nv)" 'extraargs="-nv"'
refuse "a reserved option (--config)" 'extraargs="--config /tmp/x"'
refuse "a reserved prefix (--stats-log-level)" 'extraargs="--stats-log-level DEBUG"'
refuse "a reserved prefix (--log-format)" 'extraargs="--log-format date"'
refuse "a reserved prefix (--rc-addr)" 'extraargs="--rc-addr=:5572"'
refuse "a time limit of 0 hours" 'timeout=0'

echo "getJobList"
LIST=$(rpc getJobList '{"start":0,"limit":-1}')
CHECK=$(echo "${LIST}" | python3 -I -c '
import json, sys
uuid = sys.argv[1]
rows = [r for r in json.load(sys.stdin)["data"] if r["uuid"] == uuid]
r = rows[0]
problems = []
if r["laststart"] is not None: problems.append("laststart %r" % r["laststart"])
if r["nextrun"] is not None: problems.append("nextrun %r (disabled job)" % r["nextrun"])
if r["result"] != "never": problems.append("result %r" % r["result"])
if not r["resulttext"]: problems.append("no resulttext")
print("; ".join(problems))
' "${CREATED[0]}")
[ -z "${CHECK}" ] && ok "a job that never ran: null dates, result never, resulttext set" || bad "never-run job row" "${CHECK}"

echo
echo "${PASS} passed, ${FAIL} failed"
[ "${FAIL}" -eq 0 ]
