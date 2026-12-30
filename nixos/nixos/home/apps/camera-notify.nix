# Camera-use notifications: event-driven device watcher (no polling).
# inotify on each /dev/video* node reports opens/closes the moment they
# happen; the holder pid is then found with a single /proc/<pid>/fd scan
# for that device. Works for direct V4L2 users (LibreWolf flatpak) and
# PipeWire-mediated ones alike, and for cameras plugged in later (/dev
# itself is watched for hotplug creates/deletes). The watcher blocks in
# read() on the inotify fd when idle (zero wakeups); this replaces the
# former "fuser /dev/video* every second" polling loop, whose /proc scans
# cost over 100 ms of CPU per second. See usage-notify.c (shared with
# mic-notify.nix).
{ pkgs, ... }:

let
  deviceNotify = import ../../pkgs/usage-notify-package.nix { inherit pkgs; };
in
{
  systemd.user.services.camera-usage-notify = {
    Unit.Description = "Notify whenever a camera device is opened";
    Install.WantedBy = [ "default.target" ];
    Service = {
      ExecStart = "${deviceNotify}/bin/device-usage-notify --camera";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };
}
