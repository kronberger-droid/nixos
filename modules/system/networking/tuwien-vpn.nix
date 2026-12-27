{
  config,
  lib,
  pkgs,
  username,
  ...
}: let
  cfg = config.services.tuwien-vpn;
in {
  options.services.tuwien-vpn = {
    enable = lib.mkEnableOption "TU Wien OpenConnect VPN";

    username = lib.mkOption {
      type = lib.types.str;
      description = "TU Wien VPN username";
    };

    authGroup = lib.mkOption {
      type = lib.types.str;
      default = "1_TU_getunnelt";
      description = "TU Wien VPN auth group";
    };

    server = lib.mkOption {
      type = lib.types.str;
      default = "vpn.tuwien.ac.at";
      description = "TU Wien VPN server";
    };

    passwordFile = lib.mkOption {
      type = lib.types.path;
      description = "Path to file containing VPN password";
    };

    totpSecretFile = lib.mkOption {
      type = lib.types.path;
      description = "Path to file containing the TOTP secret (base32 encoded)";
    };
  };

  config = lib.mkIf cfg.enable {
    # Create systemd service for TU Wien VPN
    systemd.services.openconnect-tuwien = let
      # The stock vpnc-script hands tun0's servers to resolved but leaves
      # the global opportunistic DNSOverTLS (networking.nix) in force on the
      # link. TU Wien's IPv6 resolver rejects TCP 853 with admin-prohibited,
      # which resolved takes as a hard failure instead of falling back to
      # plain DNS, so every tuwien.ac.at lookup failed. DoT is turned off
      # for this link only.
      vpncScript = pkgs.writeShellScript "tuwien-vpnc-script" ''
        ${pkgs.vpnc-scripts}/bin/vpnc-script "$@"
        status=$?
        case "$reason" in
          connect | reconnect)
            ${pkgs.systemd}/bin/resolvectl dnsovertls "$TUNDEV" no
            ;;
        esac
        exit $status
      '';

      # Exit status of a refused login, which the unit does not restart on.
      loginFailed = 77;

      connectScript = pkgs.writeShellScript "tuwien-vpn-connect" ''
        # A TOTP code is good for one login. A second start inside the same
        # 30 s step would send the code the first one spent and be refused,
        # so it waits for the next step instead.
        step_file=$RUNTIME_DIRECTORY/last-totp-step
        step=$(( $(date +%s) / 30 ))
        if [ "$(cat "$step_file" 2>/dev/null)" = "$step" ]; then
          sleep $(( 30 - $(date +%s) % 30 ))
          step=$(( $(date +%s) / 30 ))
        fi
        echo "$step" > "$step_file"

        PASSWORD=$(cat "${cfg.passwordFile}")
        # `@file`, not "$(cat file)": the seed on a command line is in
        # /proc/<pid>/cmdline for every local uid to read.
        TOTP=$(${pkgs.oath-toolkit}/bin/oathtool --totp --base32 "@${cfg.totpSecretFile}")
        printf '%s\n%s\n' "$PASSWORD" "$TOTP" | \
          ${pkgs.openconnect}/bin/openconnect \
            --user=${cfg.username} \
            --authgroup=${cfg.authGroup} \
            --useragent "AnyConnect OpenConnect" \
            --no-external-auth \
            --passwd-on-stdin \
            --reconnect-timeout 30 \
            --script ${vpncScript} \
            ${cfg.server}
        status=$?

        # openconnect exits 1 for a refused login and for a lost connection
        # alike; only its output tells them apart. Not reached on a stop,
        # since the TERM that ends openconnect ends this shell too.
        journalctl --sync
        if journalctl --quiet _SYSTEMD_INVOCATION_ID="$INVOCATION_ID" | grep -q "Login failed"; then
          exit ${toString loginFailed}
        fi
        exit $status
      '';
    in {
      description = "TU Wien OpenConnect VPN";
      after = ["network-online.target"];
      wants = ["network-online.target"];

      # A switch leaves a running session alone; the new unit applies at the
      # next start. Restarted, it costs a login, a TOTP code and one of three
      # session slots, and its start can land while names do not resolve yet,
      # which fails the unit and with it the whole activation.
      restartIfChanged = false;

      serviceConfig = {
        Type = "simple";
        ExecStart = connectScript;
        # A lost connection is retried, more slowly each time. A refused
        # login is not: repeating it every few seconds only spends TOTP
        # codes and gets the account locked.
        Restart = "on-failure";
        RestartPreventExitStatus = loginFailed;
        RestartSec = "10s";
        RestartSteps = 4;
        RestartMaxDelaySec = "5min";

        # Holds the TOTP step of the last login across stops and starts.
        RuntimeDirectory = "openconnect-tuwien";
        RuntimeDirectoryPreserve = "yes";

        # Security hardening
        PrivateTmp = true;
        ProtectHome = true;

        # Network capabilities
        AmbientCapabilities = ["CAP_NET_ADMIN"];
        CapabilityBoundingSet = ["CAP_NET_ADMIN"];
      };
    };

    environment.systemPackages = [
      pkgs.openconnect
      (pkgs.writeShellScriptBin "tuwien-vpn" ''
        case "$1" in
          start)
            ${pkgs.systemd}/bin/systemctl start openconnect-tuwien.service
            ;;
          stop)
            ${pkgs.systemd}/bin/systemctl stop openconnect-tuwien.service
            ;;
          status)
            ${pkgs.systemd}/bin/systemctl is-active openconnect-tuwien.service >/dev/null 2>&1
            ;;
          *)
            echo "Usage: $0 {start|stop|status}"
            exit 1
            ;;
        esac
      '')
    ];

    # Add sudo rules for VPN control
    security.sudo-rs.extraRules = [
      {
        users = [username];
        commands = [
          {
            command = "/run/current-system/sw/bin/systemctl start openconnect-tuwien.service";
            options = ["NOPASSWD"];
          }
          {
            command = "/run/current-system/sw/bin/systemctl stop openconnect-tuwien.service";
            options = ["NOPASSWD"];
          }
          {
            command = "/run/current-system/sw/bin/systemctl restart openconnect-tuwien.service";
            options = ["NOPASSWD"];
          }
        ];
      }
    ];

    # Polkit, for the `tuwien-vpn` wrapper above: it calls systemctl
    # directly, which asks polkit. The bar goes through the sudo rules
    # instead (ironbar/nu/vpn.nu), as it does for PIA.
    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
          if ((action.id == "org.freedesktop.systemd1.manage-units" &&
               action.lookup("unit") == "openconnect-tuwien.service") &&
              subject.user == "${username}") {
              return polkit.Result.YES;
          }
      });
    '';
  };
}
