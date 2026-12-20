{
  config,
  pkgs,
  lib,
  inputs,
  username,
  ...
}: let
  hostKeys = import ../../modules/shared/host-keys.nix;
  addrs = import ../../modules/shared/homeserver.nix;
  # For the two root-capable accounts below. Once a machine has an admin key,
  # its everyday key is no longer accepted here.
  rootKeys = let
    adminKeys = import ../../modules/shared/ssh-admin-keys.nix;
    userKeys = import ../../modules/shared/ssh-keys.nix;
  in
    builtins.attrValues adminKeys
    ++ builtins.attrValues (builtins.removeAttrs userKeys (builtins.attrNames adminKeys));
  # For keys that only talk to the store: a forced command and no shell, from
  # the tailnet and the LAN. The personal keys cannot have this, since
  # `flake --remote` runs `nix build` over a plain ssh session.
  storeOnly = command: key: ''restrict,from="100.64.0.0/10,fd7a:115c:a1e0::/48,${addrs.lanSubnet}",command="${config.nix.package.out}/bin/${command}" ${key}'';
  phoneKey = import ../../modules/shared/phone-key.nix;

  hasTissUrl = builtins.pathExists "${inputs.self}/secrets/tiss-calendar-url.age";
  # pimsync rejects a `shell` block written on one line.
  tissPimsyncConf = pkgs.writeText "tiss-pimsync.conf" ''
    status_path "/var/lib/tiss-calendar/status"
    storage tiss {
      type webcal
      url {
        shell cat "$CREDENTIALS_DIRECTORY/url"
      }
      collection_id tuwien
    }
    storage radicale {
      type caldav
      url http://127.0.0.1:5232/
      username kronberger
      password {
        shell cat "$CREDENTIALS_DIRECTORY/password"
      }
    }
    pair tiss {
      storage_a tiss
      storage_b radicale
      collection tuwien
      one_way
    }
  '';
in {
  imports = [
    ./hardware-configuration.nix
    ../../modules/system/boot/boot-systemd.nix
    ../../modules/system/core/nix-settings.nix
    ../../modules/system/core/activation.nix
    ../../modules/system/core/locale.nix
    ../../modules/system/core/esp-permissions.nix
    ../../modules/system/security/hardening.nix
    ../../modules/system/security/agent-sandbox.nix
    ../../modules/system/services/syncthing.nix
    ../../modules/system/services/website.nix
    ../../modules/system/services/webdav.nix
    ../../modules/system/services/matrix.nix
    ../../modules/system/services/backup.nix
    ../../modules/system/services/dns-healthcheck.nix
    ../../modules/system/services/flake-autoupdate.nix
    ../../modules/system/networking/mullvad-exit.nix
  ];

  age.secrets.cache-private-key = {
    file = "${inputs.self}/secrets/cache-private-key.age";
    path = "/run/secrets/cache-private-key";
    mode = "0400";
  };

  # The pathExists gates, here and below: a missing .age fails the activation,
  # not the eval.
  age.secrets.mullvad-wg-key = lib.mkIf (builtins.pathExists "${inputs.self}/secrets/mullvad-wg-key-homeserver.age") {
    file = "${inputs.self}/secrets/mullvad-wg-key-homeserver.age";
    path = "/run/secrets/mullvad-wg-key";
    mode = "0400";
  };

  # Root-owned: systemd passes it to the DynamicUser unit with LoadCredential.
  age.secrets.cloudflared-website = {
    file = "${inputs.self}/secrets/cloudflared-website.age";
    path = "/run/secrets/cloudflared-website";
    mode = "0400";
    owner = "root";
  };

  # One htpasswd line, `user:$2y$...`.
  age.secrets.radicale-htpasswd = {
    file = "${inputs.self}/secrets/radicale-htpasswd.age";
    path = "/run/secrets/radicale-htpasswd";
    mode = "0400";
    owner = "radicale";
  };

  # Root-only: the sandbox sees a copy under /run/claude-sandbox, and only while
  # a `claude-sandbox-open` window lasts (agent-sandbox.nix). The weekly
  # consolidation unit loads it too.
  age.secrets.claude-github-token = lib.mkIf (builtins.pathExists "${inputs.self}/secrets/claude-github-token-homeserver.age") {
    file = "${inputs.self}/secrets/claude-github-token-homeserver.age";
    path = "/run/secrets/claude-github-token";
    mode = "0400";
    owner = "root";
  };
  # The nushell org's token, for the issue sweep. Reaches the sandbox the same
  # way, but only as a file, never exported.
  age.secrets.claude-nushell-token = lib.mkIf (builtins.pathExists "${inputs.self}/secrets/claude-nushell-token-homeserver.age") {
    file = "${inputs.self}/secrets/claude-nushell-token-homeserver.age";
    path = "/run/secrets/claude-nushell-token";
    mode = "0400";
    owner = "root";
  };

  # Root-owned: systemd reads it as an EnvironmentFile.
  age.secrets.webdav-zotero = {
    file = "${inputs.self}/secrets/webdav-zotero.age";
    path = "/run/secrets/webdav-zotero";
    mode = "0400";
    owner = "root";
  };

  boot.systemd-boot-defaults.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  # Below the default 10: generations here rarely share a kernel and initrd, and
  # each distinct pair takes ~60M on the ESP.
  boot.loader.systemd-boot.configurationLimit = 5;

  # Also turns on Intel microcode updates (hardware-configuration.nix).
  hardware.enableRedistributableFirmware = true;

  # For the phone, which cannot build anything itself (proot has no build ptys),
  # and for what the workstations offload.
  boot.binfmt.emulatedSystems = ["aarch64-linux"];

  networking = {
    hostName = "homeserver";
    networkmanager.enable = false;
    useDHCP = false;
    interfaces.enp86s0.ipv4.addresses = [
      {
        address = addrs.lan4;
        prefixLength = 24;
      }
    ];
    defaultGateway = "192.168.2.1";
    # Blocky on this host. The ISP blocks outbound UDP/53 to every destination
    # (hosts/edgerouter/README.md), so a public resolver would never answer.
    nameservers = ["127.0.0.1"];

    firewall = {
      enable = true;
      allowPing = true;
      # By interface: a global list would open these on mullvad0 and the docker
      # bridges too. The services open on tailscale0 only speak plain HTTP.
      # Published docker ports bypass this list, see DOCKER-USER below.
      interfaces.enp86s0 = {
        allowedTCPPorts = [22 53];
        allowedUDPPorts = [53];
      };
      interfaces."tailscale0" = {
        allowedTCPPorts = [
          22
          53
          5001 # harmonia binary cache
          2283 # immich
          5232 # radicale
        ];
        allowedUDPPorts = [53];
      };

      # Off by default in nixpkgs.
      logRefusedConnections = true;

      # Published container ports, tailnet only. They are DNAT'd and forwarded,
      # so they never reach nixos-fw. DOCKER-USER runs ahead of docker's own
      # rules and docker never rewrites it. Matched by interface, since after
      # DNAT the port is the container's. All forwarded traffic passes here, the
      # subnet router and exit node included, not just docker's. Flushed, not
      # deleted, on stop: docker keeps its jump into the chain.
      extraCommands = ''
        ip46tables -N DOCKER-USER 2>/dev/null || true
        ip46tables -F DOCKER-USER
        ip46tables -A DOCKER-USER -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN
        ip46tables -A DOCKER-USER -i tailscale0 -j RETURN
        ip46tables -A DOCKER-USER -i docker0 -j RETURN
        ip46tables -A DOCKER-USER -i br-+ -j RETURN
        ip46tables -A DOCKER-USER -j DROP
      '';
      extraStopCommands = ''
        ip46tables -F DOCKER-USER 2>/dev/null || true
      '';
    };
  };

  # Has NOPASSWD sudo (below) for deploy-rs, so only the workstation keys get in.
  # Whatever just needs a Nix store here goes through `nix-remote`.
  users.users.${username} = {
    createHome = true;
    isNormalUser = true;
    extraGroups = ["wheel"];
    # bash, so `ssh homeserver <cmd>` gets POSIX sh. Interactive logins hop into
    # nu below.
    shell = pkgs.bash;
    openssh.authorizedKeys.keys = rootKeys;
  };
  # Login shells only, so a plain `bash` started from nu stays bash.
  programs.bash.interactiveShellInit = ''
    if shopt -q login_shell && [[ $(id -un) == ${username} || $(id -un) == droid ]]; then
      exec ${pkgs.nushell}/bin/nu --login
    fi
  '';

  # For remote builds and uploads. Unsigned uploads need a trusted Nix user, and
  # a trusted user can become root through post-build-hook, so every key here is
  # one you would give root. A normal user for the home: `flake --remote` leaves
  # its gcroots there.
  users.users.nix-remote = {
    isNormalUser = true;
    createHome = true;
    shell = pkgs.bash;
    openssh.authorizedKeys.keys =
      rootKeys
      # Host keys, since the workstations' nix-daemon connects as root, over
      # ssh-ng.
      ++ map (storeOnly "nix-daemon --stdio") [hostKeys.intelNuc hostKeys.P14E]
      # Not in the shared key set, whose keys reach the sudo account. The
      # phone's `builders` use the legacy ssh:// store.
      ++ [(storeOnly "nix-store --serve --write" phoneKey)];
  };
  # ${username} as well: deploy-rs uploads the closure unsigned as that user.
  nix.settings.trusted-users = ["nix-remote" username];

  # Container deployments. `docker` is root-equivalent through the socket.
  users.users.wiesinger = {
    isNormalUser = true;
    createHome = true;
    extraGroups = ["docker"];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDkdsU9B7+sb5ISQy9RjykK0u04VdYTFYhnSHozpBqYl dietpi"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDZDyijah9B71tRnhZtLxLFuxJ9raP3RdwMSYihxECfA dietpi"
    ];
  };

  # For the phone, whose key has no passphrase and so must not reach an account
  # with full sudo. extraRules below lists what it may run.
  users.users.droid = {
    isNormalUser = true;
    createHome = true;
    shell = pkgs.bash;
    openssh.authorizedKeys.keys = [phoneKey];
  };
  # home-manager activates as droid and needs the daemon. Allowed, not trusted:
  # no substituters or settings of its own.
  nix.settings.allowed-users = ["droid"];

  environment.systemPackages = with pkgs; [
    helix
    wget
    git
    nushell
    zellij
    docker-compose
    lm_sensors
    # No claude-code-bin: it would put the real binary on every account's PATH,
    # see agent-sandbox.nix.
    # What follows is for building crates on the server.
    cargo
    rustc
    gcc
    pkg-config
    openssl
  ];

  virtualisation.docker = {
    enable = true;
    autoPrune = {
      enable = true;
      dates = "weekly";
      # By creation time, not time stopped: an older container that is stopped
      # when the timer fires is still removed.
      flags = ["--filter" "until=168h"];
    };
    # Keeps the sandbox off published ports. docker-proxy would relay its
    # connections to 127.0.0.1:<port>, which leave through lo, past the
    # claude-sandbox-out REJECT on the bridges. DNAT sends them out the bridge.
    daemon.settings.userland-proxy = false;
  };

  # Adds to the list in hardening.nix, which has the rest of the sshd policy.
  # `claude` stays out: the way in is `claude-sandbox` (agent-sandbox.nix).
  services.openssh.settings.AllowUsers = ["nix-remote" "wiesinger" "droid"];

  # The sandbox account also has an admin login on the EdgeRouter, set up by hand
  # on the router.
  security.agentSandbox = {
    enable = true;
    remoteControl.enable = true;
    contextConsolidation.enable = true;
    # No compositor to show a prompt in.
    grants.frontend = "queue";
    # DOCKER-USER above sees forwarded traffic only, so without this the sandbox
    # reaches wiesinger's containers directly. By interface, so a new compose
    # network is covered too.
    egressRules = ''
      ip46tables -A claude-sandbox-out -o docker0 -j REJECT
      ip46tables -A claude-sandbox-out -o br-+ -j REJECT
    '';
  };

  # Subnet router, so the tailnet reaches LAN devices that cannot run Tailscale:
  # the router, the AP, the printer. By hand: the route and the exit node each
  # need approving once in the admin console, and Linux peers need
  # `--accept-routes`.
  services.tailscale = {
    enable = true;

    useRoutingFeatures = "server";

    # Not extraUpFlags, which only apply when a node enrols. The exit node is
    # advertised only with Mullvad behind it, so it never hands out the home
    # address.
    extraSetFlags =
      ["--advertise-routes=${addrs.lanSubnet}"]
      # Given either way: `tailscale set` keeps the old value of a flag that is
      # left out.
      ++ ["--advertise-exit-node=${lib.boolToString config.services.mullvad-exit.enable}"];
  };

  # For the phone, which cannot run Tailscale and Mullvad side by side.
  services.mullvad-exit = lib.mkIf (config.age.secrets ? mullvad-wg-key) {
    enable = true;
    privateKeyFile = config.age.secrets.mullvad-wg-key.path;
    # What Mullvad assigned to secrets/mullvad-wg-key-homeserver.age.
    addresses = ["10.73.231.176/32" "fc00:bbbb:bbbb:bb01::a:e7af/128"];
  };

  # modules/system/core/nix-caches.nix has the port and the public half of the
  # key.
  services.harmonia.cache = {
    enable = true;
    signKeyPaths = ["/run/secrets/cache-private-key"];
    settings = {
      bind = "[::]:5001";
      # After cache.nixos.org (40). Asked first, it stalls evals when it serves a
      # narinfo but 404s the .nar.
      priority = 50;
    };
  };

  # DNS and ad blocking for the LAN. No `ports.http`: that brings up blocky's
  # REST API, whose /blocking/disable takes no authentication.
  services.blocky = {
    enable = true;
    settings = {
      ports.dns = 53;

      upstreams = {
        # IP-literal DoH only: the ISP blocks outbound UDP/53, so a hostname
        # upstream could not resolve itself. Two operators, so that one shutting
        # down does not take DNS with it. `strict` keeps the second a fallback,
        # where the default parallel_best splits the queries.
        # dns-healthcheck.nix probes the first one, so change it there too.
        #
        # Exit-node clients resolve through here as well, over the home uplink
        # and not the tunnel.
        strategy = "strict";
        groups.default = [
          "https://9.9.9.9/dns-query"
          "https://1.1.1.1/dns-query"
        ];
        # Start while the uplink is still down.
        init.strategy = "fast";
      };

      # For blocky's own lookups, the list download among them. The default is
      # the system resolver, which here is blocky itself.
      bootstrapDns = [
        {upstream = "https://9.9.9.9/dns-query";}
        {upstream = "https://1.1.1.1/dns-query";}
      ];

      # The tailnet address, since the port behind it (2283) is closed on the
      # LAN.
      customDNS.mapping = {
        "photos.home.lan" = addrs.tailnet6;
      };

      blocking = {
        # The wildcard build, since blocky reads no adblock syntax.
        denylists.ads = [
          "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/multi.txt"
        ];
        # Lists only apply to clients mapped to a group.
        clientGroupsBlock.default = ["ads"];
        loading = {
          refreshPeriod = "24h";
          # Answer before the list is in. A failed download leaves DNS unfiltered
          # rather than down.
          strategy = "fast";
        };
      };
    };
  };
  # Contacts and calendars. Plain HTTP, kept to the tailnet by the firewall rather
  # than the bind address: tiss-calendar connects over 127.0.0.1.
  services.radicale = {
    enable = true;
    settings = {
      server.hosts = ["0.0.0.0:5232" "[::]:5232"];
      auth = {
        type = "htpasswd";
        htpasswd_filename = "/run/secrets/radicale-htpasswd";
        htpasswd_encryption = "bcrypt";
      };
      storage.filesystem_folder = "/var/lib/radicale/collections";
    };
  };
  # The module sets no Restart=.
  systemd.services.radicale = {
    serviceConfig = {
      Restart = "on-failure";
      RestartSec = 5;
    };
    # Reads its htpasswd as its own user, so agenix has to hand the file over
    # first. tuwunel in services/matrix.nix says why `after` alone is not enough.
    after = ["agenix-chown.service"];
    wants = ["agenix-chown.service"];
  };

  # TISS is the source: edits to this calendar in Radicale are overwritten on
  # the next run. Switches on with the URL secret.
  age.secrets.tiss-calendar-url = lib.mkIf hasTissUrl {
    file = "${inputs.self}/secrets/tiss-calendar-url.age";
    mode = "0400";
  };
  age.secrets.radicale-password = lib.mkIf hasTissUrl {
    file = "${inputs.self}/secrets/radicale-password.age";
    mode = "0400";
  };
  systemd.services.tiss-calendar = lib.mkIf hasTissUrl {
    description = "Mirror the TISS timetable into Radicale";
    after = ["radicale.service" "network-online.target"];
    wants = ["network-online.target"];
    serviceConfig = {
      Type = "oneshot";
      DynamicUser = true;
      StateDirectory = "tiss-calendar";
      LoadCredential = [
        "url:${config.age.secrets.tiss-calendar-url.path}"
        "password:${config.age.secrets.radicale-password.path}"
      ];
      ExecStart = "${pkgs.pimsync}/bin/pimsync -c ${tissPimsyncConf} sync";
    };
  };
  systemd.timers.tiss-calendar = lib.mkIf hasTissUrl {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnCalendar = "hourly";
      Persistent = true;
    };
  };

  # Pinned to the major the data was created with. stateVersion 26.11 would pick 18,
  # whose data dir is empty, and start immich on an empty database. A major upgrade
  # is dump, bump this, restore.
  services.postgresql.package = pkgs.postgresql_17;

  services.immich = {
    enable = true;
    # Takes IPv4 too. Clients dial the tailnet IPv6 address.
    host = "::";
    machine-learning.enable = true;
  };

  # No powertop: its auto-tune turns on USB autosuspend and link power
  # management, the wrong trade for a box that is always serving.

  security.sudo-rs = {
    enable = true;
    # deploy-rs activates the profile and confirms the rollback through this.
    extraRules = [
      {
        users = [username];
        commands = [
          {
            command = "ALL";
            options = ["NOPASSWD"];
          }
        ];
      }
      # The phone opens and closes the Remote Control window. The scripts re-exec
      # themselves through sudo by this path.
      {
        users = ["droid"];
        commands =
          map (c: {
            command = "/run/current-system/sw/bin/${c}";
            options = ["NOPASSWD"];
          })
          ["claude-sandbox-open" "claude-sandbox-close"];
      }
      # And answers the sandbox's grant requests, as ${username}, whose queue it
      # is.
      {
        users = ["droid"];
        runAs = username;
        commands = [
          {
            command = "/run/current-system/sw/bin/claude-sandbox-grant";
            options = ["NOPASSWD"];
          }
        ];
      }
    ];
  };

  # Against running out of memory. buildMachines in nix-settings.nix repeats the
  # job count.
  nix.settings.max-jobs = 4;
  nix.settings.cores = 4;

  # This host does not import common.nix, so what the workstations get from
  # hardware/performance.nix and core/systemd-tweaks.nix is set here.
  services.fstrim.enable = true;
  fileSystems."/".options = ["noatime"];
  # Reports to the journal and wall only, there is no MTA.
  services.smartd.enable = true;
  # 15 GB are shared by Postgres, immich's ML worker, docker and remote builds.
  services.earlyoom = {
    enable = true;
    freeMemThreshold = 5;
    freeSwapThreshold = 5;
  };
  systemd.oomd.enable = false;
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 25;
    priority = 10;
  };
  # No ceiling by default. Capped so that a model load gets the worker restarted
  # rather than the database killed.
  systemd.services.immich-machine-learning.serviceConfig.MemoryMax = "6G";
  # Refused connections are logged, and journald's default cap is 10 % of the
  # disk the photos are on.
  services.journald.settings.Journal = {
    Storage = "persistent";
    Compress = "yes";
    SystemMaxUse = "1G";
    RuntimeMaxUse = "100M";
  };

  # On fleet-wide for the dev shells. Here it would keep the build inputs of
  # every client generation that `flake --remote` roots.
  nix.settings.keep-outputs = lib.mkForce false;

  systemd.sleep.settings.Sleep = {
    AllowSuspend = "no";
    AllowHibernation = "no";
    AllowHybridSleep = "no";
    AllowSuspendThenHibernate = "no";
  };

  system.stateVersion = "26.11";
}
