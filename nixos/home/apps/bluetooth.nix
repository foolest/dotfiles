# Bluetooth bar watcher (no polling): blocks on BlueZ property changes
# and refreshes mangobar's custom/bluetooth module whenever the adapter
# powers on/off or a device connects/disconnects. See
# pkgs/bluetooth-package.nix (--watch/--bar-status) and mangobar.nix.
{ pkgs, ... }:

let
  bluetooth = import ../../pkgs/bluetooth-package.nix { inherit pkgs; };
in
{
  systemd.user.services.bluetooth-bar = {
    Unit.Description = "Refresh the mangobar Bluetooth indicator on BlueZ changes";
    Install.WantedBy = [ "default.target" ];
    Service = {
      ExecStart = "${bluetooth} --watch";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };
}
