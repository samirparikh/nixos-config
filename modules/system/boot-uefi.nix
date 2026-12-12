{ ... }:

{
  # UEFI + systemd-boot. Desktop-only; the laptop boots legacy BIOS with
  # GRUB on /dev/sda and inlines its loader config in hosts/t450s/default.nix.
  # The shared kernel pick lives in kernel.nix, which both hosts import.
  boot.loader.grub.device = "nodev";  # don't write to MBR
  boot.loader.grub.efiSupport = true;
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
}
