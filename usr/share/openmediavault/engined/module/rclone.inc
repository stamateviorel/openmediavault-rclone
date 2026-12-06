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

namespace Engined\Module;

class Rclone extends \OMV\Engine\Module\ServiceAbstract implements
    \OMV\Engine\Notify\IListener
{
    // The name is also the salt state: "omv-salt deploy run rclone".
    public function getName()
    {
        return "rclone";
    }

    public function getDescription()
    {
        return gettext("rclone sync jobs");
    }

    // A job's source is a path on a mounted file system.
    public function deployAfter(): array
    {
        return ["fstab"];
    }

    /**
     * Mark the module dirty when a changed shared folder is the source of
     * a job: its job file carries the folder's full path.
     */
    final public function onSharedFolder($type, $path, $object)
    {
        $db = \OMV\Config\Database::getInstance();
        if (true === $db->exists("conf.service.rclone.job", [
            "operator" => "stringEquals",
            "arg0" => "sharedfolderref",
            "arg1" => $object['uuid']
        ])) {
            $this->setDirty();
        }
    }

    public function bindListeners(\OMV\Engine\Notify\Dispatcher $dispatcher)
    {
        $dispatcher->addListener(
            OMV_NOTIFY_CREATE | OMV_NOTIFY_MODIFY | OMV_NOTIFY_DELETE,
            "org.openmediavault.conf.service.rclone.job",
            [$this, "setDirty"]
        );
        $dispatcher->addListener(
            OMV_NOTIFY_MODIFY | OMV_NOTIFY_DELETE,
            "org.openmediavault.conf.system.sharedfolder",
            [$this, "onSharedFolder"]
        );
    }
}
