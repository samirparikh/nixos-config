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
- **nixpkgs 26.11** as the stable channel
- **nixpkgs-unstable** exposed as `pkgs-unstable` for packages that need frequent updates (yt-dlp, opencode, chromium, etc.)
- **home-manager** (release-26.11) integrated as a NixOS module, managing the `samir` user
- **sops-nix** for secrets, encrypted with age at `~/.config/sops/age/keys.txt`
- **catppuccin** theme module applied via home-manager.

`system.stateVersion` and `home.stateVersion` are deliberately *not* 26.05 — they are first-install pins, not running-version indicators. Current values: `nixos` 25.05/25.05, `t450s` 26.05/25.11. Never bump them as part of a channel upgrade.

### Reproducibility: flake.lock must stay tracked

`.gitignore` carries a blanket `*.lock` with an explicit `!flake.lock` negation. **Do not remove that negation.** For a git flake, Nix only reads git-tracked files, so an ignored `flake.lock` is invisible: every `nix` invocation silently re-resolves all inputs to their current branch HEAD and the two hosts drift onto different nixpkgs revisions. The symptom is a `warning: updating lock file ...` block listing `Added input` for *every* input on an otherwise no-op command.

The same rule bites any **new module file**: add it to git before `nix build`, or evaluation fails with `Path '...' in the repository is not tracked by Git`.

### Input pins

**There are no rev pins.** Every input follows a branch, so `nix flake update` moves all of them. Keep it that way — the goal is to minimise ties to older trees. Before adding a `?rev=` or a hardcoded `hash`, record *why* in a comment, or the next reader has to rediscover it.

Every input follows `nixpkgs`. Catppuccin used to follow `nixpkgs-unstable` as a rustc workaround — its `whiskers` theme renderer required a Rust feature stabilised only in 1.99, which 26.05's 1.95 lacked — but 26.11 ships 1.99.1, so the follows was flipped back.

Two global catppuccin toggles are pinned in `home/programs/catppuccin.nix` (imported by both hosts): `autoEnable = false`, `enable = true`. Upstream is mid-migration to `autoEnable` as the port auto-enrollment switch and `enable` as a global kill switch; setting both explicitly keeps the config's meaning stable when that flips. **Only the starship port is enabled** (`catppuccin.starship.enable` in `terminal/starship.nix`); every other port is off. If you change these, snapshot the per-port `catppuccin.<port>.enable` values before and after — the warning is easy to silence in a way that silently themes everything.

Transitive leftovers, neither worth chasing: `flake-parts` (2024-12-04, via `nur`, lib-only) and `speedup` (your own flake — "stale" only because it has no newer commits).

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

### t450s divergences

The laptop deliberately diverges from the desktop in a handful of places. These are intentional and have cost real debugging to establish — do not mechanically erase them.

- **`system.stateVersion = "26.05"`** (`hosts/t450s/default.nix`) and **`home.stateVersion = "25.11"`** (`home/t450s/default.nix`). First-install pins, not running-version indicators. **Never bump them**, including through channel upgrades. The desktop's differing values (25.05/25.05) are equally correct.
- **Boot config is inlined, not shared.** The laptop is legacy BIOS with GRUB on `/dev/sda`, single ext4 partition, no LUKS. **Do not import `modules/system/boot-uefi.nix` on t450s** — it would try to take over EFI. The shared `modules/system/kernel.nix` (`boot.kernelPackages = pkgs.linuxPackages_latest`) is imported on both hosts; it is what used to be bundled with the loader in the old `boot.nix`.
- **`sops-nix` and secrets stay off t450s.** See "Secrets" above.
- **`btrfs-subvolumes.nix` stays off t450s** — hardcoded to the desktop's btrfs UUID, and its tmpfiles rules create `~/Desktop`, `~/Documents` etc. that the ext4 laptop does not need.
- **`dns.nix` stays off t450s.** It installs the `nextdns` package and the `configure-search-domain` oneshot that depends on sops. The laptop imports `modules/services/dns-resolved.nix` instead, which pins DNS to AdGuard over the tailnet (`100.96.175.20`) rather than the LAN IP (`192.168.1.229`) — reachable from every network at the cost of a hard dependency on Tailscale being up.
- **`nix-ld` stays off t450s** until something actually needs to run a non-nixpkgs dynamically linked binary there.

### DNS, and why the browser escapes AdGuard

Both hosts route all DNS to the **AdGuard Home appliance** — it does *not* run on either machine. They reach it by different addresses: `nixos` imports `modules/services/dns.nix` and pins the LAN IP `192.168.1.229`; `t450s` imports `dns-resolved.nix` and pins the tailnet IP `100.96.175.20` (see "t450s divergences" above). Both set `Domains = "~."` to force everything through AdGuard, `FallbackDNS = []` so an AdGuard outage fails loudly instead of silently leaking to Google/Cloudflare, and NetworkManager with `ignore-auto-dns` so DHCP can't override the pin.

`dns-resolved.nix` is **not** a "portable subset" of `dns.nix` — both pin DNS and apply the same firewall structure. It differs only in omitting the `nextdns` package and the sops-coupled `configure-search-domain` oneshot.

NextDNS is retired — superseded by the AdGuard pin, commented out in `dns.nix`. The `nextdns` CLI is still in `systemPackages` but nothing uses it.

**The port-53 firewall cannot stop DNS-over-HTTPS, by construction.** `networking.firewall.extraCommands` allow-lists `--dport 53` to loopback, AdGuard, Tailscale MagicDNS, and Mullvad-on-`wg0-mullvad`, rejecting all other IPv4 DNS and *all* IPv6 DNS. DoH is port 443 TLS to an ordinary-looking web host, indistinguishable from any other HTTPS request at the packet-filter level. The port-53 lockdown still earns its keep against classic resolver leaks, but it is structurally blind to DoH. Don't reach for a firewall rule to fix a DoH bypass — fix it at the client.

**Diagnosed 2026-12-19: Firefox bypasses AdGuard via DoH.** Symptom was a domain blocked in AdGuard (`amazon.com`) still loading in Firefox. AdGuard was working correctly the whole time — both `dig @192.168.1.229 amazon.com` and `dig @127.0.0.53 amazon.com` returned `0.0.0.0`. Firefox simply wasn't asking. `~/.mozilla/firefox/samir/prefs.js` (the active profile per `profiles.ini`) carries Mozilla's US auto-rollout:

```
doh-rollout.mode         = 2        # DoH active, TRR-first
doh-rollout.self-enabled = true
doh-rollout.uri          = "https://mozilla.cloudflare-dns.com/dns-query"
```

**Still unfixed** — see open item 3 for the patch. When fixing, prefer `programs.firefox.policies.DNSOverHTTPS = { Enabled = false; Locked = true; }` over profile prefs alone: policy writes `policies.json`, which the rollout heuristics cannot override and which greys out the UI toggle, whereas a bare pref can be flipped back by Mozilla. `programs.firefox.policies` is a long-standing home-manager option (defined in `modules/programs/firefox/mkFirefoxModule.nix`, where it feeds the wrapper's `extraPolicies`) — confirmed present on the 26.05 pin; re-confirm on 26.11 if it fails to evaluate. `network.trr.mode = 5` means "off by choice" (not `0`, which merely means "off by default" and lets the rollout re-enable it).

**Two adjacent bypasses, both separate from DoH:**

- **Mozilla IP Protection** — `home/programs/firefox.nix:63` sets `browser.ipProtection.enabled = true`; the profile shows `egressLocation = "BE"` and `userEnableCount = 3`. When toggled on, traffic *and* DNS egress through Mozilla's proxy, bypassing AdGuard regardless of the DoH setting. Deliberately configured, so it's a choice rather than a bug — but it is a second hole, and disabling DoH alone does not close it.
- **Chromium** — `~/.config/chromium/Local State` has `dns_over_https.mode = "automatic"`. Automatic only upgrades when the configured resolver is on Chromium's known-provider list; both `192.168.1.229` and `100.96.175.20` are private addresses, so no upgrade happens and AdGuard is respected today. Not guaranteed across versions, so re-check if blocks start leaking in Chromium.

Verify any fix at `about:networking#dns` — the **TRR** column should read `false` for every row. Note that `resolvectl query` reporting a blocked answer proves only that *resolved* is filtered; it says nothing about what the browser is doing.

### Temporary: .NET tooling disabled

The following .NET-touching packages are commented out to avoid building `dotnet-vmr-10.0.301` (and `10.0.9` transitively) from source, which had no binary cache on the nixpkgs pin at the time (then 25.11/unstable) and takes hours. Not yet re-checked against 26.11 — see open item 1.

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

### 26.05 runtime breakage

Three things broke at *runtime* rather than at eval, so a clean `nix build` said nothing about them. All are fixed; the notes are here to stop them being reintroduced.

**Do not use `require("nvim-treesitter.configs")`.** nixpkgs 26.05 ships nvim-treesitter from the rewritten `main` branch, which deleted that module and the `setup{ highlight, indent }` API. Highlighting is now Neovim core's (`vim.treesitter.start()`); indent is the plugin's only remaining contribution (`require('nvim-treesitter').indentexpr()`). `init.lua` wires both from one `FileType` autocommand. `vimPlugins.nvim-treesitter-legacy` exists in nixpkgs if the old API is ever needed, but prefer the new one.

Note that `nvim-treesitter.withAllGrammars` has the **same `outPath`** as the bare plugin and contains no `parser/` directory — `withPlugins` only sets `passthru.dependencies`, and parsers arrive as separate runtimepath entries. This looks broken and is not; verify with `nvim --headless -c 'lua print(#vim.api.nvim_get_runtime_file("parser/*.so", true))'` (expect ~333), not by inspecting the store path.

**copilot.lua needs an explicit server path.** It looks for `copilot/js/language-server.js` on the runtimepath, but upstream vendors the server as a release artifact and ships an empty `deps/` in git — so no `fetchFromGitHub`-based package can ever contain it, and the plugin's fallback tries to download a zip from GitHub into its own read-only store path. `home/programs/terminal/neovim/default.nix` injects `pkgs.copilot-language-server` via the `nixPaths` vim-global block, and `init.lua` selects `server.type = "binary"` with `custom_server_filepath`. That combination makes `binary.setup()` mark itself initialized, which makes `init()` early-return before the download.

**Check `git --list-cmds=builtins` before adding a git alias.** git 2.54 added a builtin `git history` (`reword`/`split`), which silently shadowed the `history` alias — builtins always win and git emits no warning. The alias is now `hist`.

### Post-channel-jump verification playbook

Run after any channel jump or kernel bump, on either host. The 26.05 round proved a clean `nix build` says nothing about runtime breakage, so none of this is skippable — each check guards a specific failure from the section above. Lives here, not in an open item, so it outlives whichever upgrade is currently in flight.

```bash
nixos-version                                # confirm you booted the new generation
systemctl --failed                           # expect "0 loaded units listed"
nvim --headless -c 'qa'                      # zero output = treesitter + copilot OK
git hist | head -3                           # alias resolves, not shadowed by a builtin
tailscale status | head -3                   # tailnet up
bluetoothctl show | head -5                  # adapter present
```

Desktop only (both are sops-coupled; t450s has neither):

```bash
systemctl is-active configure-search-domain  # active
resolvectl domain                            # search domain still set
test -e /run/secrets/search_domain; echo $?  # 0
```

`/run/secrets.d` is `root:keys` and `samir` is not in `keys`, so `ls /run/secrets` fails without sudo. Test individual paths by name instead — traverse (`--x`) is permitted.

**DNS block re-test.** Confirms the resolver still reaches AdGuard *and* still honours its blocklist — a reachable resolver that stopped filtering looks identical to a working one from `resolvectl` alone. Substitute any domain you currently block (`amazon.com` was the 2026-12-19 case); picking an unblocked domain makes this check silently vacuous.

```bash
resolvectl dns                               # desktop: 192.168.1.229 / t450s: 100.96.175.20
dig +short @192.168.1.229 amazon.com         # 0.0.0.0 — AdGuard itself is blocking
dig +short @127.0.0.53  amazon.com           # 0.0.0.0 — resolved is routed through it
```

Both must return `0.0.0.0`. First passes, second doesn't → the pin or the firewall allow-list regressed. Neither passes → check AdGuard itself before suspecting this config. On t450s substitute `100.96.175.20`, and note its pin is a hard dependency on Tailscale being up, so check `tailscale status` first there.

**This proves nothing about browsers.** Firefox resolves over DoH and bypasses every check above (open item 3) — so a passing `dig` alongside a blocked site that still loads is the *expected* state until that is fixed, not a new regression. Check browsers separately at `about:networking#dns`.

## Open items / next session TODOs

Kept here (rather than in a separate TODO file) so `CLAUDE.md`'s always-loaded context surfaces them at the start of every session.

### 1. Restore .NET tooling on both hosts

Blocked on `dotnet-vmr-10.0.301` (and 8.0.x, transitively) having no binary cache. **Not yet re-tested against 26.11** — the 26.11 cache may well have prebuilt these, which is what would unblock this. See "Temporary: .NET tooling disabled" above for the full list of packages to un-stub.

Sequence when unblocking:
1. Un-stub the packages first (steps 2–3 below), *then* run the `nix-store --realise --dry-run` check. Running it while they're commented out proves nothing — they aren't in the closure.
2. Restore the neovim `nixPaths` interpolations back to `${pkgs.omnisharp-roslyn}/bin/OmniSharp` etc., and uncomment the corresponding `extraPackages` entries in `home/programs/terminal/neovim/default.nix`.
3. In `home/nixos/default.nix`, uncomment `jetbrains.rider`, `dotnet-sdk_10`, `netcoredbg`, `fantomas`.
4. If any dotnet-vmr line shows `will be built`, revert and stop — a source build is still required and we're not ready.
5. On t450s, the shared neovim module change alone re-enables .NET LSPs there; if you also want the Rider/SDK stack on the laptop, add those packages explicitly to `home/t450s/default.nix` (they were never in the laptop config).
6. Rebuild both hosts.

### 2. Rebuild `nixos` on 26.11

`flake.nix` is pinned to 26.11 and the laptop has been rebuilt and verified against it (2026-12-12). The desktop has not been rebuilt yet, so the two hosts are once again on different running channels — the same split that made the 26.05 bump awkward.

To finish, on the desktop:

```bash
cd ~/nixos-config && git pull
nix build .#nixosConfigurations.nixos.config.system.build.toplevel
sudo nixos-rebuild boot --flake .#nixos
sudo reboot
```

Use `boot` (not `switch`) — the jump crosses a channel. The desktop's bootloader is UEFI + systemd-boot, so a bad activation just means picking the previous entry at boot.

The one 26.11 eval-time assertion both hosts shared is the Mullvad daemon/GUI split; that fix is already in-tree (see `modules/services/services.nix`), so the desktop rebuild should not re-encounter it. `.NET` (item 1) can ride this rebuild — un-stub first, run the cache dry-run, revert if anything shows "will be built". Prefer not to: one variable at a time across a channel jump.

After reboot, run the "Post-channel-jump verification playbook" (under Architecture above) — all of it, including the DNS block re-test.

Separately, "leaning further on `nixpkgs-unstable`" was the longer-term framing on the original item. Nothing concrete has happened there beyond already being branch-pinned (which makes a flip trivial if it's ever wanted). Not tracked here as a live TODO.

### 3. Disable Firefox DoH so AdGuard blocks actually apply

Diagnosed 2026-12-19, **patch not yet applied**. Full analysis in "DNS, and why the browser escapes AdGuard" above. Firefox resolves over Cloudflare DoH and ignores the AdGuard pin, so domains blocked in AdGuard still load.

`home/programs/firefox.nix` is imported by **both** hosts, so this change lands on the laptop too. t450s is already on 26.11 and can take it on a normal rebuild; the desktop picks it up with the pending rebuild in item 2.

```nix
programs.firefox = {
  policies.DNSOverHTTPS = {
    Enabled = false;
    Locked = true;
  };

  profiles.samir.settings = {
    "network.trr.mode" = 5;              # 5 = off by choice; 0 lets the rollout re-enable
    "doh-rollout.disable-heuristics" = true;
  };
};
```

Then confirm at `about:networking#dns` (TRR column all `false`) and re-test a domain blocked in AdGuard.

Deliberately **out of scope**: `browser.ipProtection.enabled` stays as-is. It's a configured choice, not an oversight — but note that leaving it on means AdGuard is still bypassed whenever the proxy is toggled on, so "blocked in AdGuard" is not a security guarantee on this machine.
