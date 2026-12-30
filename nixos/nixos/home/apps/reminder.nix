# Reminder command (script in pkgs/reminder-package.nix): installed
# for terminal use; Super+Shift+J (mango.nix) opens the same script's
# tofi UI. One-off reminders are runtime systemd user units, so
# there is no declarative service/timer here.
{ pkgs, ... }:
{
  home.packages = [
    (import ../../pkgs/reminder-package.nix { inherit pkgs; })
  ];
}
