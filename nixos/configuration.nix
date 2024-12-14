{ config, pkgs, options, ... }:

{
	imports =
		[ # Include the results of the hardware scan.
			./hardware-configuration.nix
			./core.nix
			./fonts.nix
			./console.nix
			./networking.nix
			./locales.nix
			./enviroment.nix
			./audio.nix
			./users.nix
			./packages.nix
			./home-manager.nix
		];
#------------------------------------------
#------------------------------------------
# Enable touchpad support (enabled default in most desktopManager).
# services.xserver.libinput.enable = true;

	swapDevices = [ {
		device = "/swapfile";
		size = 8*1024;
	} ];

# Install firefox.
	programs.firefox.enable = false;

# Install flatpak
	services.flatpak.enable = true;
	xdg.portal = {
		enable = true;
		config.common.default = "*";
		extraPortals = [
			pkgs.xdg-desktop-portal-gtk
			pkgs.xdg-desktop-portal-kde
		];
	};

# trace: warning: xdg-desktop-portal 1.17 reworked how portal implementations are loaded, you
# should either set `xdg.portal.config` or `xdg.portal.configPackages`
# to specify which portal backend to use for the requested interface.
# https://github.com/flatpak/xdg-desktop-portal/blob/1.18.1/doc/portals.conf.rst.in
# If you simply want to keep the behaviour in < 1.17, which uses the first
# portal implementation found in lexicographical order, use the following:
# xdg.portal.config.common.default = "*";

# Allow unfree packages
	nixpkgs.config.allowUnfree = true;

	system.autoUpgrade.enable = true;
	system.autoUpgrade.allowReboot = true;
	system.stateVersion = "24.05";
}
