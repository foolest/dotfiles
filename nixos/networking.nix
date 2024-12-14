{ pkgs, ... }:

{
	networking = {
		hostName = "unknown";
		networkmanager.enable = true;
		# networking.wireless.enable = true;  # Enables wireless support via wpa_supplicant.
		# Configure network proxy if necessary
		# networking.proxy.default = "http://user:password@proxy:port/";
		# networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

		# Open ports in the firewall.
		# networking.firewall.allowedTCPPorts = [ ... ];
		# networking.firewall.allowedUDPPorts = [ ... ];
		# Or disable the firewall altogether.
# networking.firewall.enable = false;
	};
	services.resolved = {
		enable = true;
		extraConfig = ''
			[Resolve]
			DNS=45.90.28.0#xxxxxx.dns.nextdns.io
			DNS=2a07:a8c0::#xxxxxx.dns.nextdns.io
			DNS=45.90.30.0#xxxxxx.dns.nextdns.io
			DNS=2a07:a8c1::#xxxxxx.dns.nextdns.io
			DNSOverTLS=yes
			'';
	};
}
