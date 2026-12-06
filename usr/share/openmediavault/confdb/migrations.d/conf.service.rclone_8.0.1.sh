#!/usr/bin/env dash
#
# This file is part of openmediavault-rclone.
#
# @license   https://www.gnu.org/licenses/gpl.html GPL Version 3
# @copyright Copyright (c) 2026 openmediavault-rclone contributors
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# any later version.

# 8.0.0 and older stored the jobs as .../jobs/job; openmediavault wants
# new data models to use the generic element name 'item'.

set -e

. /usr/share/openmediavault/scripts/helper-functions

omv_config_rename "/config/services/rclone/jobs/job" "item"

exit 0
