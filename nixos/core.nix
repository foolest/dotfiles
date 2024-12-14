{ pkgs, ... }:

{
# Bootloader.
	boot.loader.systemd-boot.enable = true;
	boot.loader.efi.canTouchEfiVariables = true;

# Nvidia
	services.xserver.videoDrivers = ["nvidia"];
	hardware.nvidia.open = false;

# Latest Kernel
	boot.kernelPackages = pkgs.linuxPackages_latest;
	#boot.kernelPackages = pkgs.linuxPackages_6_12;
}
