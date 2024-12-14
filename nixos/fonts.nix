{ pkgs, ... }:

{
	fonts = {
		packages = with pkgs; [
			(nerdfonts.override { fonts = [ "VictorMono" ]; })
		];
		fontconfig = {
			defaultFonts = {
				monospace = [ "VictorMono Nerd Font" ];
			};
		};
	};
}

