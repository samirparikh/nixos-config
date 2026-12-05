{ config, pkgs, ... }:

{
  programs.git = {
    enable = true;

    settings = {
      user = {
        name = "Samir Parikh";
        email = "siparikh@gmail.com";
      };

      init.defaultBranch = "main";
      core.editor = "vim";
      diff.tool = "vimdiff";
      difftool.prompt = false;

      alias = {
        # Was `history` until git 2.54 (nixpkgs 26.05) added a builtin by that
        # name (`git history reword|split`). Builtins take precedence and git
        # silently ignores an alias that shadows one, so the old name was dead
        # config. Check `git --list-cmds=builtins` before adding an alias.
        hist = "log --graph --oneline --decorate --all";
      };
    };
  };
}
