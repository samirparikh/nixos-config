# NixOS Configuration

This is a modular NixOS configuration using flakes, home-manager, and sops-nix for secrets management.

## Structure

```
nixos-config/
├── flake.nix                      # Main flake configuration with inputs
├── flake.lock                     # Locked flake dependencies (must stay git-tracked)
├── .sops.yaml                     # SOPS configuration for secret encryption
├── CLAUDE.md                      # Architecture notes + open items (read this first)
├── secrets/                       # Encrypted secrets (YAML files)
│   ├── nextdns.yaml               # Retained but referenced by nothing
│   └── search-domain.yaml         # The one live secret (defaultSopsFile)
├── hosts/
│   ├── nixos/                     # Desktop host configuration
│   │   ├── default.nix            # Main host config, imports modules
│   │   ├── hardware-configuration.nix  # Hardware-specific settings
│   │   └── filesystems-home.nix   # Filesystem configuration
│   └── t450s/                     # ThinkPad laptop host configuration
│       ├── default.nix            # Inlines its own GRUB/legacy-BIOS boot config
│       └── hardware-configuration.nix
├── modules/
│   ├── system/                    # System-level modules
│   │   ├── boot-uefi.nix          # UEFI/systemd-boot loader (nixos only)
│   │   ├── kernel.nix             # Kernel package selection (both hosts)
│   │   ├── networking.nix         # Network configuration
│   │   ├── security.nix           # Security settings
│   │   ├── users.nix              # User account management
│   │   ├── locale.nix             # Locale and timezone settings
│   │   ├── btrfs-subvolumes.nix   # Btrfs subvolume management (nixos only)
│   │   └── virtualization.nix     # VM/container configuration
│   ├── hardware/                  # Hardware-specific modules
│   │   ├── audio.nix              # Audio configuration
│   │   ├── bluetooth.nix          # Bluetooth settings
│   │   └── graphics.nix           # GPU and graphics settings
│   ├── services/                  # Service configurations
│   │   ├── services.nix           # General services (incl. Tailscale)
│   │   ├── btrbk.nix              # Btrfs snapshot backups with btrbk
│   │   ├── uptime-kuma.nix        # Uptime Kuma monitoring
│   │   ├── dns.nix                # DNS pinned to AdGuard Home (nixos)
│   │   └── dns-resolved.nix       # Same pin, minus sops bits (t450s)
│   └── desktop/                   # Desktop environment modules
│       ├── kde.nix                # KDE Plasma configuration
│       └── nix-ld.nix             # Dynamic linker shim (nixos only)
└── home/
    ├── nixos/default.nix          # Desktop home-manager config + packages
    ├── t450s/default.nix          # Laptop home-manager config + packages
    └── programs/                  # Shared per-program home-manager configs
        ├── terminal/              # Terminal-related programs
        │   ├── bash.nix
        │   ├── fish.nix
        │   ├── git.nix
        │   ├── starship.nix
        │   ├── neovim/
        │   ├── tmux/
        │   ├── vim/
        │   └── zed/
        ├── catppuccin.nix         # Global catppuccin toggles (both hosts)
        ├── direnv.nix             # direnv configuration
        ├── firefox.nix            # Firefox configuration with extensions
        ├── vscode.nix             # VS Code configuration
        └── virtmanager.nix        # Virtual Machine Manager
```

Each host picks its own subset of `home/programs/*`, so the two hosts share the
program modules but not the package list.

### Flake Inputs

This configuration uses the following flake inputs:
- **nixpkgs** - NixOS package collection (26.11, the stable channel)
- **nixpkgs-unstable** - Exposed as `pkgs-unstable` for packages needing frequent updates
- **home-manager** - User environment management (release-26.11)
- **nur** - Nix User Repository (for Firefox extensions)
- **speedup** - Custom package
- **catppuccin** - Catppuccin theming
- **sops-nix** - Secret management with SOPS

There are no rev pins — every input follows a branch, so `nix flake update` moves
all of them.

## Usage

### First-time setup

1. Review and customize the configuration files
2. Update `hosts/nixos/hardware-configuration.nix` with your hardware details:
   ```bash
   sudo cp /etc/nixos/hardware-configuration.nix hosts/nixos/
   ```
3. Adjust settings in `hosts/nixos/default.nix`

### Building the configuration

```bash
# Build and switch to the new configuration (use .#t450s on the laptop)
sudo nixos-rebuild switch --flake .#nixos

# Test without switching
sudo nixos-rebuild test --flake .#nixos

# Update all flake inputs
nix flake update

# Update a single input
nix flake update nixpkgs

# Surface evaluation warnings without building
nix eval --raw .#nixosConfigurations.nixos.config.system.build.toplevel.drvPath
```

> **Note:** the config is on 26.11, but `nixos` (desktop) has not yet been rebuilt onto
> it. Use `nixos-rebuild boot` + reboot rather than `switch` for that first jump, since
> it crosses a channel. See open item 2 in `CLAUDE.md`.

## Customization

### Enable/Disable Features

There is no custom options layer (no `mySystem.*` namespace). Features are toggled by
adding or commenting out module imports in `hosts/<host>/default.nix` and
`home/<host>/default.nix`.

**Virtualization is a coupled toggle** — enabling it requires *both*:

```nix
# hosts/<host>/default.nix
../../modules/system/virtualization.nix
# home/<host>/default.nix
../programs/virtmanager.nix
```

Comments in both files flag the dependency.

### Add New Modules

1. Create a new module file in the appropriate `modules/` subdirectory
2. Import it in your host configuration
3. **`git add` it before building.** For a git flake, Nix only reads git-tracked files,
   so an untracked module fails evaluation with
   `Path '...' in the repository is not tracked by Git`.

## SOPS Encryption for Secrets

This configuration uses [sops-nix](https://github.com/Mic92/sops-nix) to securely manage secrets using age encryption.

### Initial Setup

1. **Generate an age key** (if you don't have one):
   ```bash
   mkdir -p ~/.config/sops/age
   age-keygen -o ~/.config/sops/age/keys.txt
   ```

2. **Get your public key**:
   ```bash
   age-keygen -y ~/.config/sops/age/keys.txt
   ```
   This will output something like: `age1vg35exts78hl2j753r8dr48y36pk729ds37yj7mt6hxg3dvesctsacux0p`

3. **Update `.sops.yaml`** with your public key:
   ```yaml
   keys:
     - &nixos age1vg35exts78hl2j753r8dr48y36pk729ds37yj7mt6hxg3dvesctsacux0p

   creation_rules:
     - path_regex: secrets/.*\.yaml$
       key_groups:
         - age:
             - *nixos
   ```

### Creating and Encrypting Secrets

1. **Create a new secret file**:
   ```bash
   # Create the secrets directory if it doesn't exist
   mkdir -p secrets

   # Create and edit a new encrypted secret
   sops secrets/my-secret.yaml
   ```

2. **Edit the secret** in your editor (SOPS will decrypt it automatically):
   ```
   sops secretsfile.yaml
   ```
   To view the secret:
   ```
   sops -d secretsfile.yaml

   # Example secret structure
   my_api_key: sk-1234567890abcdef
   database_password: super-secret-password
   ```

   When you save and exit, SOPS will automatically encrypt the file.

3. **Verify the secret is encrypted**:
   ```bash
   cat secrets/my-secret.yaml
   ```
   You should see encrypted content with SOPS metadata.

### Using Secrets in NixOS Configuration

1. **Import sops-nix module** in `hosts/nixos/default.nix`:
   ```nix
   imports = [
     inputs.sops-nix.nixosModules.sops
     # ... other imports
   ];
   ```

2. **Configure SOPS** in your host configuration:
   ```nix
   sops = {
     defaultSopsFile = ../../secrets/my-secret.yaml;
     age.keyFile = "/home/samir/.config/sops/age/keys.txt";

     # Define secrets to be made available
     secrets.my_api_key = {};
     secrets.database_password = {
       sopsFile = ../../secrets/other-secret.yaml;  # Optional: use different file
     };
   };
   ```

3. **Reference secrets in your configuration**:
   ```nix
   # The decrypted secret will be available at runtime
   services.myservice = {
     enable = true;
     apiKeyFile = config.sops.secrets.my_api_key.path;
   };
   ```

### Modifying Existing Secrets

1. **Edit an encrypted secret**:
   ```bash
   sops secrets/my-secret.yaml
   ```
   SOPS will decrypt the file, open your editor, and re-encrypt on save.

2. **Add a new key to an existing secret**:
   Just edit the file with `sops` and add the new key-value pair.

3. **Rotate encryption keys**:
   ```bash
   # Update .sops.yaml with new public key
   # Then re-encrypt all secrets
   sops updatekeys secrets/my-secret.yaml
   ```

### Example: Current Configuration

There is exactly **one live secret**:

- **Search domain** (`secrets/search-domain.yaml`, also the `defaultSopsFile`) — read by
  the `configure-search-domain` oneshot in `modules/services/dns.nix` to write
  `/etc/systemd/resolved.conf.d/90-search-domain.conf`. Declared in
  `hosts/nixos/default.nix` and accessed via `config.sops.secrets.search_domain.path`.

`secrets/nextdns.yaml` is retained but **referenced by nothing** — NextDNS was superseded
by the AdGuard Home pin, and the `nextdns_config` declaration was removed because
sops-nix decrypts every declared secret into `/run/secrets` at boot whether or not
anything reads it. Don't declare a secret until its consumer exists.

**sops is desktop-only.** `t450s` imports `modules/services/dns-resolved.nix` instead of
`dns.nix` and declares no secrets. `.sops.yaml` lists one recipient, so the laptop cannot
decrypt these files even if it imported the module.

### Important Notes

- **Never commit unencrypted secrets** to git
- The `.sops.yaml` file and encrypted secret files in `secrets/` are safe to commit
- The private key (`~/.config/sops/age/keys.txt`) must **never** be committed
- Each secret file is encrypted with the public keys defined in `.sops.yaml`
- Secrets are decrypted at activation time and made available to services

## DNS

Both hosts route all DNS to an **AdGuard Home appliance** — it does not run on either
machine. They reach it by different addresses:

| Host | Module | AdGuard address |
|------|--------|-----------------|
| `nixos` | `modules/services/dns.nix` | `192.168.1.229` (LAN) |
| `t450s` | `modules/services/dns-resolved.nix` | `100.96.175.20` (tailnet) |

The laptop uses the tailnet IP so AdGuard stays reachable from every network it connects
to, at the cost of a hard dependency on Tailscale being up. `dns-resolved.nix` is *not* a
subset of `dns.nix` — both pin DNS and apply the same firewall structure; it differs only
in omitting the NextDNS package and the sops-coupled search-domain oneshot.

`services.resolved` sets `Domains = "~."` to force all queries through AdGuard, and
`FallbackDNS = []` so an AdGuard outage fails loudly instead of silently leaking to a
public resolver. NetworkManager runs with `ipv4/ipv6.ignore-auto-dns = true` so
DHCP-advertised resolvers can't override the pin.

The firewall allow-lists outbound port 53 to loopback, AdGuard, Tailscale MagicDNS, and
Mullvad (only on `wg0-mullvad`), rejecting all other IPv4 DNS and **all** IPv6 DNS.

### Known gap: browsers bypass AdGuard via DNS-over-HTTPS

**A port-53 allow-list cannot filter DoH.** DoH is port 443 TLS to an ordinary-looking
web host, indistinguishable from other HTTPS traffic at the packet-filter level. Firefox
ships with Mozilla's DoH rollout enabled for US users and resolves via Cloudflare,
so **domains blocked in AdGuard still load in Firefox**. Mozilla IP Protection
(`browser.ipProtection.enabled`, set in `home/programs/firefox.nix`) is a second,
independent bypass.

This is not yet fixed. See the DNS section and open item 3 in `CLAUDE.md` for the
analysis and the patch. Verify any fix at `about:networking#dns` — the TRR column should
read `false` for every row. Note that `resolvectl query` showing a blocked answer proves
only that systemd-resolved is filtered; it says nothing about what a browser is doing.

## Btrfs Backups with btrbk

This configuration uses [btrbk](https://digint.ch/btrbk/) to automatically back up btrfs subvolumes to a remote server via SSH.

### Backup Schedule

| Subvolume | Schedule | Local Retention | Remote Retention |
|-----------|----------|-----------------|------------------|
| `@home-Desktop` | Daily at 01:00 | 7 days | 7d, 4w, 3m |
| `@home-Documents` | Daily at 01:00 | 7 days | 7d, 4w, 3m |
| `@home-Music` | Weekly (Mon 13:00) | 4 weeks | 4w, 6m |
| `@home-sites` | Weekly (Mon 13:00) | 4 weeks | 4w, 6m |

Backups are sent to `blbu:/mnt/storage/snapshots/` with subdirectories for each subvolume.

### Prerequisites

1. **Mount the btrfs root** - The module mounts the filesystem root at `/mnt/btrfs-root` to access all subvolumes.

2. **Create local snapshot directory**:
   ```bash
   sudo mkdir -p /mnt/btrfs-root/.snapshots
   ```

3. **Generate SSH key for btrbk** (as root):
   ```bash
   sudo ssh-keygen -t ed25519 -f /root/.ssh/btrbk_ed25519 -N ""
   ```

4. **Copy public key to remote server**:
   ```bash
   sudo cat /root/.ssh/btrbk_ed25519.pub | ssh blbu "cat >> ~/.ssh/authorized_keys"
   ```

5. **Create SSH config for root** at `/root/.ssh/config`:
   ```
   Host blbu
       HostName <IP address>
       User queenbee
       Port <port>
       IdentityFile /root/.ssh/btrbk_ed25519
   ```

6. **Create target directories on remote**:
   ```bash
   ssh blbu "sudo mkdir -p /mnt/storage/snapshots/{Desktop,Documents,Music,sites}"
   ```

### Checking Backup Status

**View scheduled timers**:
```bash
systemctl list-timers 'btrbk-*'
```

**Check service status**:
```bash
systemctl status btrbk-daily.service
systemctl status btrbk-weekly.service
```

### Viewing Logs

```bash
# All btrbk logs
journalctl -u 'btrbk-*'

# Daily backup logs
journalctl -u btrbk-daily.service

# Weekly backup logs
journalctl -u btrbk-weekly.service

# Follow logs in real-time
journalctl -fu btrbk-daily.service

# Most recent run (jump to end)
journalctl -u btrbk-daily.service -e
```

### Manual Backup Commands

```bash
# Dry run (preview without making changes)
sudo btrbk -c /etc/btrbk/daily.conf dryrun
sudo btrbk -c /etc/btrbk/weekly.conf dryrun

# Run backup manually
sudo btrbk -c /etc/btrbk/daily.conf run
sudo btrbk -c /etc/btrbk/weekly.conf run

# List all snapshots
sudo btrbk -c /etc/btrbk/daily.conf list

# Show backup statistics
sudo btrbk -c /etc/btrbk/daily.conf stats
```

### Snapshot Naming

Snapshots use the `long` timestamp format and are stored as:
```
<snapshot_name>.<YYYYMMDDTHHMMSS>
```

Example remote structure after several backups:
```
/mnt/storage/snapshots/
├── Desktop/
│   ├── Desktop.20260118T010000
│   ├── Desktop.20260119T010000
│   └── Desktop.20260120T010000
├── Documents/
│   └── ...
├── Music/
│   └── ...
└── sites/
    └── ...
```

### Configuration

The btrbk configuration is defined in `modules/services/btrbk.nix` and generates:
- `/etc/btrbk/daily.conf` - Daily backup configuration
- `/etc/btrbk/weekly.conf` - Weekly backup configuration
- `btrbk-daily.timer` / `btrbk-daily.service` - Systemd units for daily backups
- `btrbk-weekly.timer` / `btrbk-weekly.service` - Systemd units for weekly backups

## Resources

- [NixOS Manual](https://nixos.org/manual/nixos/stable/)
- [Home Manager Manual](https://nix-community.github.io/home-manager/)
- [Nix Flakes](https://nixos.wiki/wiki/Flakes)
- [sops-nix Documentation](https://github.com/Mic92/sops-nix)
- [btrbk Documentation](https://digint.ch/btrbk/doc/btrbk.1.html)
