{
  lib,
  pkgs,
  inputs,
  ...
}: let
  mkNixPak = inputs.nixpak.lib.nixpak {inherit lib pkgs;};

  # nchat (WhatsApp and Telegram TUI) in a bubblewrap sandbox, on the pattern
  # of zapzap.nix. A terminal program needs no gui-base and thus no
  # nixpak-common: no display, no GPU, no D-Bus. What is left is the network,
  # the tty it inherits from the terminal, and its own state directory.
  nchat = mkNixPak {
    config = {sloth, ...}: {
      imports = [inputs.nixpak.nixpakModules.network];

      app.package = pkgs.nchat;

      # No session bus, so desktop notifications are off. The terminal bell
      # still works.
      dbus.enable = false;

      bubblewrap = {
        # The launcher otherwise starts bwrap in its own process group, which
        # is never the terminal's foreground group. Reading the tty then gets
        # `SIGTTIN`, and `nchat --setup` aborts on its first prompt.
        sharePgid = true;
        bind.rw = [
          # Config, the linked WhatsApp session and the message cache all
          # live here, so a fresh dir would mean scanning the QR code again.
          (sloth.mkdir (sloth.concat' sloth.xdgConfigHome "/nchat"))
          # Where received media is saved. Shared with every other app.
          (sloth.concat' sloth.homeDir "/Downloads")
        ];
        # ncurses only knows the terminfo entries in its own store path. The
        # terminal's entry (`rio`) comes with the system profile.
        bind.ro = ["/run/current-system/sw/share/terminfo"];
        env = {
          TERMINFO_DIRS = "/run/current-system/sw/share/terminfo";
          GH_TOKEN = "";
          GITHUB_TOKEN = "";
          GITHUB_PERSONAL_ACCESS_TOKEN = "";
        };
      };
    };
  };
in {
  home.packages = [nchat.config.env];
}
