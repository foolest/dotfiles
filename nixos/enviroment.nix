{ pkgs, lib, ... }:

{
	services = {
		xserver = {
			enable = true;
			displayManager.lightdm.enable = true;
			windowManager.dwm = {
				enable = true;
				package = pkgs.dwm.overrideAttrs {
					src = /src/dwm;
				};
			};
		};
	};
}
