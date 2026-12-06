#!/bin/sh
#
# This file is part of openmediavault-rclone.
#
# @license   https://www.gnu.org/licenses/gpl.html GPL Version 3
# @copyright Copyright (c) 2026 openmediavault-rclone contributors
#
# Rebuild usr/share/openmediavault/locale/openmediavault-rclone.pot from the
# _("...") strings of the workbench YAML and the gettext("...") strings of the
# PHP files, with the same xgettext options as openmediavault's own
# omv_build_pot target. Needs gettext (xgettext). Run from anywhere.

set -e

cd "$(dirname "$0")/.."
PACKAGE=openmediavault-rclone
POT_DIR=usr/share/openmediavault/locale
POT=${POT_DIR}/${PACKAGE}.pot
ARGS="--keyword=_ --output-dir=${POT_DIR} --output=${PACKAGE}.pot --force-po \
    --no-location --no-wrap --sort-output --package-name=${PACKAGE} \
    --from-code=UTF-8 --join-existing"

mkdir -p "${POT_DIR}"
: > "${POT}"
# The YAML strings are written '_("...")' (quoted, see the workbench files);
# xgettext's C parser would read the single quotes as a character literal and
# skip them, so the _("...") calls are copied into a C file first.
STUB=$(mktemp --suffix=.c)
trap 'rm -f "${STUB}"' EXIT
find usr/share/openmediavault/workbench -iname '*.yaml' -type f | sort | \
    xargs -r python3 -I -c '
import re, sys
for path in sys.argv[1:]:
    with open(path, encoding="utf-8") as f:
        for m in re.finditer(r"_\(\"((?:[^\"\\\\]|\\\\.)*)\"\)", f.read()):
            print("_(\"%s\");" % m.group(1))
' > "${STUB}"
xgettext ${ARGS} --language=C "${STUB}"
find usr/share/openmediavault -iname '*.inc' -type f | sort | \
    xargs -r xgettext ${ARGS} --language=PHP
# Like upstream: the '#, c-format' comments confuse Transifex.
sed -i '/^#, c-format/d' "${POT}"
# A stable file: no creation date, so it only changes when a string does.
sed -i '/^"POT-Creation-Date: /d' "${POT}"
echo "$(grep -c '^msgid "..*"' "${POT}") strings in ${POT}"
