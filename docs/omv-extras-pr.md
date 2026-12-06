# Draft PR description for omv-extras (not sent; needs the owner's OK)

**New plugin: openmediavault-rclone, scheduled rclone sync/copy jobs with status (OMV 8)**

There is no rclone plugin for OMV 7 or 8 today (the old OMV 4 one only mounted
remotes and used the removed ExtJS UI). This adds one, built like the core
rsync / onedrive plugins:

- Services > Rclone > Jobs: shared folder (+ sub-folder) to `remote:path`,
  `sync` or `copy`, schedule presets or any systemd `OnCalendar`, catch-up of
  missed runs, bandwidth limit, `--fast-list`, time limit, exclude patterns,
  extra options (checked against a shared list: the plugin's own options,
  `--stats*`, `--log-*`, `--dump*`, `--rc*` and short options are refused),
  e-mail on failure. Run now / Stop / Log per job; status columns (result, last start,
  duration, next run, copied, deleted, errors, bytes).
- Services > Rclone > Remotes: names and types from rclone.conf, `rclone
  about` on request. Remotes are created with `rclone config` in a terminal,
  as the onedrive plugin leaves its OAuth login to the shell.
- Dashboard widget (one tile per job) and a Diagnostics log (one line per run).

Implementation: one `Type=oneshot` service + timer per job rendered by the
salt state `rclone` from `conf.service.rclone.job`; a small Python runner
(`omv-rclone-run`) runs rclone with an argument list (no shell) and writes a
per-job status JSON parsed from that run's log segment, so page loads never
contact the remote. A run refuses to start when the source file system is not
mounted (a sync from an empty mount point would wipe the remote). Remove
stops and deletes the units; purge drops the config; rclone.conf is never
touched. Depends on Debian's `rclone`.

Tested on OMV 8.8.3 (Debian 13, PHP 8.4, salt 3008) with a Google Drive
remote, on a NAS upgraded from 7.7.24: install over the removed 7.x package
(job and timer come back), remove and reinstall, an idempotent deploy, Run
now of the real job (31,287 files checked, success),
light and dark theme; `tests/test-rpc.sh` (23 live checks of the RPC
validation) and `tests/test_runner.py` (16 tests, end to end against a
fake rclone: success, failure, stop, time limit, refused options,
unmounted source). Earlier on OMV 7.7.24: install / remove / purge /
reinstall, Stop, a failing remote, the unmounted-source guard. The OMV 7
version is kept on branch `7.x`.

Open for the maintainers: packaging follows openmediavault-restic 8.x
(except debhelper-compat 13, the highest trixie's debhelper offers); the
.pot (`usr/share/openmediavault/locale/`) is built with
`scripts/build-pot.sh` using the core omv_build_pot options. Happy to
rename or re-version.
