#!/bin/bash
#
# This file is part of openmediavault-rclone.
#
# @license   https://www.gnu.org/licenses/gpl.html GPL Version 3
# @copyright Copyright (c) 2026 openmediavault-rclone contributors
#
# Export the plugin into a clone of the openmediavault repository
# (https://github.com/openmediavault/openmediavault) as ONE commit on a new
# branch, in the form the core plugins have:
#
#     scripts/export-upstream.sh --target ~/src/openmediavault \
#         --author "Jane Doe <jane@example.org>" [--branch rclone-plugin] \
#         [--issue https://github.com/openmediavault/openmediavault/issues/N]
#
# What changes on the way:
#   - deb/openmediavault-rclone/ gets the tracked files of this repository,
#     minus what only this repository needs (README, docs, COPYING, its own
#     php-cs-fixer config and .pot script, the 8.0.1 confdb migration: no
#     upstream install ever had the old job layout).
#   - every file header becomes the core header with --author;
#     the maintainer scripts get one too.
#   - debian/: the changelog restarts at 8.0-1 "Initial release.",
#     Maintainer and copyright name --author, rules includes
#     ../openmediavault.mk unconditionally, .gitignore as in the core plugins.
#   - deb/.tx/config gets the Transifex resource.
#
# The commit carries an Assisted-by trailer and NO Signed-off-by: the DCO
# sign-off is the contributor's own statement and must be added by them
# (git commit --amend -s) after reviewing the change. Nothing is pushed.

set -euo pipefail

SRC=$(cd "$(dirname "$0")/.." && pwd)
TARGET=""
AUTHOR=""
BRANCH="rclone-plugin"
ISSUE=""
ASSISTED="Claude Opus 5.5"

while [ $# -gt 0 ]; do
	case "$1" in
		--target) TARGET="$2"; shift 2 ;;
		--author) AUTHOR="$2"; shift 2 ;;
		--branch) BRANCH="$2"; shift 2 ;;
		--issue) ISSUE="$2"; shift 2 ;;
		--assisted-by) ASSISTED="$2"; shift 2 ;;
		*) echo "unknown argument: $1" >&2; exit 2 ;;
	esac
done

if [ -z "${TARGET}" ] || [ -z "${AUTHOR}" ]; then
	echo "usage: $0 --target <openmediavault clone> --author 'Name <email>'" >&2
	exit 2
fi
if ! [[ "${AUTHOR}" =~ ^[^\<\>]+\ \<[^\<\>@]+@[^\<\>]+\>$ ]]; then
	echo "--author must look like 'Name <email>'" >&2
	exit 2
fi
if [ ! -f "${TARGET}/deb/openmediavault.mk" ] || [ ! -f "${TARGET}/deb/.tx/config" ]; then
	echo "${TARGET} is not a clone of the openmediavault repository" >&2
	exit 2
fi
if [ -n "$(git -C "${TARGET}" status --porcelain)" ]; then
	echo "${TARGET} has uncommitted changes" >&2
	exit 2
fi
if git -C "${TARGET}" rev-parse --verify --quiet "refs/heads/${BRANCH}" >/dev/null; then
	echo "branch ${BRANCH} exists already in ${TARGET}" >&2
	exit 2
fi
if [ -n "$(git -C "${SRC}" status --porcelain --untracked-files=no)" ]; then
	echo "${SRC} has uncommitted changes: export a committed state" >&2
	exit 2
fi

PKG=openmediavault-rclone
DEST="${TARGET}/deb/${PKG}"
if [ -e "${DEST}" ]; then
	echo "${DEST} exists already" >&2
	exit 2
fi

git -C "${TARGET}" switch --quiet --create "${BRANCH}"
mkdir -p "${DEST}"

# The tracked files, minus what only this repository needs.
git -C "${SRC}" ls-files -z | grep -zv \
	-e '^\.gitignore$' -e '^\.php-cs-fixer\.dist\.php$' -e '^COPYING$' \
	-e '^README\.md$' -e '^docs/' -e '^scripts/' \
	-e '^usr/share/openmediavault/confdb/migrations\.d/' |
	(cd "${SRC}" && xargs -0 cp --parents -t "${DEST}")

python3 -I - "${DEST}" "${AUTHOR}" "$(date -R)" <<'EOF'
import os
import re
import sys

dest, author, now = sys.argv[1:]
name = author.split(" <")[0]
year = now.split()[3]

BODY = [
    "This file is part of OpenMediaVault.",
    "",
    "@license   https://www.gnu.org/licenses/gpl.html GPL Version 3",
    f"@author    {author}",
    f"@copyright Copyright (c) {year} {name}",
    "",
    "OpenMediaVault is free software: you can redistribute it and/or modify",
    "it under the terms of the GNU General Public License as published by",
    "the Free Software Foundation, either version 3 of the License, or",
    "any later version.",
    "",
    "OpenMediaVault is distributed in the hope that it will be useful,",
    "but WITHOUT ANY WARRANTY; without even the implied warranty of",
    "MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the",
    "GNU General Public License for more details.",
    "",
    "You should have received a copy of the GNU General Public License",
    "along with OpenMediaVault. If not, see <https://www.gnu.org/licenses/>.",
]


def header(prefix):
    return [(prefix + line).rstrip() for line in BODY]


def rewrite(path):
    with open(path, encoding="utf-8") as f:
        lines = f.read().split("\n")
    start = next((i for i, line in enumerate(lines[:10])
                  if "This file is part of openmediavault-rclone." in line),
                 None)
    if start is None:
        return False
    prefix = lines[start][:lines[start].index("This file")]
    end = None
    for marker in ("<https://www.gnu.org/licenses/>.",
                   "any later version.", "@copyright"):
        hits = [i for i in range(start, min(start + 25, len(lines)))
                if marker in lines[i]]
        if hits:
            end = hits[-1]
            break
    lines[start:end + 1] = header(prefix)
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))
    return True


changed = 0
for root, _, files in os.walk(dest):
    for fn in files:
        changed += rewrite(os.path.join(root, fn))

# The maintainer scripts carry the header too, as in the core plugins.
for script in ("postinst", "postrm", "prerm"):
    path = os.path.join(dest, "debian", f"openmediavault-rclone.{script}")
    with open(path, encoding="utf-8") as f:
        lines = f.read().split("\n")
    assert lines[0].startswith("#!"), path
    lines[1:1] = ["#"] + header("# ")
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))

leftover = []
for root, _, files in os.walk(dest):
    for fn in files:
        path = os.path.join(root, fn)
        with open(path, encoding="utf-8", errors="replace") as f:
            if "openmediavault-rclone contributors" in f.read():
                leftover.append(path)
if leftover:
    sys.exit("header not rewritten in: " + ", ".join(leftover))
print(f"headers rewritten in {changed} files + 3 maintainer scripts")

# debian/
deb = os.path.join(dest, "debian")
with open(os.path.join(deb, "changelog"), "w", encoding="utf-8") as f:
    f.write("openmediavault-rclone (8.0-1) stable; urgency=medium\n\n"
            "  * Initial release.\n\n"
            f" -- {author}  {now}\n")

path = os.path.join(deb, "control")
with open(path, encoding="utf-8") as f:
    control = f.read()
control, n = re.subn(r"^Maintainer: .*$", f"Maintainer: {author}", control,
                     flags=re.M)
assert n == 1
with open(path, "w", encoding="utf-8") as f:
    f.write(control)

with open(os.path.join(deb, "copyright"), "w", encoding="utf-8") as f:
    f.write("Format: https://www.debian.org/doc/packaging-manuals/"
            "copyright-format/1.0/\n"
            f"Upstream-Contact: {author}\n"
            "Source: https://www.openmediavault.org\n\n"
            "Files: *\n"
            f"Copyright: {year} {name}\n"
            "License: GPL-3\n")

path = os.path.join(deb, "rules")
with open(path, encoding="utf-8") as f:
    rules = f.read()
guarded = re.compile(r"# The shared openmediavault build targets.*?\nendif\n",
                     re.S)
rules, n = guarded.subn("include ../openmediavault.mk\n", rules)
assert n == 1
with open(path, "w", encoding="utf-8") as f:
    f.write(rules)

with open(os.path.join(deb, ".gitignore"), "w", encoding="utf-8") as f:
    f.write("/openmediavault-rclone/\n/files\n/*.debhelper.log\n"
            "/*.postinst.debhelper\n/*.postrm.debhelper\n/*.substvars\n"
            "/*-stamp\n/.debhelper/\n")

# Transifex resource, in alphabetical order.
tx = os.path.join(dest, "..", ".tx", "config")
with open(tx, encoding="utf-8") as f:
    text = f.read()
entry = ("[o:openmediavault:p:openmediavault:r:openmediavault-rclone]\n"
         "file_filter = openmediavault-rclone/usr/share/openmediavault/"
         "locale/<lang>/openmediavault-rclone.po\n"
         "source_file = openmediavault-rclone/usr/share/openmediavault/"
         "locale/openmediavault-rclone.pot\n"
         "source_lang = en\ntype = PO\n\n")
sections = list(re.finditer(r"^\[o:openmediavault:p:openmediavault:r:"
                            r"([^\]]+)\]$", text, re.M))
after = next((m for m in sections if m.group(1) > "openmediavault-rclone"),
             None)
pos = after.start() if after else len(text)
if after is None and not text.endswith("\n\n"):
    entry = "\n" + entry.rstrip("\n") + "\n"
text = text[:pos] + entry + text[pos:]
with open(tx, "w", encoding="utf-8") as f:
    f.write(text)
EOF

MSG=$(mktemp)
trap 'rm -f "${MSG}"' EXIT
{
	echo "Add openmediavault-rclone plugin"
	echo
	echo "Scheduled rclone jobs that sync or copy a shared folder to any"
	echo "rclone remote (Google Drive, OneDrive, S3, SFTP, ...). Each job is"
	echo "its own systemd service and timer generated by Salt; the workbench"
	echo "shows the jobs with their state, last result, next run, transfer"
	echo "counts and log, a remotes page (rclone about), a dashboard widget"
	echo "and a log viewer. Remotes are created with 'rclone config' and are"
	echo "never written by the plugin."
	echo
	echo "A run refuses to start when the shared folder's file system is not"
	echo "mounted, so a sync can not empty the remote from an empty mount"
	echo "point. Extra rclone options are checked against a list of options"
	echo "the runner owns (logging, stats, config, rc)."
	echo
	echo "Tests: tests/test_runner.py (runner unit tests) and tests/run-all.sh"
	echo "(static checks; with root on an openmediavault system also the live"
	echo "RPC tests of tests/test-rpc.sh). They are not installed."
	if [ -n "${ISSUE}" ]; then
		echo
		echo "Fixes: ${ISSUE}"
	fi
	echo
	echo "Assisted-by: ${ASSISTED}"
} >"${MSG}"

git -C "${TARGET}" add "deb/${PKG}" deb/.tx/config
git -C "${TARGET}" -c user.name="${AUTHOR%% <*}" \
	-c user.email="$(echo "${AUTHOR}" | sed 's/.*<\(.*\)>/\1/')" \
	commit --quiet --file "${MSG}"
git -C "${TARGET}" log --stat --format='%h %an <%ae>%n%n%B' -1 | tail -n +1
echo
echo "Exported to ${TARGET} on branch ${BRANCH}. Nothing was pushed."
echo "Review it, then sign it off yourself: git commit --amend -s"
