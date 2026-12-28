# WebDAV server for Zotero's attachment files; item metadata still syncs through
# zotero.org, and so do group library attachments. On disk it is a flat pile of
# <ItemKey>.zip/.prop pairs.
{
  config,
  lib,
  ...
}: let
  port = 6065;

  # The parent of the collection: Zotero appends "zotero/" itself.
  dataDir = "/var/lib/webdav";
in {
  # Not nginx: its built-in dav module lacks the PROPFIND and OPTIONS that
  # Zotero's "Verify Server" needs.
  services.webdav = {
    enable = true;
    settings = {
      # Restricted at the firewall, since tailscale0 may not be up when this
      # starts. `::` takes IPv4 too.
      address = "::";
      inherit port;
      directory = dataDir;

      # Unset, this is read-only for every listed user, and Zotero reports the
      # 403 on upload as a generic sync error.
      permissions = "none";

      users = [
        {
          # Rendered into the world-readable store, so no inline values. webdav
          # resolves {env} from environmentFile at startup. Since 6.0.0 the
          # password there has to be `{bcrypt}<hash>` from `webdav bcrypt`; a
          # plain one fails the config check and the unit never starts.
          username = "{env}ZOTERO_DAV_USER";
          password = "{env}ZOTERO_DAV_PASSWORD";
          permissions = "CRUD";
        }
      ];
    };

    # Read by systemd as root, so the secret can stay root-owned.
    environmentFile = "/run/secrets/webdav-zotero";
  };

  # Z fixes ownership of files copied in as root, which the daemon could
  # otherwise read but not overwrite. Its mode stays `-`: a mode here would
  # apply to files and directories alike.
  systemd.tmpfiles.rules = [
    "d ${dataDir} 0750 webdav webdav -"
    "Z ${dataDir} - webdav webdav -"
  ];

  # The upstream module sets no sandboxing.
  systemd.services.webdav.serviceConfig = {
    ProtectSystem = "strict";
    ReadWritePaths = [dataDir];
    ProtectHome = true;
    PrivateTmp = true;
    PrivateDevices = true;
    NoNewPrivileges = true;
    CapabilityBoundingSet = "";
    RestrictAddressFamilies = ["AF_INET" "AF_INET6"];
    ProtectKernelTunables = true;
    ProtectKernelModules = true;
    ProtectControlGroups = true;
    RestrictNamespaces = true;
    LockPersonality = true;
  };

  # Tailnet only: this port is plain HTTP.
  networking.firewall.interfaces."tailscale0".allowedTCPPorts = [port];

  # HTTPS front for Zotero on Android, which refuses plain HTTP. 443 is
  # tuwunel's (services/matrix.nix). Not --set-path on 443: serve strips the
  # prefix, and the hrefs in PROPFIND replies would miss it.
  systemd.services.tailscale-serve-webdav = let
    ts = lib.getExe config.services.tailscale.package;
  in {
    description = "HTTPS front for webdav on the tailnet";
    # After the matrix unit because tailscaled refuses concurrent serve config
    # writes ("etag mismatch"), and a switch restarts both at once.
    after = ["tailscaled.service" "webdav.service" "tailscale-serve-matrix.service"];
    wants = ["tailscaled.service"];
    wantedBy = ["multi-user.target"];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStartPre = "${ts} wait --timeout=60s";
      ExecStart = "${ts} serve --bg --https=8443 http://127.0.0.1:${toString port}";
      ExecStop = "${ts} serve --https=8443 off";
      # At boot tailscaled may not be logged in within that minute.
      Restart = "on-failure";
      RestartSec = 10;
    };
  };
}
