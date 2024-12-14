{
	imports = [ <home-manager/nixos> ];

	home-manager = {
		useGlobalPkgs = true;
		backupFileExtension = "hm-backup";
	};

	home-manager.users.user= { pkgs, ... }: {
		programs.bash = {
			enable = true;
			shellAliases = {
				mvn="cp -rv /etc/nixos/ /home/user/.config/";
				cpn="sudo cp -rv /home/user/.config/nixos /etc/";
				nu="sudo nixos-rebuild switch";
			};
		};

		programs.git = {
			enable = true;
			userName = "foolest";
			userEmail = "118402883+foolest@users.noreply.github.com";
		};

		programs.neovim = {
			enable = true;
			defaultEditor = true;
			
			viAlias = true;
			vimAlias = true;
			vimdiffAlias = true;
		};

		home.stateVersion = "24.05";
	};
}
