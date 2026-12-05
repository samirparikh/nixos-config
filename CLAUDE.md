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
- **catppuccin** theme module applied via home-manager. Note its `inputs.nixpkgs` follows **`nixpkgs-unstable`**, not `nixpkgs` — see "Input pins" below.

`system.stateVersion` and `home.stateVersion` are deliberately *not* 26.05 — they are first-install pins, not running-version indicators. Current values: `nixos` 25.05/25.05, `t450s` 26.05/25.11. Never bump them as part of a channel upgrade.

### Reproducibility: flake.lock must stay tracked

`.gitignore` carries a blanket `*.lock` with an explicit `!flake.lock` negation. **Do not remove that negation.** For a git flake, Nix only reads git-tracked files, so an ignored `flake.lock` is invisible: every `nix` invocation silently re-resolves all inputs to their current branch HEAD and the two hosts drift onto different nixpkgs revisions. The symptom is a `warning: updating lock file ...` block listing `Added input` for *every* input on an otherwise no-op command.

The same rule bites any **new module file**: add it to git before `nix build`, or evaluation fails with `Path '...' in the repository is not tracked by Git`.

### Input pins

**There are no rev pins.** Every input follows a branch, so `nix flake update` moves all of them. Keep it that way — the goal is to minimise ties to older trees ahead of a 26.11/unstable move (open item 3). Before adding a `?rev=` or a hardcoded `hash`, record *why* in a comment, or the next reader has to rediscover it.

Every input that can follow `nixpkgs` does, **except catppuccin**, which follows `nixpkgs-unstable`. That is deliberate: catppuccin's `whiskers` theme renderer uses the still-unstable Rust `map_or_default`, so it fails to compile against 26.05's rustc 1.95 (unstable has 1.99). Only catppuccin's theme-rendering derivations use that nixpkgs, not its home-manager modules. Revisit once the stable channel's rustc catches up — the failure is loud and immediate, so just flip the follows and build.

Two global catppuccin toggles are pinned in `home/programs/catppuccin.nix` (imported by both hosts): `autoEnable = false`, `enable = true`. Upstream is mid-migration to `autoEnable` as the port auto-enrollment switch and `enable` as a global kill switch; setting both explicitly keeps the config's meaning stable when that flips. **Only the starship port is enabled** (`catppuccin.starship.enable` in `terminal/starship.nix`); every other port is off. If you change these, snapshot the per-port `catppuccin.<port>.enable` values before and after — the warning is easy to silence in a way that silently themes everything.

Transitive leftovers, neither worth chasing: `flake-parts` (2024-12-04, via `nur`, lib-only) and `speedup` (your own flake — "stale" only because it has no newer commits).

The one remaining hardcoded pin is the **copilot.lua overlay** below, which is a temporary workaround with its own removal test.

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

**sops is desktop-only.** `t450s` imports `modules/services/dns-resolved.nix` instead of `dns.nix` and declares no secrets. `.sops.yaml` lists one recipient (`&nixos`), so the laptop cannot decrypt these files even if it imported the module — adding secrets there means adding its age key and running `sops updatekeys` on every file.

There is exactly **one live secret**: `search_domain` (`secrets/search-domain.yaml`, also the `defaultSopsFile`), read by the `configure-search-domain` oneshot in `dns.nix` to write `/etc/systemd/resolved.conf.d/90-search-domain.conf`. `secrets/nextdns.yaml` is retained but **referenced by nothing** — see the NextDNS restore note in `dns.nix`.

Declaring a secret is not free: sops-nix decrypts every declared secret into `/run/secrets` at boot regardless of whether anything reads it. Don't declare one until its consumer exists.

To edit an encrypted file without an interactive `$EDITOR` — and without ever writing plaintext to disk — use `sops set` / `sops unset`, which rewrite in place:

```bash
SOPS_AGE_KEY_FILE=~/.config/sops/age/keys.txt sops unset secrets/nextdns.yaml '["example_key"]'
```

Verify a round-trip preserved the real values by comparing hashes rather than printing them:

```bash
sops -d --extract '["search_domain"]' secrets/search-domain.yaml | sha256sum
```

`sops.age.keyFile` points at `/home/samir/.config/sops/age/keys.txt` — *system* secrets keyed off the user's home. That works here only because `/home` is not a separate mount (it lives on the `@` subvolume of the LUKS root; only `~/Desktop`, `~/Documents`, `~/Music`, `~/Pictures`, `~/Videos` are separate subvolumes), so the key is readable by the time sops-nix activates. If secrets ever move to t450s, prefer `sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ]`, which decouples host secrets from the home layout.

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

**To restore:** uncomment the lines in both files and revert the three stubbed `vim.g.nix_*_bin` entries in the neovim module's `nixPaths` block back to their `${pkgs.X}/bin/Y` interpolations. Leave `nix_copilot_server_bin` alone — it lives in the same block but is unrelated to .NET and is *not* stubbed. Do this once `cache.nixos.org` has prebuilt the dotnet artifacts. Check substitutability with:

```bash
nix-store --realise --dry-run $(nix eval --raw .#nixosConfigurations.nixos.config.system.build.toplevel.drvPath)
```

If the output says "will be built", a source build is still required. If it says "will be fetched", the cache has it.

**Caveat:** that check tells you nothing about the dotnet packages while they are still commented out — they aren't in the closure to be checked. Un-stub them *first*, then run it.

### Temporary: copilot.lua overlay

`flake.nix` carries an overlay re-pinning `vimPlugins.copilot-lua`. nixpkgs 26.05 records a hash for the `v2.0.4` tag that upstream force-pushed afterwards, so every fresh fetch fails. The overlay uses `vimPlugins.extend` (not `prev.vimPlugins // { ... }`) so dependents like `copilot-cmp` resolve through the overridden scope instead of pulling the stale derivation back in via the vim-plugin fixed point.

**Remove it** once nixpkgs regenerates its vim-plugins manifest with the current upstream hash. Test by deleting the overlay and building toplevel; if the copilot-lua fetch succeeds, the overlay is obsolete. Removing the overlay does *not* remove the language-server wiring below — they are separate problems that happen to touch the same plugin.

### 26.05 runtime breakage

Three things broke at *runtime* rather than at eval, so a clean `nix build` said nothing about them. All are fixed; the notes are here to stop them being reintroduced.

**Do not use `require("nvim-treesitter.configs")`.** nixpkgs 26.05 ships nvim-treesitter from the rewritten `main` branch, which deleted that module and the `setup{ highlight, indent }` API. Highlighting is now Neovim core's (`vim.treesitter.start()`); indent is the plugin's only remaining contribution (`require('nvim-treesitter').indentexpr()`). `init.lua` wires both from one `FileType` autocommand. `vimPlugins.nvim-treesitter-legacy` exists in nixpkgs if the old API is ever needed, but prefer the new one.

Note that `nvim-treesitter.withAllGrammars` has the **same `outPath`** as the bare plugin and contains no `parser/` directory — `withPlugins` only sets `passthru.dependencies`, and parsers arrive as separate runtimepath entries. This looks broken and is not; verify with `nvim --headless -c 'lua print(#vim.api.nvim_get_runtime_file("parser/*.so", true))'` (expect ~333), not by inspecting the store path.

**copilot.lua needs an explicit server path.** It looks for `copilot/js/language-server.js` on the runtimepath, but upstream vendors the server as a release artifact and ships an empty `deps/` in git — so no `fetchFromGitHub`-based package can ever contain it, and the plugin's fallback tries to download a zip from GitHub into its own read-only store path. `home/programs/terminal/neovim/default.nix` injects `pkgs.copilot-language-server` via the `nixPaths` vim-global block, and `init.lua` selects `server.type = "binary"` with `custom_server_filepath`. That combination makes `binary.setup()` mark itself initialized, which makes `init()` early-return before the download.

**Check `git --list-cmds=builtins` before adding a git alias.** git 2.54 added a builtin `git history` (`reword`/`split`), which silently shadowed the `history` alias — builtins always win and git emits no warning. The alias is now `hist`.

## Open items / next session TODOs

Kept here (rather than in a separate TODO file) so `CLAUDE.md`'s always-loaded context surfaces them at the start of every session.

### 1. Finish the 26.05 rollout on t450s

**Status as of 2026-12-05: the desktop is done, switched, and verified. Only t450s is outstanding.**

What's complete on `nixos`:
- `flake.nix` pinned to `nixos-26.05` and `home-manager/release-26.05`; inputs re-locked, and `flake.lock` is tracked again so the pin is real.
- Both `nixosConfigurations` evaluate warning-free and build toplevel cleanly.
- Desktop is *running* 26.05 (`nixos-version` → `26.05.20261204.64ac961`) and has been `switch`ed onto all of the fixes below.
- 26.05 deprecation warnings resolved by pinning the changed defaults explicitly: `programs.neovim.withRuby`/`withPython3` → `false` (no plugin uses those providers), `programs.firefox.configPath` → legacy `.mozilla/firefox`.
- Runtime breakage from the bump fixed — see "26.05 runtime breakage" above.
- Dead sops config removed: the `nextdns_config` declaration and the sops-nix tutorial placeholders in `secrets/nextdns.yaml`.

Post-switch verification that passed on the desktop, worth repeating on t450s:

```bash
nvim --headless -c 'qa'                      # zero output = treesitter + copilot OK
git hist | head -3                           # the alias resolves
systemctl is-active configure-search-domain  # active
resolvectl domain                            # search domain still set
test -e /run/secrets/search_domain; echo $?  # 0
```

`/run/secrets.d` is `root:keys` and `samir` is not in `keys`, so `ls /run/secrets` fails without sudo. Test individual paths by name instead — traverse (`--x`) is permitted.

What's left: **see `t450s-sync.md`** — the phased plan for bringing the laptop to the desktop's state, which must happen before item 3. Short version: the laptop's config is already near-identical and `.#t450s` builds warning-free; it has simply never been rebuilt since the 26.05 bump. Use `nixos-rebuild boot` + reboot rather than `switch`, since the jump crosses a channel and a kernel on a legacy-BIOS machine.

That file also carries the laptop's durable decisions (stateVersion pins, inlined GRUB boot config, no sops, no `btrfs-subvolumes.nix`, no `dns.nix`, no `nix-ld`) forward from the retired `t450s-rollout.md`. Read it before advising on anything t450s.

### 2. Restore .NET tooling on both hosts

Blocked on `dotnet-vmr-10.0.301` (and 8.0.x, transitively) having no binary cache. **Not yet re-tested against 26.05** — the stable 26.05 cache may well have prebuilt these, which is what would unblock this. See "Temporary: .NET tooling disabled" above for the full list of packages to un-stub.

Sequence when unblocking:
1. Un-stub the packages first (steps 2–3 below), *then* run the `nix-store --realise --dry-run` check. Running it while they're commented out proves nothing — they aren't in the closure.
2. Restore the neovim `nixPaths` interpolations back to `${pkgs.omnisharp-roslyn}/bin/OmniSharp` etc., and uncomment the corresponding `extraPackages` entries in `home/programs/terminal/neovim/default.nix`.
3. In `home/nixos/default.nix`, uncomment `jetbrains.rider`, `dotnet-sdk_10`, `netcoredbg`, `fantomas`.
4. If any dotnet-vmr line shows `will be built`, revert and stop — a source build is still required and we're not ready.
5. On t450s, the shared neovim module change alone re-enables .NET LSPs there; if you also want the Rider/SDK stack on the laptop, add those packages explicitly to `home/t450s/default.nix` (they were never in the laptop config).
6. Rebuild both hosts.

### 3. Upgrade to NixOS 26.11 / unstable

The stated direction: move both hosts to 26.11 and lean on the unstable branch, carrying as few ties to older trees as possible.

**Gated on item 1.** Do not start this until t450s is synced to the desktop (`t450s-sync.md`). Upgrading from two different starting states means any laptop breakage is ambiguous between "26.11 broke it" and "the laptop was already behind".

Already done in service of this:
- No rev pins anywhere in `flake.nix`; every input follows a branch.
- `speedup` follows `nixpkgs`, so the lock no longer contains a `nixos-25.11` tree.
- `nodejs_22` removed (it was a Copilot dependency that stopped being one when the server moved to the native `copilot-language-server` binary).
- catppuccin unpinned from a ~14-month-old rev.

Still to resolve before or during the move:
1. **catppuccin follows `nixpkgs-unstable`** as a rustc workaround. On 26.11 check whether it can follow `nixpkgs` again — if the channel's rustc is ≥ the version that stabilised `map_or_default`, flip it and drop the comment.
2. **The copilot.lua overlay** (item 4) is the last hardcoded `hash`. A channel bump may well regenerate the manifest and make it obsolete.
3. **`nodejs_24`** in the closure is `uptime-kuma`'s dependency, not ours — nothing to do, but don't be surprised by it.
4. **`.NET` (item 2)** should be re-checked as part of this; the 26.11 cache is another chance at prebuilt dotnet-vmr artifacts.
5. Re-run the whole 26.05 playbook: expect a fresh crop of changed home-manager defaults (pin them explicitly) and of runtime-only breakage that a clean build won't catch. The "26.05 runtime breakage" section is the template for what to look for and how to verify.

### 4. Drop the copilot.lua overlay

Recheck periodically; see "Temporary: copilot.lua overlay" above.
