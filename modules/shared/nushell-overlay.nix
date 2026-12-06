# Overlay swapping nixpkgs' nushell for a build of upstream main. nixpkgs
# tracks releases, which lag main by a lot: the Helix edit mode was usable on
# main for months before it shipped. Bumping is `nix flake update nushell`
# and nothing else. Factored out here so every host gets the same build from a
# single source of truth: mkHost hosts and the homeserver (built outside
# mkHost) import this. Droid imports it cross-compiled; see
# droidNushellOverlay in flake.nix.
#
# This is the nushell flake's own `overlays.default` with three arguments of
# its crane expression (scripts/nix/crane.nix there) overridden. Crane
# compiles the third-party crates in a derivation of their own. A bump that
# leaves Cargo.lock alone reuses it and recompiles only nushell's workspace
# crates; one that touches the lock, which a week of upstream commits nearly
# always does, still rebuilds it.
#
# The expression runs no tests in the package, links libgit2 and sqlite from
# the system as nixpkgs' cargo setup hook would force, and sets
# `passthru.shellPath`, which NixOS's users.users.<n>.shell needs to accept nu
# as a login shell. The flake passes its own rev as NU_COMMIT_HASH, so
# `version` names the commit.
#
# `craneLib`: nixpkgs' rustc instead of the flake's default, the toolchain of
# nushell's rust-toolchain.toml downloaded through rust-overlay. There is no
# nushell binary cache, so matching upstream's toolchain byte for byte buys
# nothing, and nixpkgs' rustc clears rust-toolchain.toml with room to spare.
# `bindgenHook` goes with it, since the flake passes the one of its toolchain.
#
# `sharedPluginDeps = false`: by default the plugins share one dependency
# build, which is right for building all five. Only gstat is installed here,
# and with the shared build it would wait for polars' dependencies to compile.
#
# The overlay puts the plugins into `nushellPlugins`, over nixpkgs' own, thus
# `nushellPlugins.gstat` has the same source and version as the shell that
# loads it: a plugin from nixpkgs is built for the release nixpkgs carries and
# the protocol check turns it away. A package set without this overlay still
# has nixpkgs' `nushellPlugins.gstat`, so what tells the two apart is
# `nushellCrane`, which only this overlay adds. Droid's set takes nothing but
# `nushell` from it and thus has no plugin to pick up by mistake.
inputs: final: prev: let
  upstream = inputs.nushell.overlays.default final prev;
in
  upstream
  // {
    nushellCrane = upstream.nushellCrane.override {
      craneLib = inputs.crane.mkLib final;
      inherit (final.rustPlatform) bindgenHook;
      sharedPluginDeps = false;
    };
  }
