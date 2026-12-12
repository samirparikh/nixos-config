{ config, pkgs, ... }:

{
  # OpenSSH daemon
  # services.openssh.enable = true;

  # Add other services here as needed

  # enable ifuse to connect to iPhone
  services.usbmuxd.enable = true;

  # enable tailscale
  services.tailscale.enable = true;

  # allow incoming TCP connections to port 8000
  # networking.firewall.allowedTCPPorts = [ 8000 ];

  # 26.11 split the Mullvad daemon out of `pkgs.mullvad-vpn` (which now
  # contains only the GUI). The module default pulls in the daemon;
  # gui.enable brings the GUI back alongside it.
  services.mullvad-vpn = {
    enable = true;
    gui.enable = true;
  };
}
