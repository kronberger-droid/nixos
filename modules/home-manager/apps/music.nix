{
  pkgs,
  lib,
  ...
}: {
  home.packages = [pkgs.spotifast];

  # Spotifast plays through Spotify's Soloist, which it runs as a child, so
  # this host is a Connect device for as long as it runs. Hence at login and
  # in the tray; the bar's button shows and hides the window (ironbar's
  # spotify.nu). A unit rather than Spotifast's own "Start with your
  # computer", which writes an autostart entry outside this config.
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
      ExecStart = "${lib.getExe pkgs.spotifast} --start-hidden";
      Restart = "on-failure";
      # Spotifast stops Soloist itself on SIGTERM, and saves its state.
      KillMode = "mixed";
    };
    Install.WantedBy = ["graphical-session.target"];
  };
}
