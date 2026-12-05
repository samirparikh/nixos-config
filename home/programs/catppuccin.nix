{ ... }:

{
  # Global catppuccin/nix toggles, pinned explicitly.
  #
  # Upstream is mid-migration: `autoEnable` is becoming the switch that
  # auto-enrolls every supported port, and `enable` is becoming a global kill
  # switch for all ports and catppuccin modifications. Leaving both at their
  # defaults earns a deprecation warning and means the meaning of this config
  # changes under us when upstream flips the semantics.
  #
  # `autoEnable = false` matches the previous value of `enable`, so no port is
  # enrolled implicitly — each one opts in on its own (currently only
  # `catppuccin.starship.enable` in terminal/starship.nix). `enable = true`
  # then just means "catppuccin is allowed to act", not "theme everything".
  catppuccin = {
    enable = true;
    autoEnable = false;
  };
}
