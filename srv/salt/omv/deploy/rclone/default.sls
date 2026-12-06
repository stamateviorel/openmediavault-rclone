# This file is part of openmediavault-rclone.
#
# @license   https://www.gnu.org/licenses/gpl.html GPL Version 3
# @copyright Copyright (c) 2026 openmediavault-rclone contributors
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# any later version.

# One systemd service + timer per job:
#   /etc/systemd/system/openmediavault-rclone-<uuid>.service  (Type=oneshot)
#   /etc/systemd/system/openmediavault-rclone-<uuid>.timer
# and a job file the runner reads (/var/lib/openmediavault/rclone/jobs/<uuid>.json),
# so no user value ever passes through a shell.

{% set config_file = salt['pillar.get']('default:OMV_RCLONE_CONFIG', '/root/.config/rclone/rclone.conf') %}
{% set state_dir = salt['pillar.get']('default:OMV_RCLONE_STATE_DIR', '/var/lib/openmediavault/rclone') %}
{% set log_dir = salt['pillar.get']('default:OMV_RCLONE_LOG_DIR', '/var/log/openmediavault-rclone') %}
{% set unit_dir = '/etc/systemd/system' %}
{% set unit_prefix = 'openmediavault-rclone-' %}
{% set jobs = salt['omv_conf.get']('conf.service.rclone.job') %}
{% set uuids = jobs | map(attribute='uuid') | list %}

rclone_state_dirs:
  file.directory:
    - names:
      - "{{ state_dir }}"
      - "{{ state_dir | path_join('jobs') }}"
      - "{{ state_dir | path_join('status') }}"
    - user: root
    - group: root
    - mode: 700
    - makedirs: True

rclone_log_dir:
  file.directory:
    - name: "{{ log_dir }}"
    - user: root
    - group: adm
    - mode: 750
    - makedirs: True

# Units of jobs that no longer exist.
{% for path in salt['file.find'](unit_dir, name=unit_prefix ~ '*.timer', type='f', maxdepth=1) %}
{% set uuid = path.split('/')[-1][unit_prefix | length:-6] %}
{% if uuid not in uuids %}
rclone_remove_timer_{{ uuid }}:
  service.dead:
    - name: "{{ unit_prefix }}{{ uuid }}.timer"
    - enable: False

rclone_remove_service_{{ uuid }}:
  service.dead:
    - name: "{{ unit_prefix }}{{ uuid }}.service"

rclone_remove_files_{{ uuid }}:
  file.absent:
    - names:
      - "{{ unit_dir | path_join(unit_prefix ~ uuid ~ '.timer') }}"
      - "{{ unit_dir | path_join(unit_prefix ~ uuid ~ '.service') }}"
      - "{{ state_dir | path_join('jobs', uuid ~ '.json') }}"
      - "{{ state_dir | path_join('jobs', uuid ~ '.exclude') }}"
      - "{{ state_dir | path_join('status', uuid ~ '.json') }}"
      - "{{ log_dir | path_join(uuid ~ '.log') }}"
    - require:
      - service: rclone_remove_timer_{{ uuid }}
      - service: rclone_remove_service_{{ uuid }}
    - onchanges_in:
      - cmd: rclone_systemctl_daemon_reload

# A unit that ended in "failed" stays listed by systemd until it is reset.
rclone_reset_failed_{{ uuid }}:
  cmd.run:
    - name: "systemctl reset-failed {{ unit_prefix }}{{ uuid }}.service {{ unit_prefix }}{{ uuid }}.timer || true"
    - onchanges:
      - file: rclone_remove_files_{{ uuid }}
{% endif %}
{% endfor %}

{% for job in jobs %}
{% set source = salt['omv_conf.get_sharedfolder_path'](job.sharedfolderref) %}
{% if job.subpath | length > 0 %}
{% set source = source | path_join(job.subpath) %}
{% endif %}
{% set hm = job.time.split(':') %}
{% if job.schedule == 'hourly' %}
{% set oncalendar = '*-*-* *:' ~ hm[1] ~ ':00' %}
{% elif job.schedule == 'weekly' %}
{% set oncalendar = 'Mon *-*-* ' ~ job.time ~ ':00' %}
{% elif job.schedule == 'monthly' %}
{% set oncalendar = '*-*-01 ' ~ job.time ~ ':00' %}
{% elif job.schedule == 'custom' %}
{% set oncalendar = job.oncalendar %}
{% else %}
{% set oncalendar = '*-*-* ' ~ job.time ~ ':00' %}
{% endif %}
{% set excludes = [] %}
{% for line in job.excludes.splitlines() %}
{% if line | trim | length > 0 %}{% set _ = excludes.append(line | trim) %}{% endif %}
{% endfor %}
{% set spec = {
  'uuid': job.uuid,
  'comment': job.comment,
  'mode': job.mode,
  'source': source,
  'mountpoint': salt['omv_conf.get_sharedfolder_mount_path'](job.sharedfolderref),
  'remote': job.remote,
  'remotepath': job.remotepath,
  'configfile': config_file,
  'logfile': log_dir | path_join(job.uuid ~ '.log'),
  'statusfile': state_dir | path_join('status', job.uuid ~ '.json'),
  'excludefile': state_dir | path_join('jobs', job.uuid ~ '.exclude') if excludes | length > 0 else '',
  'bwlimit': job.bwlimit,
  'fastlist': job.fastlist | to_bool,
  'extraargs': job.extraargs.split(),
  'sendemail': job.sendemail | to_bool,
  'timeout': job.timeout | int,
  'summarylog': log_dir | path_join('jobs.log')
} %}
{# The label goes into a unit file: no line breaks, no backslash (line
   continuation), and % is a specifier there. The RPC refuses those characters
   already; this keeps a hand-edited config.xml harmless too. #}
{% set label = (job.comment | default('', true) | regex_replace('[\\x00-\\x1f\\x7f\\\\]', ' ') | replace('%', '%%') | trim) or job.uuid %}

rclone_job_file_{{ job.uuid }}:
  file.managed:
    - name: "{{ state_dir | path_join('jobs', job.uuid ~ '.json') }}"
    - source: salt://{{ tpldir }}/files/job.json.j2
    - template: jinja
    - context:
        spec: {{ spec | json }}
    - user: root
    - group: root
    - mode: 600

rclone_exclude_file_{{ job.uuid }}:
{% if excludes | length > 0 %}
  file.managed:
    - name: "{{ state_dir | path_join('jobs', job.uuid ~ '.exclude') }}"
    - contents: {{ (excludes | join('\n') ~ '\n') | json }}
    - user: root
    - group: root
    - mode: 600
{% else %}
  file.absent:
    - name: "{{ state_dir | path_join('jobs', job.uuid ~ '.exclude') }}"
{% endif %}

rclone_service_unit_{{ job.uuid }}:
  file.managed:
    - name: "{{ unit_dir | path_join(unit_prefix ~ job.uuid ~ '.service') }}"
    - source: salt://{{ tpldir }}/files/job.service.j2
    - template: jinja
    - context:
        uuid: "{{ job.uuid }}"
        label: {{ label | json }}
        timeout: {{ job.timeout | int }}
    - user: root
    - group: root
    - mode: 644
    - onchanges_in:
      - cmd: rclone_systemctl_daemon_reload

rclone_timer_unit_{{ job.uuid }}:
  file.managed:
    - name: "{{ unit_dir | path_join(unit_prefix ~ job.uuid ~ '.timer') }}"
    - source: salt://{{ tpldir }}/files/job.timer.j2
    - template: jinja
    - context:
        uuid: "{{ job.uuid }}"
        label: {{ label | json }}
        oncalendar: {{ oncalendar | json }}
        persistent: {{ job.persistent | to_bool }}
    - user: root
    - group: root
    - mode: 644
    - onchanges_in:
      - cmd: rclone_systemctl_daemon_reload
{% endfor %}

# Runs only when a unit file was written or removed (onchanges_in above).
rclone_systemctl_daemon_reload:
  cmd.run:
    - name: systemctl daemon-reload

{% for job in jobs %}
{% if job.enable | to_bool %}
rclone_timer_{{ job.uuid }}:
  service.running:
    - name: "{{ unit_prefix }}{{ job.uuid }}.timer"
    - enable: True
    - require:
      - cmd: rclone_systemctl_daemon_reload
    - watch:
      - file: rclone_timer_unit_{{ job.uuid }}
{% else %}
rclone_timer_{{ job.uuid }}:
  service.dead:
    - name: "{{ unit_prefix }}{{ job.uuid }}.timer"
    - enable: False
    - require:
      - cmd: rclone_systemctl_daemon_reload
{% endif %}
{% endfor %}
