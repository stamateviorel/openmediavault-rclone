# openmediavault-rclone

rclone sync jobs for OpenMediaVault 7: copy or mirror a shared folder to any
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
- Extra options cannot override the options the plugin sets (`--config`,
  `--log-file`, `--bwlimit`, `--exclude-from`, ...).
- Removing the package stops and deletes its units; purging also removes its
  configuration and status. rclone.conf (remotes, tokens) is never touched.

## Building

```sh
dpkg-buildpackage -us -uc -b      # in a debian:bookworm container
apt install ./openmediavault-rclone_*_all.deb
```

License: GPL-3+.
