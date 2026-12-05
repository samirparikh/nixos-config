{
  description = "Samir's NixOS configuration";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";

    # home-manager, used for managing user configuration
    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Add NUR for Firefox extensions
    nur.url = "github:nix-community/NUR";

    speedup = {
      url = "github:samirparikh/speedup";
      # Without this, speedup pulls its own nixpkgs (was nixos-25.11) into
      # evaluation as a second full tree.
      inputs.nixpkgs.follows = "nixpkgs";
    };

    catppuccin = {
      url = "github:catppuccin/nix";
      # Follows unstable, not `nixpkgs`: catppuccin's whiskers (the Rust theme
      # renderer) uses a library feature that is still unstable in 26.05's
      # rustc 1.95, so it fails to compile there. Unstable has 1.99. Only the
      # theme-rendering derivations are affected, not the home-manager modules.
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = inputs@{
    nixpkgs,
    nixpkgs-unstable,
    home-manager,
    ...
  }:
  let
    system = "x86_64-linux";
    pkgs-unstable = import nixpkgs-unstable {
      inherit system;
      config.allowUnfree = true;
    };
    mkHost = { hostModule, homeModule }: nixpkgs.lib.nixosSystem {

      # Pass all inputs to NixOS modules
      specialArgs = { inherit inputs pkgs-unstable; };

      modules = [
        hostModule

        ({ config, lib, ... }:
        {
          programs.command-not-found.enable = false;
          programs.nix-index.enable = true;

          # Temporary: upstream force-pushed the copilot.lua v2.0.4 tag on
          # GitHub after nixpkgs 26.05 recorded its hash, so the pinned SHA
          # no longer matches. Pin the new content hash to unblock eval.
          # Remove once nixpkgs regenerates its vim-plugins manifest.
          # Use `extend` (not `//`) so that plugins depending on copilot-lua
          # (e.g. copilot-cmp) resolve through the overridden scope and don't
          # pull the stale derivation back into the closure.
          nixpkgs.overlays = [
            (final: prev: {
              vimPlugins = prev.vimPlugins.extend (vimFinal: vimPrev: {
                copilot-lua = vimPrev.copilot-lua.overrideAttrs (_: {
                  src = prev.fetchFromGitHub {
                    owner = "zbirenbaum";
                    repo = "copilot.lua";
                    tag = "v2.0.4";
                    hash = "sha256-05f76OeWBlFmlUh90tH4XMMKfNI1jnhuIJDqYPPQokA=";
                  };
                });
              });
            })
          ];
        })

        # home-manager integration
        home-manager.nixosModules.home-manager
        {
          home-manager.useGlobalPkgs = true;
          home-manager.useUserPackages = true;

          # Pass inputs to home-manager modules
          home-manager.extraSpecialArgs = { inherit inputs pkgs-unstable; };

          home-manager.users.samir = homeModule;

          # Automatically backup existing files
          home-manager.backupFileExtension = "backup";
        }
      ];
    };
  in {
    nixosConfigurations = {
      nixos = mkHost {
        hostModule = ./hosts/nixos;
        homeModule = ./home/nixos;
      };

      t450s = mkHost {
        hostModule = ./hosts/t450s;
        homeModule = ./home/t450s;
      };
    };
  };
}
