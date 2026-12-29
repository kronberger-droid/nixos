{
  config,
  pkgs,
  lib,
  ...
}: let
  # Shades between two slots come from transparency, so a card stands out on
  # the window and on the panel alike.
  theme = pkgs.writeText "Base16.json" (builtins.toJSON {
    base = "dark";
    colors = with config.scheme; {
      window = "#${base00}";
      panel = "#${base01}";
      surface = "#${base02}80";
      surface_hover = "#${base02}";
      surface_active = "#${base03}a0";
      outline = "#${base02}";
      text = "#${base05}";
      secondary = "#${base04}";
      dim = "#${base0F}";
      # Not base0F, the accent of the bar: it marks the playing track by its
      # text color, and base0F is darker than the rows around it.
      accent = "#${base0D}";
      accent_hover = "#${base04}";
      on_accent = "#${base00}";
      danger = "#${base08}";
      warning = "#${base0A}";
      overlay = "#${base01}";
      shadow = "#00000080";
      tint = "#${base0D}18";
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
in {
  home.packages = [pkgs.spotifast];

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
