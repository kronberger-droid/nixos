{
  lib,
  pkgs,
  inputs,
  ...
}: let
  mkNixPak = inputs.nixpak.lib.nixpak {inherit lib pkgs;};

  # Colours are the 16 ANSI names, never hex: ncurses only accepts hex when
  # the terminal can redefine colours, and the names are resolved by the
  # terminal through `theming/ansi.nix`, so they follow the base16 scheme.
  # nchat rewrites its config on exit but ignores a failed write, so these
  # store files can be bound read-only over the ones it would generate.
  colorConf = pkgs.writeText "nchat-color.conf" ''
    top_attr=
    top_color_bg=bright_black
    top_color_fg=bright_white
    help_attr=
    help_color_bg=bright_black
    help_color_fg=white
    status_attr=
    status_color_bg=bright_black
    status_color_fg=cyan
    listborder_color_fg=bright_black
    list_color_unread_fg=yellow
    history_name_sent_color_fg=blue
    history_name_recv_color_fg=magenta
    history_name_recv_group_color_fg=usercolor
    history_text_quoted_color_fg=gray
    history_text_reaction_color_fg=yellow
    history_text_attachment_color_fg=cyan
    dialog_shaded_color_fg=gray
  '';

  # Picked per sender in group chats. Names too, so they follow the scheme.
  userColorConf = pkgs.writeText "nchat-usercolor.conf" (lib.concatLines [
    "red"
    "green"
    "yellow"
    "blue"
    "magenta"
    "cyan"
    "bright_red"
    "bright_green"
    "bright_yellow"
    "bright_blue"
    "bright_magenta"
    "bright_cyan"
  ]);

  # Alt-e composes in this. The built-in `base16_transparent` theme uses the
  # ANSI slots, so Helix follows the scheme here too. The real config is a
  # live out-of-store symlink that the sandbox cannot see, so this is a
  # small stand-in with soft wrap for prose.
  helixConf = pkgs.writeText "nchat-helix.toml" ''
    theme = "base16_transparent"

    [editor]
    bufferline = "never"

    [editor.soft-wrap]
    enable = true
  '';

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
        bind.ro = [
          # ncurses only knows the terminfo entries in its own store path.
          # The terminal's entry (`rio`) comes with the system profile.
          "/run/current-system/sw/share/terminfo"
          # `system()` runs the editor through `/bin/sh`, which is not there.
          ["${pkgs.bash}/bin/sh" "/bin/sh"]
          ["${colorConf}" (sloth.concat' sloth.xdgConfigHome "/nchat/color.conf")]
          ["${userColorConf}" (sloth.concat' sloth.xdgConfigHome "/nchat/usercolor.conf")]
        ];
        # Only the app closure is visible inside, so Helix and its config
        # have to be named.
        extraStorePaths = [pkgs.helix helixConf pkgs.bash];
        env = {
          TERMINFO_DIRS = "/run/current-system/sw/share/terminfo";
          EDITOR = "${pkgs.helix}/bin/hx -c ${helixConf}";
          # Helix logs to `~/.cache/helix`, which is not there.
          XDG_CACHE_HOME = "/tmp";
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
