# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Common Commands

```bash
# Apply configuration changes (replace `nixos` with `t450s` on the laptop)
sudo nixos-rebuild switch --flake .#nixos

# Test a build without switching
sudo nixos-rebuild test --flake .#nixos

# Update all flake inputs
nix flake update

# Update a single input
nix flake update nixpkgs

# Edit / create an encrypted secret
sops secrets/my-secret.yaml

# View a decrypted secret
sops -d secrets/my-secret.yaml

# btrbk: dry-run to preview backup changes
sudo btrbk -c /etc/btrbk/daily.conf dryrun
sudo btrbk -c /etc/btrbk/weekly.conf dryrun

# Check backup timer status
systemctl list-timers 'btrbk-*'

# Surface evaluation warnings (deprecated options, changed defaults) without building
nix eval --raw .#nixosConfigurations.nixos.config.system.build.toplevel.drvPath
```

## Architecture

This is a NixOS flake config for multiple hosts (x86_64-linux). Current hosts: `nixos` (desktop) and `t450s` (ThinkPad laptop, installed — `hardware-configuration.nix` is committed). It uses:
- **nixpkgs 26.05** as the stable channel
- **nixpkgs-unstable** exposed as `pkgs-unstable` for packages that need frequent updates (yt-dlp, opencode, chromium, etc.)
- **home-manager** (release-26.05) integrated as a NixOS module, managing the `samir` user
- **sops-nix** for secrets, encrypted with age at `~/.config/sops/age/keys.txt`
- **catppuccin** theme module applied via home-manager

`system.stateVersion` and `home.stateVersion` are deliberately *not* 26.05 — they are first-install pins, not running-version indicators. Current values: `nixos` 25.05/25.05, `t450s` 26.05/25.11. Never bump them as part of a channel upgrade.

### Reproducibility: flake.lock must stay tracked

`.gitignore` carries a blanket `*.lock` with an explicit `!flake.lock` negation. **Do not remove that negation.** For a git flake, Nix only reads git-tracked files, so an ignored `flake.lock` is invisible: every `nix` invocation silently re-resolves all inputs to their current branch HEAD and the two hosts drift onto different nixpkgs revisions. The symptom is a `warning: updating lock file ...` block listing `Added input` for *every* input on an otherwise no-op command.

### Module wiring

`flake.nix` defines a `mkHost { hostModule, homeModule }` helper that composes:
- `hostModule` → `hosts/<host>/default.nix` (system config)
- `homeModule` → `home/<host>/default.nix` (user/home-manager config)

Each host picks its own subset of `home/programs/*` imports, so the two hosts share the program modules but not the package list. `home/programs/` (shared) and `modules/` (shared system/hardware/services/desktop) are the reusable pieces.

`specialArgs` passes `inputs` and `pkgs-unstable` to both NixOS modules and home-manager modules, so any module can access either.

### Coupled toggles

Virtualization (`libvirt`/`virt-manager`) requires enabling **both**:
- `../../modules/system/virtualization.nix` in `hosts/<host>/default.nix`
- `../programs/virtmanager.nix` in `home/<host>/default.nix`

Comments in both files flag this dependency.

### Secrets

Secrets are encrypted YAML files under `secrets/` using age key pinned in `.sops.yaml`. The sops module is imported in `hosts/nixos/default.nix` and secrets are declared there. Secret paths are accessed at runtime via `config.sops.secrets.<name>.path`. Never add plaintext values to any `.nix` file.

### Backup

`modules/services/btrbk.nix` defines two btrbk instances (daily/weekly) that snapshot btrfs subvolumes under `/mnt/btrfs-root` and push them to remote host `blbu` over SSH as root using key `/root/.ssh/btrbk_ed25519`. A wrapper script at `/etc/btrbk/btrbk-notify.sh` sends ntfy notifications around each run.

### Temporary: .NET tooling disabled

The following .NET-touching packages are commented out to avoid building `dotnet-vmr-10.0.301` (and `10.0.9` transitively) from source, which had no binary cache on the nixpkgs pin at the time (then 25.11/unstable) and takes hours. Not yet re-checked against 26.05 — see open item 2.

- `home/nixos/default.nix` (in `home.packages`):
  - `jetbrains.rider` — wraps `dotnet-sdk-10.0.301`, the actual root cause; verified via `nix why-depends`
  - `dotnet-sdk_10`, `netcoredbg`, `fantomas`
- `home/programs/terminal/neovim/default.nix` (in `extraPackages`):
  - `omnisharp-roslyn`, `netcoredbg`, `csharpier`, `dotnet-sdk_8`, `fsautocomplete`
  - The corresponding `vim.g.nix_*_bin` interpolations in the `nixPaths` let-binding are also stubbed to empty strings (otherwise the `${pkgs.X}` references keep those derivations in the closure even when not in `extraPackages`)

**To restore:** uncomment the lines in both files and revert the `nixPaths` block in the neovim module back to its `${pkgs.X}/bin/Y` interpolations. Do this once `cache.nixos.org` has prebuilt the dotnet artifacts. Check substitutability with:

```bash
nix-store --realise --dry-run $(nix eval --raw .#nixosConfigurations.nixos.config.system.build.toplevel.drvPath)
```

If the output says "will be built", a source build is still required. If it says "will be fetched", the cache has it.

**Caveat:** that check tells you nothing about the dotnet packages while they are still commented out — they aren't in the closure to be checked. Un-stub them *first*, then run it.

### Temporary: copilot.lua overlay

`flake.nix` carries an overlay re-pinning `vimPlugins.copilot-lua`. nixpkgs 26.05 records a hash for the `v2.0.4` tag that upstream force-pushed afterwards, so every fresh fetch fails. The overlay uses `vimPlugins.extend` (not `prev.vimPlugins // { ... }`) so dependents like `copilot-cmp` resolve through the overridden scope instead of pulling the stale derivation back in via the vim-plugin fixed point.

**Remove it** once nixpkgs regenerates its vim-plugins manifest with the current upstream hash. Test by deleting the overlay and building toplevel; if the copilot-lua fetch succeeds, the overlay is obsolete.

## Open items / next session TODOs

Kept here (rather than in a separate TODO file) so `CLAUDE.md`'s always-loaded context surfaces them at the start of every session.

### 1. Land the 26.05 upgrade on `main`

**Status as of 2026-12-05: the upgrade itself is done, but it is not on `main` yet.**

What's complete:
- `flake.nix` pinned to `nixos-26.05` and `home-manager/release-26.05`; inputs re-locked.
- Both `nixosConfigurations` evaluate warning-free and build toplevel cleanly.
- Desktop `nixos` is *running* 26.05 (`nixos-version` → `26.05.20261204.64ac961`).
- 26.05 deprecation warnings resolved by pinning the changed defaults explicitly: `programs.neovim.withRuby`/`withPython3` → `false` (no plugin uses those providers), `programs.firefox.configPath` → legacy `.mozilla/firefox`.

What's left:
1. Rebuild and verify `t450s` on 26.05: `sudo nixos-rebuild boot --flake .#t450s`, reboot, confirm `nixos-version`.
2. Merge branch `fixupdate` → `main`. It is 2 commits ahead (`816b351` upgrade, `5d84a46` copilot.lua overlay), plus the warning fixes. Everything 26.05 lives only on that branch.

### 2. Restore .NET tooling on both hosts

Blocked on `dotnet-vmr-10.0.301` (and 8.0.x, transitively) having no binary cache. **Not yet re-tested against 26.05** — the stable 26.05 cache may well have prebuilt these, which is what would unblock this. See "Temporary: .NET tooling disabled" above for the full list of packages to un-stub.

Sequence when unblocking:
1. Un-stub the packages first (steps 2–3 below), *then* run the `nix-store --realise --dry-run` check. Running it while they're commented out proves nothing — they aren't in the closure.
2. Restore the neovim `nixPaths` interpolations back to `${pkgs.omnisharp-roslyn}/bin/OmniSharp` etc., and uncomment the corresponding `extraPackages` entries in `home/programs/terminal/neovim/default.nix`.
3. In `home/nixos/default.nix`, uncomment `jetbrains.rider`, `dotnet-sdk_10`, `netcoredbg`, `fantomas`.
4. If any dotnet-vmr line shows `will be built`, revert and stop — a source build is still required and we're not ready.
5. On t450s, the shared neovim module change alone re-enables .NET LSPs there; if you also want the Rider/SDK stack on the laptop, add those packages explicitly to `home/t450s/default.nix` (they were never in the laptop config).
6. Rebuild both hosts.

### 3. Drop the copilot.lua overlay

Recheck periodically; see "Temporary: copilot.lua overlay" above.
