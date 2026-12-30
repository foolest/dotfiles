# Caffeine mode: while active, hold a logind idle+sleep inhibitor so the
# session does not suspend. Inert at login (no WantedBy); the tofi power
# menu's "caffeine" entry starts/stops it through the script in
# pkgs/caffeine-package.nix, which also refreshes the mangobar indicator.
{ pkgs, ... }:
{
  systemd.user.services.caffeine = {
    Unit.Description = "Caffeine mode: inhibit idle and sleep";
    Service = {
      ExecStart = "${pkgs.systemd}/bin/systemd-inhibit --what=idle:sleep --mode=block --who=caffeine --why=caffeine-mode ${pkgs.coreutils}/bin/sleep infinity";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };
}
