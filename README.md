# openmediavault-rclone

rclone sync jobs for OpenMediaVault 8: copy or mirror a shared folder to any
rclone remote (Google Drive, OneDrive, S3, SFTP, ...) on a schedule, and see
in the web UI how every job went.

## What it does

- **Services > Rclone > Jobs**: add, edit, delete and enable jobs. Per job:
  source shared folder (+ optional sub-folder), remote and path on it, mode
  `sync` (mirror: deletes on the remote what is gone here) or `copy` (never
  deletes), schedule (hourly / daily / weekly / monthly or any systemd
  `OnCalendar` expression), catch-up after a missed run, bandwidth limit,
  `--fast-list`, a time limit, exclude patterns, extra rclone options and an
  e-mail on failure.
- Per job **Run now**, **Stop** and **Log**, and status columns: result,
  last start / end, duration, next run, files copied / deleted, errors, bytes.
- **Services > Rclone > Remotes**: the remotes in rclone.conf (name and type
  only, never credentials) and, on request, `rclone about` (total / used /
  free / trash).
- A **dashboard widget** "Rclone jobs": one tile per job, green / red / amber.
- **Diagnostics > System Logs > Rclone - Jobs**: one line per finished run.

Creating a remote is left to `rclone config` in a terminal (for example
WeTTY), like the core OneDrive plugin does: most providers need a browser login.

## How it works

| piece | where |
|---|---|
| jobs | config database `conf.service.rclone.job` (`/config/services/rclone/jobs/job`) |
| units | salt state `omv-salt deploy run rclone` renders `/etc/systemd/system/openmediavault-rclone-<uuid>.{service,timer}` (`Type=oneshot`, `Nice=10`, idle I/O) |
| runner | `/usr/sbin/omv-rclone-run <uuid>` reads `/var/lib/openmediavault/rclone/jobs/<uuid>.json`, runs rclone with an argument list (no shell), writes `/var/lib/openmediavault/rclone/status/<uuid>.json` |
| logs | `/var/log/openmediavault-rclone/<uuid>.log` (rclone's own log), `jobs.log` (one line per run); logrotate weekly / 50 MB, 8 kept |
| rclone.conf | `/root/.config/rclone/rclone.conf`; override with `OMV_RCLONE_CONFIG` in `/etc/default/openmediavault` |

Safety rules built in:

- A run whose source file system is **not mounted refuses to start**: a sync
  from an empty mount point would delete everything on the remote.
- The web UI never contacts the remote on page load; the counts come from the
  status file, parsed from the part of the log that run wrote.
- Run now is refused while there are unapplied changes (the unit on disk
  would not match the job on screen).
- Extra options cannot override the options the plugin sets or change what
  the log says: the list (`--config`, `--bwlimit`, `--exclude-from`,
  `--stats*`, `--log-*`, `--dump*`, `--rc*`, ...) is
  `/usr/share/openmediavault/rclone/reserved-options.json`, read by both
  the web UI and the runner; short options (`-nv`) are refused.
- A run that passes the job's time limit is stopped and recorded as
  failed; a run started right after boot waits up to 5 minutes for its
  file system.
- Removing the package stops and deletes its units; purging also removes its
  configuration and status. rclone.conf (remotes, tokens) is never touched.

## Building

```sh
./scripts/build-pot.sh            # after changing a string (needs gettext)
dpkg-buildpackage -us -uc -b      # in a debian:trixie container
apt install ./openmediavault-rclone_*_all.deb
```

The OpenMediaVault 7 version is on branch `7.x`.

## Local only: not in any repository (decided 06/12/2026)

This package exists only here and as an installed .deb on the NAS. No apt
repository carries it, so **no OpenMediaVault update will ever update it**.
Contributing it to the openmediavault core was prepared and then dropped
on the owner's decision (issue openmediavault/openmediavault#2355, closed
"not planned"; the omv-extras maintainer pointed out that most users want
encrypted backups, not plain files on the remote). Do not propose it
upstream again. `docs/upstream-pr.md` and `scripts/export-upstream.sh` are
kept only as a record.

## Upgrading OpenMediaVault on a system that runs this plugin

Before:

- Note the jobs (`omv-rpc -u admin Rclone getJobList '{"start":0,"limit":-1}'`)
  and keep a copy of `/etc/openmediavault/config.xml`.
- Never **purge** the package: removing keeps the jobs in the config
  database, purging deletes them. If apt wants to remove it during the
  upgrade (its `Depends` no longer satisfied), let it be removed, not purged.

After a point release (8.x to 8.y):

- `dpkg -l openmediavault-rclone`, Services > Rclone loads,
  `systemctl list-timers 'openmediavault-rclone-*'` shows every enabled job,
  `sudo ./tests/run-all.sh` on the NAS passes, Run now ends in `success`.

After a release upgrade (8 to 9, Debian 13 to 14):

1. Branch the current state as `8.x` (like `7.x`), port on `main`: check
   the core plugins of the new release for changed PHP, workbench YAML,
   salt and debian/ conventions.
2. Version `9.0.0-1`, `Depends: openmediavault (>= 9...)`, build in a
   container of the new Debian release, run `./tests/run-all.sh`.
3. Install the new .deb on the NAS, apply only this module
   (`omv-salt deploy run rclone`, never a global deploy), then the checks
   above. The jobs come back from the config database.
4. Never re-enable the old hand-made `rclone-sync.timer` on the NAS while a
   plugin job runs the same sync.

## Tests

```sh
./tests/run-all.sh                # PHP/JSON/YAML/shell checks, runner tests
sudo ./tests/run-all.sh           # on an OMV system: also the live RPC tests
```

`tests/test_runner.py` runs the runner end to end against a fake rclone
(success, failure, stop, time limit, refused options, unmounted source).
`tests/test-rpc.sh` creates throw-away disabled jobs, checks what the RPC
accepts and refuses, and removes them again.

License: GPL-3+.
