{
  description = "flake for kronberger";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # zotero on the last rev with firefox-esr 153.3, where it is cached. Its
    # build script fails on 153.4 (NixOS/nixpkgs#568692), and unstable's fix
    # (#572466) builds on Firefox 140 ESR: EOL, unfree, never cached, and only
    # with permittedInsecurePackages. Drop this input and the overlay entry
    # below once unstable's zotero builds on a supported ESR.
    nixpkgs-zotero.url = "github:NixOS/nixpkgs/7a0f122f5090cf4c2ade2a13a0e229d4e19ba71f";
    # The python set for zotero-mcp (modules/system/core/packages.nix) on the
    # last rev with the `mcp` SDK 1.x. fastmcp does not support 2.x yet and is
    # marked broken in unstable. Drop this input and the overlay entry there
    # once unstable's fastmcp evaluates again.
    nixpkgs-mcp.url = "github:NixOS/nixpkgs/02c087f3fe673c9e317f206a627cb6b910336dbe";
    # The sched-ext schedulers on the last rev with scx 1.1.4: scx_bpfland 1.1.5
    # panics the kernel on 6.18 (sched-ext/scx#4027). Drop this input and the
    # override in modules/system/hardware/scx-schedulers.nix once a later
    # release fixes that.
    nixpkgs-scx.url = "github:NixOS/nixpkgs/e713fda5ec9fad59317d86214b1ee646a11896ea";
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Rio from upstream main. rust-overlay follows ours because Rio requires a
    # just-released Rust and rarely updates its own lock, on which it then fails
    # to evaluate. nixpkgs stays Rio's. `.rio-nightly` is the same source built
    # with nightly Rust, not a fresher channel.
    rio-upstream = {
      url = "github:raphamorim/rio";
      inputs.rust-overlay.follows = "rust-overlay";
    };
    # Helix from master. nixpkgs is not followed on purpose: helix.cachix.org
    # only has builds against helix's own lock. Those are x86_64 only, so droid
    # keeps nixpkgs' helix.
    helix.url = "github:helix-editor/helix";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-on-droid = {
      url = "github:nix-community/nix-on-droid";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    claude-code = {
      # The redraw glitches (anthropics/claude-code#51828) are in every
      # version, so pinning an older one does not help. claude.nix has the
      # workaround.
      url = "github:sadjow/claude-code-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The dmenu-style picker, see modules/home-manager/desktop/sieb.nix.
    sieb = {
      url = "github:kronberger-droid/sieb/main";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.rust-overlay.follows = "rust-overlay";
    };
    # Claude Code mod for math sessions, installed as `claude-math`.
    claude-mathpane = {
      url = "github:kronberger-droid/claude-mathpane";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # This and the next four: files for Claude Code skills, wired up in
    # modules/home-manager/apps/claude-settings.nix.
    mattpocock-skills = {
      url = "github:mattpocock/skills";
      flake = false;
    };
    # Ships no licence. The text is Strunk's from 1918, which is public domain.
    elements-of-style = {
      url = "github:obra/the-elements-of-style";
      flake = false;
    };
    humanizer = {
      url = "github:blader/humanizer";
      flake = false;
    };
    nushell-release-notes = {
      url = "github:cptpiepmatz/nushell-release-notes-skill";
      flake = false;
    };
    # Only the reference files of its Nushell skill are used.
    nu-scripts = {
      url = "github:nushell/nu_scripts";
      flake = false;
    };
    nix-pia-vpn = {
      url = "github:rcambrj/nix-pia-vpn";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    base16 = {
      url = "github:SenchoPens/base16.nix";
    };
    # Bubblewrap sandboxes for apps, see
    # modules/home-manager/apps/nixpak-common.nix.
    nixpak = {
      url = "github:nixpak/nixpak";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # `latest` tracks the newest release tag rather than main.
    nix-flatpak.url = "github:gmodena/nix-flatpak/?ref=latest";
    # Upstream main, not niri-flake: its separate build recipe drifts from niri
    # and nixpkgs.
    niri = {
      url = "github:niri-wm/niri";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # What nixpkgs' `services.oo7` still lacks;
    # modules/system/desktop/keyring.nix documents the split. Retire once
    # nixpkgs has an SSH agent for oo7. Watch:
    #   - https://github.com/linux-credentials/oo7/releases
    #   - https://github.com/NixOS/nixpkgs/commits/master/nixos/modules/services/desktops/oo7.nix
    oo7-nixos = {
      url = "github:kronberger-droid/oo7-nixos";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    lanzaboote = {
      url = "github:nix-community/lanzaboote";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.rust-overlay.follows = "rust-overlay";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    impermanence = {
      url = "github:nix-community/impermanence";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };
    deploy-rs = {
      url = "github:serokell/deploy-rs";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # nushell from the nightly release archives, since nixpkgs only carries
    # releases. Nothing is compiled, the binaries are patched against our
    # nixpkgs. Only the newest ten nightlies are kept, so a lock older than
    # that builds only where the store or harmonia still has it. To run a
    # branch, use the source flake (github:nushell/nushell), whose overlay is
    # in the history of modules/shared/nushell-overlay.nix.
    nushell = {
      url = "github:nushell/nightly/nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Personal site. docs/homeserver.md says how to publish a change.
    website = {
      url = "github:kronberger-droid/website";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = inputs @ {
    self,
    nixpkgs,
    home-manager,
    agenix,
    ...
  }: let
    # Instead of the lix-module flake input. That one also brings an overlay for
    # tools such as `devenv`, `nixd` and `nix-du`, none of which are used here.
    lixModule = {pkgs, ...}: {
      nix.package = pkgs.lix;
    };

    # For every host with a user on it, droid included.
    baseOverlays = system: [
      # `pkgs.rust-bin`, for modules/home-manager/editors/dev-tools.nix.
      inputs.rust-overlay.overlays.default
      (final: _: {
        claude-code-bin = inputs.claude-code.packages.${system}.claude-code;
        flake-versions = final.callPackage ./pkgs/flake-versions {};
      })
    ];

    # Not for droid, which gets its nushell through droidNushellOverlay.
    commonOverlays = system:
      baseOverlays system
      ++ [
        # `nushell` and its in-tree `nushellPlugins`.
        inputs.nushell.overlays.default
        (import ./modules/shared/backports-overlay.nix)
      ];

    # For every nixosSystem host with a user on it. Droid has its own builder.
    commonModules = system: [
      home-manager.nixosModules.home-manager
      {
        home-manager.sharedModules = [
          inputs.base16.homeManagerModule
          # Inert unless the host enables services.flatpak.
          inputs.nix-flatpak.homeManagerModules.nix-flatpak
        ];
      }
      agenix.nixosModules.default
      ./modules/system/security/agenix-rage.nix
      ./modules/system/security/agenix-identity.nix
      lixModule
      {
        # The source this generation was built from, uncommitted changes
        # included.
        environment.etc."nixos-source".source = self;
        # For `nixos-version --configuration-revision`.
        system.configurationRevision = self.rev or self.dirtyRev or null;
      }
    ];

    mkHost = {
      hostname,
      system,
      isNotebook,
      # Not the same as `isNotebook`: a touchscreen clamshell has none. Gates
      # rot8.
      hasAccelerometer ? false,
      username ? "kronberger",
      extraModules ? [],
      userModule ? ./modules/home-manager/users/kronberger.nix,
    }:
      nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = {
          host = hostname;
          inherit isNotebook hasAccelerometer inputs username;
        };
        modules =
          [
            ./hosts/${hostname}/configuration.nix
            {
              nixpkgs.overlays =
                [
                  inputs.niri.overlays.default
                ]
                ++ commonOverlays system
                ++ [
                  (_: _: {
                    # Unmodified, so helix.cachix.org hits.
                    helix = inputs.helix.packages.${system}.default;
                    # Rio's tests assume a real host and fail in the build
                    # sandbox. Overriding changes the hash, so no cache has this
                    # build.
                    #
                    # dontCargoUseSystemLibs: nixpkgs' cargo hook otherwise asks
                    # for the system oniguruma, which Rio's pkgRio.nix does not
                    # list. Drop it once it does.
                    rio =
                      inputs.rio-upstream.packages.${system}.default.overrideAttrs
                      (_: {
                        doCheck = false;
                        dontCargoUseSystemLibs = true;
                      });
                    # See the nixpkgs-zotero input.
                    zotero = (import inputs.nixpkgs-zotero {inherit system;}).zotero;
                  })
                ];
            }
            userModule
            inputs.oo7-nixos.nixosModules.default
          ]
          ++ commonModules system
          ++ extraModules;
      };

    x86System = "x86_64-linux";

    # deploy-rs's own overlay compiles it from the input, which no cache has.
    # Keep the overlay's lib and take the package from nixpkgs.
    deployLib =
      (import nixpkgs {
        system = x86System;
        overlays = [
          inputs.deploy-rs.overlays.default
          (_: prev: {
            deploy-rs = {
              inherit (nixpkgs.legacyPackages.${x86System}) deploy-rs;
              inherit (prev.deploy-rs) lib;
            };
          })
        ];
      }).deploy-rs.lib;

    # For switching one workstation from another. sudo asks for a password
    # there, unlike on the homeserver.
    workstationNode = host: {
      hostname = host;
      sshUser = "kronberger";
      user = "root";
      interactiveSudo = true;
      magicRollback = true;
      autoRollback = true;
      confirmTimeout = 60;
      activationTimeout = 240;
      profiles.system.path =
        deployLib.activate.nixos
        self.nixosConfigurations.${host};
    };
    armSystem = "aarch64-linux";

    # Only the shell: droid runs no plugins, and its prompt is starship (see
    # `hasGstat` in modules/home-manager/shell/nushell.nix).
    droidNushellOverlay = final: prev: {
      inherit (inputs.nushell.overlays.default final prev) nushell;
    };
  in {
    nixosConfigurations = {
      intelNuc = mkHost {
        hostname = "intelNuc";
        system = x86System;
        isNotebook = false;
      };

      spectre = mkHost {
        hostname = "spectre";
        system = x86System;
        isNotebook = true;
        # The only convertible.
        hasAccelerometer = true;
      };

      # Intel NUC P14E Laptop Element.
      P14E = mkHost {
        hostname = "P14E";
        system = x86System;
        isNotebook = true;
      };

      homeserver = nixpkgs.lib.nixosSystem {
        system = x86System;
        specialArgs = {
          host = "homeserver";
          username = "kronberger";
          inherit inputs;
        };
        # Not mkHost: no niri, no desktop overlays, a user module of its own.
        modules =
          [
            ./hosts/homeserver/configuration.nix
            {nixpkgs.overlays = commonOverlays x86System;}
            ./modules/home-manager/users/kronberger-server.nix
          ]
          ++ commonModules x86System;
      };
    };

    nixOnDroidConfigurations.droid = inputs.nix-on-droid.lib.nixOnDroidConfiguration {
      pkgs = import nixpkgs {
        system = armSystem;
        config.allowUnfree = true;
        overlays =
          [inputs.nix-on-droid.overlays.default]
          ++ baseOverlays armSystem
          ++ [droidNushellOverlay];
      };
      modules = [./hosts/droid/nix-on-droid.nix];
      extraSpecialArgs = {inherit inputs;};
      home-manager-path = home-manager.outPath;
    };

    deploy.nodes.homeserver = {
      # A deploy that disturbs Tailscale on the target loses its confirmation
      # channel and rolls back. docs/workflow.md has the way around it.
      hostname = "homeserver";
      sshUser = "kronberger";
      user = "root";
      magicRollback = true;
      autoRollback = true;
      # Above the default 30, so sshd and the firewall can settle after a switch
      # that changes both.
      confirmTimeout = 60;
      activationTimeout = 240;
      profiles.system.path =
        deployLib.activate.nixos
        self.nixosConfigurations.homeserver;
    };
    deploy.nodes.intelNuc = workstationNode "intelNuc";
    deploy.nodes.P14E = workstationNode "P14E";

    checks = nixpkgs.lib.genAttrs [x86System] (
      system: let
        pkgs = nixpkgs.legacyPackages.${system};
        lib = nixpkgs.lib;
        hosts =
          lib.filterAttrs
          (_: c: c.pkgs.stdenv.hostPlatform.system == system)
          self.nixosConfigurations;
      in
        # The homeserver's node only: deployChecks builds the whole system of
        # every node it is given.
        inputs.deploy-rs.lib.${system}.deployChecks (self.deploy
          // {nodes = {inherit (self.deploy.nodes) homeserver;};})
        # Evaluates each host without building it, since the drv path is written
        # out with its context dropped.
        // lib.mapAttrs' (name: c:
          lib.nameValuePair "eval-${name}" (pkgs.writeText "eval-${name}"
            (builtins.unsafeDiscardStringContext c.config.system.build.toplevel.drvPath)))
        hosts
        // {
          flake-autoupdate = import ./tests/flake-autoupdate.nix {
            inherit pkgs inputs;
            overlays = commonOverlays system;
          };
          sandbox-grants = import ./tests/sandbox-grants.nix {inherit pkgs;};
          format = pkgs.runCommand "alejandra-check" {} ''
            ${pkgs.alejandra}/bin/alejandra --check --quiet ${self} && touch $out
          '';
          # The scripts are templates, so every `@name@` becomes a dummy path.
          # `source` and `use` resolve at parse time: `source ~/...` targets get
          # empty stubs, and `@barLib@` a substituted copy of the real lib.nu.
          # The nushell is a host's, since nixpkgs' release lags the one that
          # runs these.
          nu-parse =
            pkgs.runCommand "nu-parse-check" {
              nativeBuildInputs = [(lib.head (lib.attrValues hosts)).pkgs.nushell];
            } ''
              export HOME=$TMPDIR
              for p in $(grep -rhoE '^\s*source ~/[^ ]+' ${self} --include='*.nu' | sed 's/.*source ~\///'); do
                mkdir -p "$HOME/$(dirname "$p")" && touch "$HOME/$p"
              done
              sed 's/@[A-Za-z_]*@/\/placeholder/g' \
                ${self}/modules/home-manager/desktop/ironbar/nu/lib.nu > "$TMPDIR/bar-lib.nu"
              fail=0
              for f in $(cd ${self} && find . -name '*.nu'); do
                sed -e "s|@barLib@|$TMPDIR/bar-lib.nu|g" -e 's/@[A-Za-z_]*@/\/placeholder/g' \
                  "${self}/$f" > "$TMPDIR/check.nu"
                if ! nu --no-config-file -c "if not (nu-check '$TMPDIR/check.nu') { exit 1 }"; then
                  echo "nu-check: $f does not parse" >&2
                  fail=1
                fi
              done
              [ $fail -eq 0 ] && touch $out
            '';
        }
    );

    # `default` is for work on this repo. `agent` is the
    # environment unattended agents run in, for trying a prompt by hand:
    # `nix develop .#agent --ignore-environment`.
    devShells = nixpkgs.lib.genAttrs [x86System] (system: let
      pkgs = import nixpkgs {
        inherit system;
        overlays = commonOverlays system;
        config.allowUnfree = true;
      };
      # From plain nixpkgs, thus always cached, and the system's own store
      # paths where a host has them. Not nushell: ours is in no cache, and the
      # hook does without it.
      tools = with nixpkgs.legacyPackages.${system}; [alejandra nil deploy-rs];
    in {
      # The tools go last on PATH and mkShell's own GNU ones not at all, so
      # that everything the system has comes from the system. `nix_saved_PATH`
      # is what `nix develop` and nix-direnv keep the caller's PATH in.
      default = pkgs.mkShellNoCC {
        shellHook = ''
          export PATH="''${nix_saved_PATH:-$PATH}:${nixpkgs.lib.makeBinPath tools}"
          if [ -e .githooks/pre-commit ] && ! git config core.hooksPath >/dev/null; then
            git config core.hooksPath .githooks
          fi
        '';
      };
      agent = pkgs.mkShellNoCC {
        packages = import ./modules/shared/agent-tools.nix pkgs;
      };
    });

    # Run as `nix fmt -- .`: Lix passes no path on, and alejandra without one
    # reads stdin. Both systems, so it works from the phone too.
    formatter = nixpkgs.lib.genAttrs [x86System armSystem] (
      system: nixpkgs.legacyPackages.${system}.alejandra
    );

    templates = {
      rust-simple = {
        path = ./templates/rust-simple;
        description = "Minimal Rust dev shell with rustup";
      };

      rust-cli = {
        path = ./templates/rust-cli;
        description = "Rust CLI project with rust-overlay and dev tools";
      };

      rust-gui = {
        path = ./templates/rust-gui;
        description = "Rust GUI project with Wayland/X11/OpenGL deps";
      };

      rust-package = {
        path = ./templates/rust-package;
        description = "Rust project with rustPlatform packaging and a dev shell";
      };

      c-cpp = {
        path = ./templates/c-cpp;
        description = "C/C++ dev shell with gcc, clangd, and analysis tools";
      };

      python = {
        path = ./templates/python;
        description = "Python dev shell with venv and Jupyter support";
      };

      typst = {
        path = ./templates/typst;
        description = "Typst document dev shell";
      };
    };

    templates.default = self.templates.rust-cli;

    # install-test runs `install-host` in a VM. Not a check, since it builds and
    # boots a whole system. Run it before an install
    # (hosts/recovery/INSTALL.md).
    packages.${x86System} = {
      recovery = self.nixosConfigurations.recovery.config.system.build.isoImage;
      install-test = import ./tests/install-host.nix {
        inherit inputs;
        pkgs = nixpkgs.legacyPackages.${x86System};
      };
    };

    nixosConfigurations.recovery = nixpkgs.lib.nixosSystem {
      system = x86System;
      specialArgs = {inherit inputs;};
      modules = [
        ./hosts/recovery/configuration.nix
        lixModule
      ];
    };
  };
}
