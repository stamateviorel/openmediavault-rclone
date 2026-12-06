# Draft PR description for omv-extras (not sent; needs the owner's OK)

**New plugin: openmediavault-rclone, scheduled rclone sync/copy jobs with status (OMV 7)**

There is no rclone plugin for OMV 7 today (the old OMV 4 one only mounted
remotes and used the removed ExtJS UI). This adds one, built like the core
rsync / onedrive plugins:

- Services > Rclone > Jobs: shared folder (+ sub-folder) to `remote:path`,
  `sync` or `copy`, schedule presets or any systemd `OnCalendar`, catch-up of
  missed runs, bandwidth limit, `--fast-list`, time limit, exclude patterns,
  extra options (the plugin's own options cannot be overridden), e-mail on
  failure. Run now / Stop / Log per job; status columns (result, last start,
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

Tested on OMV 7.7.24 (Debian 12, PHP 8.2) with a Google Drive remote:
install / remove / purge / reinstall, Run now, Stop, a failing remote, the
unmounted-source guard, light and dark theme.

Open for the maintainers: packaging follows openmediavault-restic 7.x; happy
to rename, re-version (7.0.x) or move strings into the omv-extras .pot flow.
