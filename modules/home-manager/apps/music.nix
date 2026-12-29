{
  config,
  pkgs,
  lib,
  ...
}: let
  # Shades between two slots come from transparency.
  theme = pkgs.writeText "Base16.json" (builtins.toJSON {
    base = "dark";
    colors = with config.scheme; {
      window = "#${base00}";
      panel = "#${base00}";
      surface = "#${base02}80";
      surface_hover = "#${base02}";
      surface_active = "#${base03}a0";
      outline = "#${base02}";
      text = "#${base05}";
      secondary = "#${base04}";
      dim = "#${base04}a0";
      accent = "#${base0F}";
      accent_hover = "#${base04}";
      on_accent = "#${base00}";
      danger = "#${base08}";
      warning = "#${base0A}";
      overlay = "#${base01}";
      shadow = "#00000080";
      tint = "#${base0F}18";
    };
  });

  # Spotifast reads no symlinks from its themes folder and writes its own
  # settings while it runs, so both files are set right before it starts.
  setTheme = pkgs.writeShellScript "spotifast-set-theme" ''
    set -eu
    umask 077
    dir="${config.xdg.configHome}/spotifast"
    ${pkgs.coreutils}/bin/install -Dm644 ${theme} "$dir/themes/Base16.json"
    [ -s "$dir/settings.json" ] || echo '{}' > "$dir/settings.json"
    ${lib.getExe pkgs.jq} '.custom_theme = "Base16.json"' "$dir/settings.json" > "$dir/settings.json.new"
    ${pkgs.coreutils}/bin/mv "$dir/settings.json.new" "$dir/settings.json"
  '';

  # Closes the window on focus loss, unless `open` below marked it to stay.
  panel = pkgs.replaceVarsWith {
    src = ./spotifast-panel.nu;
    replacements = {
      inherit (pkgs) coreutils;
      nu = pkgs.nushell;
      niri = lib.getExe config.wayland.windowManager.niri.package;
    };
    isExecutable = true;
  };

  open = pkgs.writeShellScript "spotifast-open" ''
    : > "$XDG_RUNTIME_DIR/spotifast-keep"
    exec ${lib.getExe pkgs.spotifast} "$@"
  '';
in {
  home.packages = [pkgs.spotifast];

  # Shadows the package's own entry. From here the window stays open, from the
  # tray icon it is a panel that closes when it loses the focus.
  xdg.desktopEntries.spotifast = {
    name = "Spotifast";
    genericName = "Music Player";
    comment = "A native Spotify client";
    exec = "${open} %u";
    icon = "spotifast";
    terminal = false;
    startupNotify = true;
    categories = ["AudioVideo" "Audio" "Player" "Music"];
    mimeType = ["x-scheme-handler/spotify"];
    settings = {
      Keywords = "spotify;music;player;streaming;spotifast;";
      StartupWMClass = "spotifast";
    };
  };

  systemd.user.services.spotifast-panel = {
    Unit = {
      Description = "Close Spotifast's panel on focus loss";
      PartOf = ["graphical-session.target"];
      After = ["graphical-session.target"];
      ConditionEnvironment = "NIRI_SOCKET";
    };
    Service = {
      ExecStart = "${panel}";
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = ["graphical-session.target"];
  };

  # Spotifast plays through Spotify's Soloist, which it runs as a child, so
  # this host is a Connect device for as long as it runs. Hence at login and
  # in the tray, whose icon opens the window. A unit rather than Spotifast's
  # own "Start with your computer", which writes an autostart entry outside
  # this config.
  #
  # Pairing Soloist, once per host, needs mDNS on the LAN, which the firewall
  # drops even between two programs on this machine: multicast sent out of
  # wlan0 loops back in through wlan0, not lo. Open UDP 5353 for it by hand.
  systemd.user.services.spotifast = {
    Unit = {
      Description = "Spotifast";
      PartOf = ["graphical-session.target"];
      After = ["graphical-session.target"];
      ConditionEnvironment = "WAYLAND_DISPLAY";
    };
    Service = {
      # The dash: a theme that cannot be set is no reason not to start.
      ExecStartPre = "-${setTheme}";
      ExecStart = "${lib.getExe pkgs.spotifast} --start-hidden";
      Restart = "on-failure";
      # Spotifast stops Soloist itself on SIGTERM, and saves its state.
      KillMode = "mixed";
    };
    Install.WantedBy = ["graphical-session.target"];
  };
}
