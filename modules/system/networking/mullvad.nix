{
  config,
  lib,
  pkgs,
  username,
  ...
}: let
  cfg = config.services.mullvad-wg;
  inherit (import ../../shared/mullvad.nix) relay;
  iface = "mullvad0";
  # Fwmark and routing table both, as wg-quick does. Bits 16-23 must stay
  # clear: Tailscale matches its own packets on 0x80000/0xff0000.
  table = 51820;

  # networkd reads the key only when it creates the netdev: one whose key
  # file was missing (agenix writes it from its own unit, which can lose
  # that race at boot or on a switch) is skipped for good, and one that
  # exists keeps its old key across a reload, a rotated key included. So
  # drop the link, which is down at this point anyway, reload to create it
  # afresh, and wait for it.
  #
  # DNS needs the tailnet's "Override local DNS" off. With it on, tailscale0
  # holds `~.` as well, two `~.` links are asked in parallel, and tailscaled
  # forwards its half upstream with the bypass mark, around the tunnel.
  # Rewriting tailscale0 from here does not hold: tailscaled re-applies its
  # DNS config on every major link change, this tunnel coming up included.
  # With the setting off, tailscale0 carries only the tailnet suffix, which
  # outranks `~.` for MagicDNS names. Refuse to start rather than leak.
  up = pkgs.writeShellScript "mullvad-wg-up" ''
    ${pkgs.systemd}/bin/networkctl delete ${iface} 2>/dev/null || true
    ${pkgs.systemd}/bin/networkctl reload
    for _ in $(seq 50); do
      ${pkgs.iproute2}/bin/ip link show ${iface} >/dev/null 2>&1 && break
      sleep 0.1
    done
    ${lib.optionalString config.services.tailscale.enable ''
      if ${pkgs.systemd}/bin/resolvectl domain tailscale0 2>/dev/null | grep -q '~\.'; then
        echo "tailscale0 routes all DNS (~.); turn off 'Override local DNS' in the tailnet's DNS settings" >&2
        exit 1
      fi
    ''}
    exec ${pkgs.systemd}/bin/networkctl up ${iface}
  '';
in {
  options.services.mullvad-wg = {
    enable = lib.mkEnableOption "Mullvad over plain WireGuard (networkd)";

    startOnLogin = lib.mkEnableOption "bringing the tunnel up when the graphical session starts";

    privateKeyFile = lib.mkOption {
      type = lib.types.str;
      description = "WireGuard private key registered with Mullvad, readable by systemd-network";
    };

    addresses = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      example = ["10.67.12.34/32" "fc00:bbbb:bbbb:bb01::4:c22/128"];
      description = "Tunnel addresses Mullvad assigned to this key, IPv4 and IPv6";
    };

    relay = {
      publicKey = lib.mkOption {
        type = lib.types.str;
        default = relay.publicKey;
        description = "Relay public key (shared/mullvad.nix by default)";
      };
      endpoint = lib.mkOption {
        type = lib.types.str;
        default = relay.endpoint;
        description = "Relay endpoint, an address so bringing the link up needs no DNS";
      };
    };

    # Quad9 (blocks malware, not ads), asked through the tunnel, so it sees
    # the relay's address. Mullvad's own public resolvers shut down in
    # November 2026. Not the in-tunnel filtering resolvers the config
    # generator offers: those are 100.64.0.x, Tailscale's CGNAT range, and
    # its firewall drops 100.64/10 arriving off tailscale0.
    dns = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = ["9.9.9.9#dns.quad9.net" "149.112.112.112#dns.quad9.net" "2620:fe::fe#dns.quad9.net"];
      description = "Resolvers asked through the tunnel, over DoT";
    };

    bypass = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      example = ["128.130.44.206/32"];
      description = ''
        Destinations that leave by the uplink instead of the tunnel, for
        hosts that are only reachable from the network the machine sits in
        but lie outside its own subnet. They go out unencrypted from the
        real address, on whatever network the machine is on.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.addresses != [];
        message = "services.mullvad-wg.addresses: set the tunnel addresses Mullvad assigned to this host's key";
      }
    ];

    systemd.network = {
      enable = true;

      # networkd deletes routing rules it did not write when it reloads or
      # configures a link, Tailscale's 5210-5270 among them; tailscaled puts
      # them back, but the tailnet drops out in between.
      config.networkConfig.ManageForeignRoutingPolicyRules = false;

      netdevs."50-${iface}" = {
        netdevConfig = {
          Kind = "wireguard";
          Name = iface;
          # Mullvad's figure for uplinks under 1500, not networkd's 1420.
          # WireGuard over IPv4 adds 60 bytes, and a cable uplink measured
          # 1452 to the relay, so 1420 sent every full packet out at 1480,
          # fragmented or dropped: long streams stalled, short pages loaded.
          MTUBytes = "1380";
        };
        wireguardConfig = {
          PrivateKeyFile = cfg.privateKeyFile;
          FirewallMark = table;
          RouteTable = table;
        };
        wireguardPeers = [
          {
            PublicKey = cfg.relay.publicKey;
            Endpoint = cfg.relay.endpoint;
            AllowedIPs = ["0.0.0.0/0" "::/0"];
            # Keeps the uplink's NAT mapping alive while the tunnel idles,
            # so replies to a quiet connection are not dropped until the
            # next packet out re-opens it.
            PersistentKeepalive = 25;
          }
        ];
      };

      # The wg-quick pair of rules: anything not from the tunnel itself
      # goes to its table, except routes more specific than a default in
      # main (the LAN). Both sit after Tailscale's 5210-5270, so tailnet
      # addresses and accepted subnet routes resolve in table 52 first, and
      # tailscaled's own marked packets look up main at 5210 and leave
      # outside the tunnel, which keeps direct peer connections working.
      networks."50-${iface}" = {
        matchConfig.Name = iface;
        address = cfg.addresses;
        inherit (cfg) dns;
        domains = ["~."];
        networkConfig = {
          DNSDefaultRoute = true;
          # Strict here, unlike the global opportunistic (networking.nix):
          # these servers do speak DoT, so a failure should fail, not fall
          # back to plain DNS.
          DNSOverTLS = true;
          LLMNR = false;
          MulticastDNS = false;
        };
        linkConfig = {
          ActivationPolicy = "manual";
          RequiredForOnline = "no";
        };
        # The bypass rules come first and look up main whole, default route
        # included, which the 10000 rule below leaves out.
        routingPolicyRules =
          map (to: {
            To = to;
            Table = "main";
            Priority = 9999;
          })
          cfg.bypass
          ++ [
            {
              Table = "main";
              SuppressPrefixLength = 0;
              Priority = 10000;
              Family = "both";
            }
            {
              FirewallMark = table;
              InvertRule = true;
              Table = table;
              Priority = 10001;
              Family = "both";
            }
          ];
      };
    };

    networking.networkmanager.unmanaged = [iface];

    # `sudo wg show mullvad0`: handshake age and traffic, the first thing
    # to read when the tunnel acts up.
    environment.systemPackages = [pkgs.wireguard-tools];

    # Strict reverse-path filtering looks up the relay's replies without the
    # fwmark, finds the tunnel instead of the uplink and drops them.
    # Tailscale's client mode already sets loose; this holds without it.
    networking.firewall.checkReversePath = lib.mkDefault "loose";
    # The firewall option covers its own rpfilter rule only. The kernel has
    # a filter too, which security/hardening.nix sets strict, and for that
    # one the stricter of `all` and the interface wins.
    boot.kernel.sysctl."net.ipv4.conf.all.rp_filter" = 2;

    # Down at boot, like PIA: started from the bar or by hand.
    systemd.services.mullvad-wg = {
      description = "Mullvad WireGuard tunnel";
      after = ["systemd-networkd.service" "tailscaled.service"];
      wants = ["systemd-networkd.service"];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = up;
        ExecStop = "${pkgs.systemd}/bin/networkctl down ${iface}";
      };
    };

    # On at login rather than boot: the system unit stays out of the boot
    # transaction, and the session starts it through the sudo rule below,
    # the same way the bar does. Not stopped at logout; the bar still turns
    # it off.
    systemd.user.services.mullvad-wg-login = lib.mkIf cfg.startOnLogin {
      description = "Bring up Mullvad at login";
      wantedBy = ["graphical-session.target"];
      after = ["graphical-session.target"];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "/run/wrappers/bin/sudo /run/current-system/sw/bin/systemctl start mullvad-wg.service";
      };
    };

    security.sudo-rs.extraRules = [
      {
        users = [username];
        commands = [
          {
            command = "/run/current-system/sw/bin/systemctl start mullvad-wg.service";
            options = ["NOPASSWD"];
          }
          {
            command = "/run/current-system/sw/bin/systemctl stop mullvad-wg.service";
            options = ["NOPASSWD"];
          }
          {
            command = "/run/current-system/sw/bin/systemctl restart mullvad-wg.service";
            options = ["NOPASSWD"];
          }
        ];
      }
    ];
  };
}
