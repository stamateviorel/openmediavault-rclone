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
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program. If not, see <https://www.gnu.org/licenses/>.
 */

namespace Engined\Rpc;

class OMVRpcServiceRclone extends \OMV\Rpc\ServiceAbstract
{
    public const UNIT_PREFIX = "openmediavault-rclone-";
    public const RESERVED_FILE =
        "/usr/share/openmediavault/rclone/reserved-options.json";

    public function getName()
    {
        return "Rclone";
    }

    public function initialize()
    {
        $this->registerMethod("getJobList");
        $this->registerMethod("getJob");
        $this->registerMethod("setJob");
        $this->registerMethod("deleteJob");
        $this->registerMethod("runJob");
        $this->registerMethod("stopJob");
        $this->registerMethod("getJobLog");
        $this->registerMethod("enumerateRemotes");
        $this->registerMethod("getRemoteList");
        $this->registerMethod("getRemoteAbout");
    }

    private function getConfigFile()
    {
        return \OMV\Environment::get(
            "OMV_RCLONE_CONFIG",
            "/root/.config/rclone/rclone.conf"
        );
    }

    private function getStateDir()
    {
        return \OMV\Environment::get(
            "OMV_RCLONE_STATE_DIR",
            "/var/lib/openmediavault/rclone"
        );
    }

    private function getLogDir()
    {
        return \OMV\Environment::get(
            "OMV_RCLONE_LOG_DIR",
            "/var/log/openmediavault-rclone"
        );
    }

    /**
     * Run a command given as an argument list. \OMV\System\Process joins its
     * arguments without escaping them, so every argument is escaped here.
     */
    private function run(array $args, &$exitStatus = null, $quiet = true)
    {
        $cmd = new \OMV\System\Process(array_map("escapeshellarg", $args));
        $cmd->setRedirect2to1();
        $cmd->setQuiet($quiet);
        $output = [];
        $cmd->execute($output, $exitStatus);
        return $output;
    }

    private function readStatus($uuid)
    {
        $file = sprintf("%s/status/%s.json", $this->getStateDir(), $uuid);
        if (!is_readable($file)) {
            return [];
        }
        $data = json_decode(file_get_contents($file), true);
        return is_array($data) ? $data : [];
    }

    /**
     * ActiveState of every job service and the next elapse of every timer,
     * with one systemctl call each (no remote is contacted).
     */
    private function getUnitInfo(array $uuids)
    {
        $info = [];
        foreach ($uuids as $uuid) {
            $info[$uuid] = ["active" => "", "next" => 0, "timer" => ""];
        }
        if (empty($uuids)) {
            return $info;
        }
        $units = [];
        foreach ($uuids as $uuid) {
            $units[] = self::UNIT_PREFIX . $uuid . ".service";
            $units[] = self::UNIT_PREFIX . $uuid . ".timer";
        }
        $output = $this->run(array_merge(["systemctl", "show",
            "--property=Id,ActiveState"], $units));
        $id = null;
        foreach ($output as $line) {
            if (0 === strpos($line, "Id=")) {
                $id = substr($line, 3);
            } elseif ((0 === strpos($line, "ActiveState=")) && !is_null($id)) {
                $state = substr($line, 12);
                if (preg_match("/^" . preg_quote(self::UNIT_PREFIX, "/") .
                        "(.+)\.(service|timer)$/", $id, $m) &&
                        array_key_exists($m[1], $info)) {
                    if ($m[2] === "service") {
                        $info[$m[1]]["active"] = $state;
                    } else {
                        $info[$m[1]]["timer"] = $state;
                    }
                }
                $id = null;
            }
        }
        $timers = array_map(function ($uuid) {
            return self::UNIT_PREFIX . $uuid . ".timer";
        }, $uuids);
        $output = $this->run(array_merge(["systemctl", "list-timers",
            "--all", "--output=json"], $timers));
        $list = json_decode(implode("\n", $output), true);
        if (is_array($list)) {
            foreach ($list as $row) {
                if (preg_match("/^" . preg_quote(self::UNIT_PREFIX, "/") .
                        "(.+)\.timer$/", $row['unit'] ?? "", $m) &&
                        array_key_exists($m[1], $info) &&
                        !empty($row['next'])) {
                    $info[$m[1]]["next"] = intdiv((int)$row['next'], 1000000);
                }
            }
        }
        return $info;
    }

    private function formatDuration($seconds)
    {
        $seconds = (int)$seconds;
        if ($seconds <= 0) {
            return "";
        }
        $h = intdiv($seconds, 3600);
        $m = intdiv($seconds % 3600, 60);
        $s = $seconds % 60;
        if ($h > 0) {
            return sprintf("%dh %02dm", $h, $m);
        }
        if ($m > 0) {
            return sprintf("%dm %02ds", $m, $s);
        }
        return sprintf("%ds", $s);
    }

    /**
     * The options a job may not add (names and prefixes); the runner reads
     * the same file.
     */
    private function getReservedOptions()
    {
        $data = json_decode(@file_get_contents(self::RESERVED_FILE), true);
        return [
            is_array($data['options'] ?? null) ? $data['options'] : [],
            is_array($data['prefixes'] ?? null) ? $data['prefixes'] : []
        ];
    }

    /**
     * The time part of a schedule preset; the UI puts the translated
     * preset name in front of it (messages are translated in the UI only).
     */
    private function scheduleTime(array $job)
    {
        if ($job['schedule'] === "custom") {
            return "";
        }
        if ($job['schedule'] === "hourly") {
            return ":" . (explode(":", $job['time'])[1] ?? "00");
        }
        return $job['time'];
    }

    public function getJobList($params, $context)
    {
        $this->validateMethodContext($context, [
            "role" => OMV_ROLE_ADMINISTRATOR
        ]);
        $this->validateMethodParams($params, "rpc.common.getlist");
        $db = \OMV\Config\Database::getInstance();
        $jobs = $db->getAssoc("conf.service.rclone.job");
        $units = $this->getUnitInfo(array_column($jobs, "uuid"));
        $result = [];
        foreach ($jobs as $job) {
            $uuid = $job['uuid'];
            try {
                $sf = $db->get(
                    "conf.system.sharedfolder",
                    $job['sharedfolderref']
                );
                $sfname = $sf->get("name");
            } catch (\Exception $e) {
                $sfname = gettext("n/a");
            }
            $status = $this->readStatus($uuid);
            $unit = $units[$uuid];
            $result_ = $status['result'] ?? "";
            if (in_array($unit['active'], ["activating", "deactivating"])) {
                $state = "running";
                $result_ = "running";
            } elseif ($result_ === "running") {
                // The runner died without writing its result (power cut,
                // kill).
                $state = "failed";
                $result_ = "interrupted";
            } elseif ($unit['active'] === "failed" || $result_ === "failed") {
                $state = "failed";
            } else {
                $state = "idle";
            }
            $job['sharedfoldername'] = $sfname;
            $job['source'] = $sfname . (strlen($job['subpath']) ?
                "/" . $job['subpath'] : "");
            $job['destination'] = $job['remote'] . ":" . $job['remotepath'];
            $job['scheduletime'] = $this->scheduleTime($job);
            $job['name'] = strlen($job['comment']) ? $job['comment'] :
                $job['source'] . " → " . $job['destination'];
            $job['state'] = $state;
            $job['result'] = ($result_ === "") ? "never" : $result_;
            // NULL, not 0, for "never": a date cell renders 0 as 1970.
            $start = (int)($status['start'] ?? 0);
            $end = (int)($status['end'] ?? 0);
            $job['laststart'] = $start ?: null;
            $job['lastend'] = $end ?: null;
            $job['duration'] = ($state === "running") ?
                $this->formatDuration(time() - $start) :
                $this->formatDuration($status['duration'] ?? 0);
            $job['copied'] = (int)($status['copied'] ?? 0);
            $job['deleted'] = (int)($status['deleted'] ?? 0);
            $job['errors'] = (int)($status['errors'] ?? 0);
            $job['bytes'] = (int)($status['bytes'] ?? 0);
            $job['checks'] = (int)($status['checks'] ?? 0);
            $job['message'] = $status['message'] ?? "";
            $next = $job['enable'] ? (int)$unit['next'] : 0;
            $job['nextrun'] = $next ?: null;
            $job['laststarttext'] = $start ? date("Y-m-d H:i", $start) : "";
            $job['nextruntext'] = $next ? date("Y-m-d H:i", $next) : "";
            $result[] = $job;
        }
        return $this->applyFilter(
            $result,
            $params['start'],
            $params['limit'],
            $params['sortfield'],
            $params['sortdir']
        );
    }

    public function getJob($params, $context)
    {
        $this->validateMethodContext($context, [
            "role" => OMV_ROLE_ADMINISTRATOR
        ]);
        $this->validateMethodParams($params, "rpc.common.objectuuid");
        $db = \OMV\Config\Database::getInstance();
        return $db->getAssoc("conf.service.rclone.job", $params['uuid']);
    }

    public function setJob($params, $context)
    {
        $this->validateMethodContext($context, [
            "role" => OMV_ROLE_ADMINISTRATOR
        ]);
        // Trim first: the schema patterns are not anchored against a
        // trailing newline (no D modifier), so " x\n" would pass them.
        foreach ($params as $key => $value) {
            if (is_string($value) && ($key !== "excludes")) {
                $params[$key] = trim($value);
            }
        }
        $this->validateMethodParams($params, "rpc.rclone.setjob");
        // No '..' segment: the source must stay inside the shared folder.
        $params['subpath'] = trim($params['subpath'], "/");
        if (in_array("..", explode("/", $params['subpath']), true)) {
            throw new \OMV\Exception(gettext(
                "The sub-folder may not contain '..'."
            ));
        }
        // A disabled job may keep a remote that is gone (renamed in
        // rclone.conf); enabling it again needs one that exists.
        if ($params['enable'] && !in_array($params['remote'], array_column(
            $this->enumerateRemotes([], $context),
            "name"
        ), true)) {
            throw new \OMV\Exception(sprintf(
                "The remote '%s' does not exist in %s.",
                $params['remote'],
                $this->getConfigFile()
            ));
        }
        if ($params['schedule'] === "custom") {
            $exitStatus = 0;
            // "--": an expression starting with '-' is not an option.
            $output = $this->run(["systemd-analyze", "calendar", "--",
                $params['oncalendar']], $exitStatus);
            if (($params['oncalendar'] === "") || (0 !== $exitStatus)) {
                throw new \OMV\Exception(sprintf(
                    "Invalid schedule '%s': %s",
                    $params['oncalendar'],
                    implode(" ", $output)
                ));
            }
            if (preg_match("/Next elapse:\s*never/", implode("\n", $output))) {
                throw new \OMV\Exception(sprintf(
                    "The schedule '%s' never runs again.",
                    $params['oncalendar']
                ));
            }
        }
        list($reserved, $prefixes) = $this->getReservedOptions();
        foreach (preg_split(
            "/\s+/",
            $params['extraargs'],
            -1,
            PREG_SPLIT_NO_EMPTY
        ) as $arg) {
            if (preg_match("/^-[^-]/", $arg)) {
                throw new \OMV\Exception(sprintf(
                    "Use the long form of %s (for example " .
                    "--max-depth=-1 instead of a separate value starting " .
                    "with '-').",
                    $arg
                ));
            }
            $name = explode("=", $arg, 2)[0];
            $refused = in_array($name, $reserved, true);
            foreach ($prefixes as $prefix) {
                $refused = $refused || (0 === strpos($name, $prefix));
            }
            if ($refused) {
                throw new \OMV\Exception(sprintf(
                    "The option %s is not allowed: the plugin sets it " .
                    "itself or it changes the log.",
                    $name
                ));
            }
        }
        $params['excludes'] = str_replace("\r", "", $params['excludes']);
        $object = new \OMV\Config\ConfigObject("conf.service.rclone.job");
        $object->setAssoc($params);
        $db = \OMV\Config\Database::getInstance();
        $db->set($object);
        return $object->getAssoc();
    }

    public function deleteJob($params, $context)
    {
        $this->validateMethodContext($context, [
            "role" => OMV_ROLE_ADMINISTRATOR
        ]);
        $this->validateMethodParams($params, "rpc.common.objectuuid");
        $db = \OMV\Config\Database::getInstance();
        $object = $db->get("conf.service.rclone.job", $params['uuid']);
        $db->delete($object);
        return $object->getAssoc();
    }

    private function assertApplied($uuid)
    {
        // Unapplied changes: the unit on disk is not the job on screen.
        if ($this->isModuleDirty("rclone")) {
            throw new \OMV\Config\ConfigDirtyException();
        }
        $unit = sprintf(
            "/etc/systemd/system/%s%s.service",
            self::UNIT_PREFIX,
            $uuid
        );
        if (!file_exists($unit)) {
            throw new \OMV\Exception(gettext(
                "This job has not been applied yet. Apply the pending configuration changes first."
            ));
        }
    }

    public function runJob($params, $context)
    {
        $this->validateMethodContext($context, [
            "role" => OMV_ROLE_ADMINISTRATOR
        ]);
        $this->validateMethodParams($params, "rpc.common.objectuuid");
        $this->assertApplied($params['uuid']);
        // --no-block: the job runs in the background, the page shows its
        // state.
        $unit = self::UNIT_PREFIX . $params['uuid'] . ".service";
        $this->run(
            ["systemctl", "start", "--no-block", $unit],
            $exitStatus,
            false
        );
        return null;
    }

    public function stopJob($params, $context)
    {
        $this->validateMethodContext($context, [
            "role" => OMV_ROLE_ADMINISTRATOR
        ]);
        $this->validateMethodParams($params, "rpc.common.objectuuid");
        $unit = self::UNIT_PREFIX . $params['uuid'] . ".service";
        $this->run(
            ["systemctl", "stop", "--no-block", $unit],
            $exitStatus,
            false
        );
        return null;
    }

    public function getJobLog($params, $context)
    {
        $this->validateMethodContext($context, [
            "role" => OMV_ROLE_ADMINISTRATOR
        ]);
        $this->validateMethodParams($params, "rpc.rclone.getjoblog");
        $lines = $params['lines'] ?? 500;
        $file = sprintf("%s/%s.log", $this->getLogDir(), $params['uuid']);
        if (!file_exists($file)) {
            return gettext("No log yet: this job has not run.");
        }
        $output = $this->run(["tail", "-n", (string)$lines, $file]);
        return implode("\n", $output);
    }

    /**
     * Remote names and types from rclone.conf. Never returns anything else
     * of that file (it holds the tokens).
     */
    public function enumerateRemotes($params, $context)
    {
        $this->validateMethodContext($context, [
            "role" => OMV_ROLE_ADMINISTRATOR
        ]);
        $file = $this->getConfigFile();
        if (!file_exists($file)) {
            return [];
        }
        $exitStatus = 0;
        $output = $this->run(["rclone", "listremotes", "--long", "--config",
            $file], $exitStatus);
        if (0 !== $exitStatus) {
            return [];
        }
        $result = [];
        foreach ($output as $line) {
            if (preg_match("/^(.+):\s+(\S+)\s*$/", $line, $m)) {
                $result[] = ["name" => $m[1], "type" => $m[2]];
            }
        }
        return $result;
    }

    public function getRemoteList($params, $context)
    {
        $this->validateMethodContext($context, [
            "role" => OMV_ROLE_ADMINISTRATOR
        ]);
        $this->validateMethodParams($params, "rpc.common.getlist");
        $db = \OMV\Config\Database::getInstance();
        $jobs = $db->getAssoc("conf.service.rclone.job");
        $remotes = $this->enumerateRemotes([], $context);
        foreach ($remotes as &$remote) {
            $name = $remote['name'];
            $remote['jobs'] = count(array_filter(
                $jobs,
                function ($job) use ($name) {
                    return $job['remote'] === $name;
                }
            ));
            $remote['configfile'] = $this->getConfigFile();
        }
        unset($remote);
        return $this->applyFilter(
            $remotes,
            $params['start'],
            $params['limit'],
            $params['sortfield'],
            $params['sortdir']
        );
    }

    /**
     * `rclone about` for one remote. Contacts the remote, so only on request.
     */
    public function getRemoteAbout($params, $context)
    {
        $this->validateMethodContext($context, [
            "role" => OMV_ROLE_ADMINISTRATOR
        ]);
        $this->validateMethodParams($params, "rpc.rclone.remote");
        if (!in_array($params['name'], array_column(
            $this->enumerateRemotes([], $context),
            "name"
        ), true)) {
            throw new \OMV\Exception(sprintf(
                "The remote '%s' does not exist.",
                $params['name']
            ));
        }
        $exitStatus = 0;
        $output = $this->run(
            ["timeout", "90", "rclone", "about",
            $params['name'] . ":", "--config", $this->getConfigFile()],
            $exitStatus
        );
        return sprintf(
            "$ rclone about %s:\n\n%s",
            $params['name'],
            implode("\n", $output)
        );
    }
}
