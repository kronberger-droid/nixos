{
  config,
  lib,
  username,
  ...
}: let
  isHomeserver = config.networking.hostName == "homeserver";
  homeserverIp = (import ../../shared/homeserver.nix).tailnet6;
in {
  imports = [./nix-caches.nix];

  # Root's ssh, i.e. the daemon's connection to the builder.
  programs.ssh = lib.mkIf (!isHomeserver) {
    knownHosts.homeserver = {
      hostNames = [homeserverIp "homeserver"];
      publicKey = (import ../../shared/host-keys.nix).homeserver;
    };
    # Last, so the Host block doesn't swallow global lines other modules append.
    # The timeout makes a build fall back to local quickly when the homeserver
    # is off.
    extraConfig = lib.mkAfter ''
      Host ${homeserverIp}
        ConnectTimeout 5
    '';
  };

  nix = {
    settings = {
      builders-use-substitutes = true;

      experimental-features = ["nix-command" "flakes"];
      # The scheduled nix.optimise job below does this instead.
      auto-optimise-store = false;
      # Mid-build GC. Much lower and a Rust or browser build runs out of space.
      min-free = 5368709120; # 5 GB
      max-free = 32212254720; # 30 GB

      max-jobs = lib.mkDefault "auto";
      cores = lib.mkDefault 0;

      # Build inputs of everything rooted survive a GC, so dev shells and
      # rebuilds work offline.
      keep-derivations = true;
      keep-outputs = true;

      sandbox = true;
      allowed-users = ["root" username];
      # Root only: a trusted user can set post-build-hook, which is passwordless
      # root.
      trusted-users = ["root"];

      # nh handles dirty tree warnings
      warn-dirty = false;

      # Silences warnings from the deploy-rs input's flake.nix. Lix does not know
      # the `extra-deprecated-features` form.
      deprecated-features = ["broken-string-escape"];
    };

    # GitHub token, against the anonymous API rate limit on flake inputs. The
    # leading `!` skips the file where it is not decrypted.
    extraOptions = ''
      !include /run/secrets/nix-github-token
    '';
    # Every workstation build offloads to the homeserver, and runs locally when
    # it is unreachable or its slots are full.
    buildMachines = lib.mkIf (!isHomeserver) [
      {
        # Root's ssh has no `homeserver` alias. Bracketed for the store URL; Nix
        # strips the brackets before ssh matches the Host block.
        hostName = "[${homeserverIp}]";
        protocol = "ssh-ng";
        # Trusted Nix user on the homeserver, no sudo.
        sshUser = "nix-remote";
        # The host's own key, authorized there from shared/host-keys.nix. Taken
        # from sshd's list since a tmpfs root keeps it under /persist.
        sshKey = (lib.findFirst (k: k.type == "ed25519") null config.services.openssh.hostKeys).path;
        # aarch64 through the homeserver's binfmt; the workstations have none.
        systems = ["x86_64-linux" "aarch64-linux"];
        # Keep equal to max-jobs in hosts/homeserver; more swaps its 15 GB RAM.
        maxJobs = 4;
        speedFactor = 1;
        supportedFeatures = ["nixos-test" "benchmark" "big-parallel" "kvm"];
      }
    ];
    distributedBuilds = !isHomeserver;
    # The homeserver's schedule; maintenance-schedule.nix replaces it on the
    # workstations.
    gc = {
      automatic = true;
      dates = lib.mkDefault "weekly";
      options = "--delete-older-than 30d";
    };
    optimise = {
      automatic = true;
      # Plus up to 30 min spread, done before flake-autoupdate at 03:30.
      dates = lib.mkDefault ["03:00"];
    };
  };

  nixpkgs.config.allowUnfree = true;
}
