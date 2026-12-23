{
  config,
  lib,
  host,
  ...
}: let
  syncDevices = import ../../shared/syncthing-devices.nix;
  inherit (syncDevices) devices mobileDevices;

  # Patterns come from shared/ so this and the NixOS-level module, which
  # describe the same two folders, cannot drift apart. See that file for why
  # each pattern is there, and why they are not written out as files.
  ignores = import ../../shared/syncthing-ignores.nix;

  enabled = builtins.hasAttr host devices;

  otherDevices =
    lib.filterAttrs (name: _: name != host) devices;

  allPeerDevices = otherDevices // mobileDevices;

  dusklightHosts = ["intelNuc" "P14E"];
in
  lib.mkIf enabled {
    services.syncthing = {
      enable = true;

      # A unix socket, not 127.0.0.1:8384. With no GUI password, anything
      # that can reach the GUI can drive the REST API, and loopback is open
      # to every uid on the box, the Claude Code sandbox account included.
      # That would let it share this home out to a device of its choosing.
      # The socket sits in a 700 directory in a 700 home, so only this user
      # gets to it. For the web UI, forward it:
      # `ssh -L 8384:<this path> <host>`, then http://localhost:8384.
      guiAddress = "${config.home.homeDirectory}/.local/state/syncthing/gui.sock";

      # Let Nix manage devices; allow adding folders via UI too
      overrideDevices = true;
      overrideFolders = false;

      settings = {
        devices = allPeerDevices;

        folders = {
          "documents" = {
            path = "~/Documents";
            devices = builtins.attrNames otherDevices;
            ignorePatterns = ignores.documents;
            versioning = {
              type = "staggered";
              params = {
                cleanInterval = "3600";
                maxAge = "2592000"; # 30 days
              };
            };
          };

          # Obsidian vault — synced to phone too
          "general-vault" = {
            path = config.vault.path;
            devices = builtins.attrNames otherDevices ++ builtins.attrNames mobileDevices;
            ignorePatterns = ignores.generalVault;
            # The Claude Code sandbox account writes to this folder through a
            # default ACL (system/security/agent-sandbox.nix). Every synced
            # change would otherwise end in a chmod to the remote's mode bits,
            # and chmod on a file with an ACL rewrites the mask, so a note
            # edited on the phone came back read-only to the sandbox. Mode
            # bits carry nothing worth syncing for markdown anyway.
            ignorePerms = true;
            versioning = {
              type = "staggered";
              params = {
                cleanInterval = "3600";
                maxAge = "2592000"; # 30 days
              };
            };
          };

          # The Claude Code sandbox outbox (system/security/agent-sandbox.nix):
          # drafts and handoffs, between the machines only. ignorePerms for
          # the vault's reason above. No versioning, since everything in it is
          # deleted by age and a copy kept for a month would defeat that.
          "claude-outbox" = {
            path = "~/Public/claude-outbox";
            devices = builtins.attrNames otherDevices;
            ignorePerms = true;
          };

          # Dusklight's memory card, between the hosts that import
          # system/desktop/dusklight.nix. Only the card: config.json beside it
          # holds per-machine graphics and input settings. Never run the game
          # on two hosts at once. Versions are only kept where a change
          # arrives from the other host, not where the game overwrites a save.
          "dusklight-saves" = lib.mkIf (builtins.elem host dusklightHosts) {
            path = "~/.local/share/TwilitRealm/Dusklight/EUR";
            devices = lib.remove host dusklightHosts;
            # Each save goes to a temp file that is then renamed over the card.
            ignorePatterns = ["*.tmp-*"];
            versioning = {
              type = "staggered";
              params = {
                cleanInterval = "3600";
                maxAge = "2592000"; # 30 days
              };
            };
          };
        };

        options = import ../../shared/syncthing-options.nix;
      };
    };
  }
