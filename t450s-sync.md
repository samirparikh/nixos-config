# t450s sync plan

Bring the laptop (`t450s`) up to the desktop's (`nixos`) current state, so
both hosts are on the same footing before upgrading either to NixOS 26.11 /
unstable (CLAUDE.md open item 3).

Supersedes `t450s-rollout.md`, which covered the original bring-up and is
complete. Its durable decisions are carried forward under "Decisions that
must not be re-litigated" below; the step-by-step history lives in git.

## The short version

**The laptop's config is already nearly identical to the desktop's.** The gap
is not configuration — it is that **t450s has never been rebuilt since the
26.05 bump**. Everything from that upgrade and the follow-up fix session is
committed and pushed but has never been activated on the laptop.

So this is mostly one careful rebuild plus verification, not a porting
exercise. Phases 1–2 are the required work. Phases 3–4 are optional
divergence decisions.

## Verified parity (as of 2026-12-05, from the desktop)

Checked by evaluating both `nixosConfigurations` rather than by reading:

| Area | Status |
|---|---|
| Core system options | **Match** — timezone, locale, tailscale, firewall, printing, bluetooth, SDDM, fish all identical |
| Home-manager imports | **Match** except `terminal/zed` + `vscode.nix` (desktop only) |
| Home packages | Laptop is a strict **subset** — 33 vs 45, nothing laptop-only |
| System packages | 224 vs 228; every difference traces to filesystem/bootloader |
| Shared modules | Identical by construction — both import the same `home/programs/*` |
| `.#t450s` builds | **Yes**, zero evaluation warnings, on the current flake |

That last row is the important one: the laptop config already builds cleanly
against everything in this repo today. The rebuild should be uneventful.

## Phase 1 — Get the laptop onto the current flake

This carries: 26.05, the pinned home-manager defaults, the treesitter and
Copilot fixes, the `git hist` rename, the catppuccin unpin, and the
`nodejs_22` removal.

**Pre-flight, on the laptop:**

```bash
nixos-version                 # expect something older than 26.05.x
df -h /nix                    # a channel bump needs several GB free
sudo nix-env --list-generations --profile /nix/var/nix/profiles/system | tail -3
```

Note the current generation number — that is the rollback target.

**Then:**

```bash
cd ~/nixos-config && git pull

# 1. Build only. No activation, no bootloader touch.
nix build .#nixosConfigurations.t450s.config.system.build.toplevel

# 2. Confirm nothing surprising wants a source build.
nix-store --realise --dry-run \
  $(nix eval --raw .#nixosConfigurations.t450s.config.system.build.toplevel.drvPath) \
  2>&1 | grep -A20 "will be built"
```

If step 2 lists anything heavy (dotnet-vmr, a full rust/llvm toolchain),
**stop** and investigate before activating.

**Activate with `boot`, not `switch`.** This differs from
`t450s-rollout.md`'s per-step advice, and deliberately: that advice was for
small config deltas on an already-current system. This jump crosses a
channel and a kernel, and the laptop boots legacy BIOS off GRUB on
`/dev/sda`. `boot` stages the generation and leaves the running system
untouched, so a bad activation costs a reboot rather than a live breakage.

```bash
sudo nixos-rebuild boot --flake .#t450s
sudo reboot
```

No `--install-bootloader` — GRUB is already NixOS-managed.

## Phase 2 — Verify after reboot

```bash
nixos-version                                 # expect 26.05.x
nvim --headless -c 'qa'                       # zero output: treesitter + copilot OK
git hist | head -3                            # the renamed alias resolves
systemctl --failed                            # expect none
```

Then the laptop-specific things the desktop can't prove:

```bash
tailscale status                              # tailnet reachable
nmcli device status                           # wifi up
bluetoothctl show                             # controller present
systemctl status display-manager              # SDDM/Plasma up
resolvectl status | head                      # DNS sane on a non-home network
```

Skip the sops checks — the laptop has no secrets (see below).

Treesitter and Copilot are worth checking explicitly because both broke at
*runtime* on the desktop while building perfectly cleanly. A green build
proves nothing about them. See CLAUDE.md "26.05 runtime breakage".

## Phase 3 — Decide the remaining divergences

None of these block the 26.11 upgrade. Each is a deliberate choice, not
drift to be mechanically erased. Decide, then record the decision here.

**Home packages the desktop has and the laptop does not** (12):

| Package | Likely call |
|---|---|
| `keepassxc`, `kmymoney`, `qbittorrent`, `kclock` | Desktop-shaped apps — probably leave off |
| `vscode`, `zed` | Editors; the laptop uses neovim. Leave off unless wanted |
| `sops`, `age` | Only useful with secrets, which the laptop deliberately lacks |
| `pandoc`, `python3`, `dig` (bind), `weechat` | Genuinely portable CLI tools — the most likely "yes, add these" |

**System packages:** `wget` is desktop-only and harmless to add. The rest
(`btrbk`, `btrfs-progs`, `cryptsetup`, `mtools`, `nextdns`, `ld-library-path`)
are all filesystem-, backup-, or module-specific and should stay off.

## Phase 4 — Optional: sync the kernel

The laptop runs **6.18.66**, the desktop **7.3.7**. That is not an explicit
laptop choice — it falls out of an architectural wart:

`modules/system/boot.nix` bundles two unrelated concerns, the UEFI /
systemd-boot loader *and* `boot.kernelPackages = pkgs.linuxPackages_latest`.
The laptop cannot import it (legacy BIOS; see below), so it also silently
misses the kernel choice.

Two options:

1. **Quick:** add `boot.kernelPackages = pkgs.linuxPackages_latest;` directly
   to `hosts/t450s/default.nix`. One line, leaves the wart in place.
2. **Clean:** split `boot.nix` into `modules/system/boot-uefi.nix` (loader,
   desktop only) and `modules/system/kernel.nix` (shared), then import the
   kernel module on both hosts. Fixes the coupling for good.

Prefer 2 — it is the same shared-module pattern the rest of the repo uses.

**Do this as its own commit and its own rebuild, after Phase 2 is verified.**
A kernel jump on a machine that kernel-panicked during its original install
deserves to be isolated so a regression is unambiguous. A T450s is
old, well-supported hardware, so 7.3 should be fine — but find out on its
own generation, not bundled with a channel bump.

## Phase 5 — Then upgrade both to 26.11

Once Phase 2 is verified and Phases 3–4 are decided, the hosts are in sync
and CLAUDE.md open item 3 can proceed, doing the desktop first.

## Decisions that must not be re-litigated

Carried forward from `t450s-rollout.md`. These are intentional and have
cost real debugging to establish.

- **`system.stateVersion = "26.05"`** (`hosts/t450s/default.nix`) and
  **`home.stateVersion = "25.11"`** (`home/t450s/default.nix`). First-install
  pins, not running-version indicators. **Never bump them**, including during
  the 26.11 upgrade. The desktop's differing values (25.05/25.05) are equally
  correct. (The original note tied `home.stateVersion` to home-manager
  `release-25.11`; that rationale is obsolete now that home-manager is
  `release-26.05`, but the value is still right and still must not change.)
- **Boot config is inlined, not shared.** The laptop is legacy BIOS with GRUB
  on `/dev/sda`, single ext4 partition, no LUKS. The desktop is UEFI +
  systemd-boot on LUKS/btrfs. **Do not import `modules/system/boot.nix` on
  t450s** — it would try to take over EFI. See Phase 4 for the kernel
  consequence.
- **`sops-nix` and secrets stay off t450s.** `.sops.yaml` has a single
  recipient (`&nixos`), so the laptop could not decrypt the files even if it
  imported the module. Enabling it means adding the laptop's age key,
  `sops updatekeys` on every file, and provisioning
  `~/.config/sops/age/keys.txt`. See CLAUDE.md "Secrets".
- **`btrfs-subvolumes.nix` stays off t450s** — hardcoded to the desktop's
  btrfs UUID, and its tmpfiles rules create `~/Desktop`, `~/Documents` etc.
  that the ext4 laptop does not need.
- **`dns.nix` stays off t450s.** It additionally installs the `nextdns`
  package and declares the `configure-search-domain` oneshot that depends on
  sops. The laptop imports `dns-resolved.nix` instead — same AdGuard pin and
  same firewall posture, minus those two sops-coupled pieces. `dns-resolved.nix`
  pins DNS to AdGuard's **tailnet** IP (`100.96.175.20`), not the LAN IP, so
  AdGuard is reachable from every network at the cost of a hard dependency on
  Tailscale being up.
- **`nix-ld` stays off t450s** until something actually needs to run a
  non-nixpkgs dynamically linked binary there.

## Rollback

Activation succeeded but revealed a regression:

```bash
sudo nix-env --list-generations --profile /nix/var/nix/profiles/system
sudo /nix/var/nix/profiles/system-<N-1>-link/bin/switch-to-configuration switch
```

Won't boot, or activation failed hard: reboot → GRUB menu → "NixOS — all
configurations" → pick the previous generation. Reachable because the MBR is
NixOS-managed.

Flake won't evaluate: nothing was activated, so there is nothing to roll
back. Fix the `.nix` file and retry.

## When this is done

Once Phase 2 is verified and Phases 3–4 are decided, fold anything durable
into CLAUDE.md and delete this file. Do not leave it around half-true — a
stale plan is worse than none.
