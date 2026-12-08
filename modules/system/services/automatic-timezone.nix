{config, ...}: {
  # Follow the timezone from the network. automatic-timezoned asks geoclue for
  # city-level accuracy only, which geoclue's IP source covers on its own.
  services.automatic-timezoned.enable = true;

  # geoclue's IP source queries once when its first client starts and does not
  # retry a failure. At boot that query can run before DNS answers, and then
  # automatic-timezoned waits for good: no /etc/localtime, so every clock reads
  # UTC. On P14E's tmpfs root the zone of the last boot is gone as well.
  #
  # Restarting the daemon makes it a fresh client, which starts the IP source
  # and sends a new query. This keeps doing that once a minute until a zone is
  # set, so it is the same on networkd and NetworkManager hosts and needs no
  # guess of when the network is ready. Later network changes geoclue already
  # follows on its own.
  systemd.services.automatic-timezoned-retry = {
    description = "Restart automatic-timezoned until it has set a timezone";
    unitConfig = {
      ConditionPathExists = "!/etc/localtime";
      StartLimitIntervalSec = 0;
    };
    serviceConfig = {
      Type = "oneshot";
      Restart = "on-failure";
      RestartSec = 60;
    };
    path = [config.systemd.package];
    script = ''
      systemctl restart automatic-timezoned.service
      sleep 20
      test -e /etc/localtime
    '';
  };
  systemd.timers.automatic-timezoned-retry = {
    wantedBy = ["timers.target"];
    timerConfig.OnBootSec = "1min";
  };

  # Keep geoclue to that IP lookup. The WiFi and 3G sources would send nearby
  # BSSIDs and cell IDs to beaconDB, a location precise to metres that a
  # timezone never needs. The IP source still queries beaconDB, which then only
  # learns the public IP every other site sees as well.
  services.geoclue2 = {
    enableWifi = false;
    enable3G = false;
  };

  # The NixOS module writes no [ip] section, and geoclue has no built-in method
  # (the `ichnaea` default lives only in the upstream example config), so the IP
  # source disables itself. The URL is set explicitly too: `ichnaea` would
  # otherwise borrow wifi.url, which the module leaves out once WiFi is off.
  environment.etc."geoclue/conf.d/90-ip.conf".text = ''
    [ip]
    enable=true
    method=ichnaea
    url=${config.services.geoclue2.geoProviderUrl}
  '';
  # The module only restarts geoclue on changes to geoclue.conf itself.
  systemd.services.geoclue.restartTriggers = [
    config.environment.etc."geoclue/conf.d/90-ip.conf".source
  ];
}
