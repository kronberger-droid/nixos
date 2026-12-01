{
  lib,
  pkgs,
  inputs,
  ...
}: let
  mkNixPak = inputs.nixpak.lib.nixpak {inherit lib pkgs;};

  # gurk (Signal TUI, a linked secondary device) in a bubblewrap sandbox, on
  # the pattern of nchat.nix: network, the inherited tty and its own state.
  gurk = mkNixPak {
    config = {sloth, ...}: {
      imports = [inputs.nixpak.nixpakModules.network];

      app.package = pkgs.gurk-rs;

      # No session bus, so no desktop notifications.
      dbus.enable = false;

      bubblewrap = {
        # The launcher otherwise starts bwrap in its own process group, which
        # is never the terminal's foreground group. Reading the tty then gets
        # `SIGTTIN`.
        sharePgid = true;
        # Linking writes a temp dir, and there is no host /tmp in here.
        tmpfs = ["/tmp"];
        bind.rw = [
          # The linked-device keys and the message store live in the data
          # dir, so a fresh one would mean linking again.
          (sloth.mkdir (sloth.concat' sloth.xdgDataHome "/gurk"))
          (sloth.mkdir (sloth.concat' sloth.xdgConfigHome "/gurk"))
          # Where attachments are saved. Shared with every other app.
          (sloth.concat' sloth.homeDir "/Downloads")
        ];
        # The terminal's terminfo entry comes with the system profile.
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
  home.packages = [gurk.config.env];
}
