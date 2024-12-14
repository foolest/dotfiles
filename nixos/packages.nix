{ pkgs, ... }:

{
	environment.systemPackages = with pkgs; [
		# essential
			neovim
			unzip
			unrar
			curl
			wget
			python3
			rocmPackages_5.llvm.clang
			gnumake42
		# good to have
			tmux
			ripgrep
			fd
			xclip
		# gui applications
			alacritty
			dmenu
			mpv
			pcmanfm
			xarchiver
		# enviroment specific
			(pkgs.dwmblocks.overrideAttrs {src = /src/dwmblocks;})
		# TEST
			ani-cli
		];
}
