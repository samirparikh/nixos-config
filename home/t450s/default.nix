{ config, pkgs, inputs, pkgs-unstable, ... }:

{
  imports = [
    ../programs/firefox.nix
    ../programs/terminal/fish.nix
    ../programs/terminal/git.nix
    ../programs/terminal/vim
    ../programs/terminal/neovim
    ../programs/terminal/tmux
    ../programs/terminal/starship.nix
    ../programs/direnv.nix

    # Catppuccin theming (only the starship port is enabled; see
    # ../programs/catppuccin.nix and terminal/starship.nix)
    inputs.catppuccin.homeModules.catppuccin
    ../programs/catppuccin.nix
  ];

  home.username = "samir";
  home.homeDirectory = "/home/samir";

  home.packages = (with pkgs; [
    tree
    htop
    claude-code
    libreoffice
    free42
    vlc
    ffmpeg
    pv
    sshfs
    dig
    tor-browser
    exercism
    easyeffects
  ]) ++ (with pkgs-unstable; [
    chromium
    microsoft-edge
    yt-dlp
    darktable
    opencode
  ]);

  programs.home-manager.enable = true;

  home.stateVersion = "25.11";
}
