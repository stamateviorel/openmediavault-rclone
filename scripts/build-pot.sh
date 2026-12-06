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
find usr/share/openmediavault/workbench -iname '*.yaml' -type f | sort | \
	xargs -r xgettext ${ARGS} --language=C
find usr/share/openmediavault -iname '*.inc' -type f | sort | \
	xargs -r xgettext ${ARGS} --language=PHP
# Like upstream: the '#, c-format' comments confuse Transifex.
sed -i '/^#, c-format/d' "${POT}"
# A stable file: no creation date, so it only changes when a string does.
sed -i '/^"POT-Creation-Date: /d' "${POT}"
echo "$(grep -c '^msgid "..*"' "${POT}") strings in ${POT}"
