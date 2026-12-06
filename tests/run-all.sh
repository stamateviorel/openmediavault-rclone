#!/bin/bash
#
# This file is part of openmediavault-rclone.
#
# @license   https://www.gnu.org/licenses/gpl.html GPL Version 3
# @copyright Copyright (c) 2026 openmediavault-rclone contributors
#
# Run every test of openmediavault-rclone.
#
#     ./tests/run-all.sh             static checks + runner tests
#     sudo ./tests/run-all.sh        also the live RPC tests (on an OMV system)
#     sudo ./tests/run-all.sh --no-rpc
#
# A check whose tool is missing (php, python3-yaml) is reported as SKIP.

set -uo pipefail

cd "$(dirname "$0")/.."
RUN_RPC=1
[ "${1:-}" = "--no-rpc" ] && RUN_RPC=0
RESULTS=()
FAILED=0

suite() {
    local name="$1"; shift
    echo "=== ${name}"
    if "$@"; then
        RESULTS+=("PASS  ${name}")
    else
        RESULTS+=("FAIL  ${name}")
        FAILED=1
    fi
}
skip() { RESULTS+=("SKIP  $1 ($2)"); }

php_lint() {
    local f rc=0
    for f in $(find usr -name '*.inc' -o -name '*.php' | sort); do
        php -l "$f" >/dev/null || { echo "  $f"; rc=1; }
    done
    return $rc
}

json_valid() {
    python3 -I -c '
import json, sys
for path in sys.argv[1:]:
    with open(path) as f:
        json.load(f)
' $(find usr -name '*.json' | sort)
}

yaml_valid() {
    # The same order as omv-mkworkbench: parse, then the _() markers.
    python3 -I -c '
import sys, yaml
bad = 0
for path in sys.argv[1:]:
    try:
        with open(path) as f:
            yaml.safe_load(f)
    except yaml.YAMLError as e:
        print("  %s: %s" % (path, e)); bad = 1
sys.exit(bad)
' $(find usr/share/openmediavault/workbench -name '*.yaml' | sort)
}

shell_syntax() {
    local f rc=0
    for f in debian/postinst debian/prerm debian/postrm scripts/*.sh tests/*.sh \
            usr/share/openmediavault/confdb/create.d/*.sh; do
        bash -n "$f" || rc=1
    done
    return $rc
}

pot_complete() {
    # Every _("...") of the YAML has an entry in the .pot (scripts/build-pot.sh).
    local pot=usr/share/openmediavault/locale/openmediavault-rclone.pot rc=0 m
    while IFS= read -r m; do
        grep -qF "msgid \"${m}\"" "${pot}" || { echo "  not in .pot: ${m}"; rc=1; }
    done < <(grep -oh '_("[^"]*")' -r usr/share/openmediavault/workbench | \
        sed 's/^_("//; s/")$//' | sort -u)
    return $rc
}

if command -v php >/dev/null; then suite "PHP syntax" php_lint; else skip "PHP syntax" "no php"; fi
suite "JSON files parse" json_valid
if python3 -I -c 'import yaml' 2>/dev/null; then
    suite "Workbench YAML parses" yaml_valid
else
    skip "Workbench YAML parses" "no python3-yaml"
fi
suite "Shell syntax" shell_syntax
suite "Translation template complete" pot_complete
suite "Runner tests" python3 -I tests/test_runner.py
if [ "${RUN_RPC}" -eq 1 ] && [ "$(id -u)" -eq 0 ] && command -v omv-rpc >/dev/null; then
    suite "Live RPC tests" tests/test-rpc.sh
else
    skip "Live RPC tests" "needs root on openmediavault"
fi

echo
printf '%s\n' "${RESULTS[@]}"
exit ${FAILED}
