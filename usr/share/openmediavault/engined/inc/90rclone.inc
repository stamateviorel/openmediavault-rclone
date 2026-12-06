<?php

/**
 * This file is part of openmediavault-rclone.
 *
 * @license   https://www.gnu.org/licenses/gpl.html GPL Version 3
 * @copyright Copyright (c) 2026 openmediavault-rclone contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */
require_once("openmediavault/functions.inc");
require_once("openmediavault/globals.inc");

// One line per finished run, written by /usr/sbin/omv-rclone-run:
// "2026-12-06 10:00:00 [job name] success copied=3 deleted=0 errors=0 ..."
\OMV\System\LogFileSpec::registerSpecification("rclone", [
    "filename" => "jobs.log",
    "filepath" => \OMV\Environment::get(
        "OMV_RCLONE_LOG_DIR",
        "/var/log/openmediavault-rclone"
    ) . "/jobs.log",
    "regex" => "/^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}) \[(.*)\] (\S+) (.*)$/",
    "columns" => [
        "ts" => [
            "index" => 1,
            "func" => function ($v) {
                return strpdate($v, "Y-m-d H:i:s");
            }
        ],
        "date" => [
            "index" => 1,
            // strftime() is deprecated since PHP 8.1.
            "func" => function ($v) {
                return date("Y-m-d H:i:s", strpdate($v, "Y-m-d H:i:s"));
            }
        ],
        "job" => 2,
        "result" => 3,
        "message" => 4
    ]
]);
