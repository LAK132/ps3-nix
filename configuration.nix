# Your PS3's system configuration. The hardware bits live in
# modules/ps3.nix; this file is the part you edit.
{ pkgs, ... }:

{
  networking.hostName = "ps3";

  # Wired gigabit (gelic) is eth0. DHCP on it is the NixOS default.
  # Wi-Fi: the gelic wireless driver only speaks the old wireless
  # extensions API, which modern wpa_supplicant/iwd don't use.

  services.openssh = {
    enable = true;
    settings.PermitRootLogin = "prohibit-password";
  };

  users.users.root = {
    # Change this after your first login (`passwd`), or replace it with
    # `hashedPassword`.
    initialPassword = "ps3";
    openssh.authorizedKeys.keys = [
      # "ssh-ed25519 AAAA... you@yourmachine"
    ];
  };

  environment.systemPackages = with pkgs; [
    htop
  ];

  time.timeZone = "UTC";

  system.stateVersion = "26.11";
}
