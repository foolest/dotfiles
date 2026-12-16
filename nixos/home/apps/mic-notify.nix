# Microphone-use notifications: event-driven PipeWire watcher (no polling).
# Subscribes to registry/node events and notifies when a Stream/Input/Audio
# node transitions to running, covering native PipeWire clients and
# PulseAudio-compat ones (parec, browsers via pipewire-pulse) alike: both
# surface as Stream/Input/Audio nodes. Only "running" nodes count, so an
# idle stream an app merely holds open stays silent until it captures.
# The watcher blocks in PipeWire's main loop when idle (zero wakeups);
# this replaces the former "pw-dump | jq every second" polling loop.
# See usage-notify.c (shared with camera-notify.nix).
{ pkgs, ... }:

let
  deviceNotify = import ../../pkgs/usage-notify-package.nix { inherit pkgs; };
in
{
  systemd.user.services.mic-usage-notify = {
    Unit.Description = "Notify whenever a microphone capture stream starts";
    Install.WantedBy = [ "default.target" ];
    Service = {
      ExecStart = "${deviceNotify}/bin/device-usage-notify --mic";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };
}
