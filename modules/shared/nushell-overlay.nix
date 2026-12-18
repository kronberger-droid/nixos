# Overlay swapping nixpkgs' nushell for a build of upstream main. nixpkgs
# tracks releases, which lag main by a lot: the Helix edit mode was usable on
# main for months before it shipped. Bumping is `nix flake update nushell`
# and nothing else. Factored out here so every host gets the same build from a
# single source of truth: mkHost hosts and the homeserver (built outside
# mkHost) import this. Droid imports it cross-compiled; see
# droidNushellOverlay in flake.nix.
#
# This is the nushell flake's own `overlays.naersk` with two arguments of its
# naersk expression (scripts/nix/naersk.nix there) overridden. Naersk
# compiles the third-party crates in a derivation of their own. A bump that
# leaves Cargo.lock alone reuses it and recompiles only nushell's workspace
# crates; one that touches the lock, which a week of upstream commits nearly
# always does, still rebuilds it. Each plugin has such a derivation of its
# own, so gstat does not wait for polars' dependencies.
#
# The expression runs no tests in the package, links libgit2 and sqlite from
# the system as nixpkgs' cargo setup hook would force, and sets
# `passthru.shellPath`, which NixOS's users.users.<n>.shell needs to accept nu
# as a login shell. The flake passes its own rev as NU_COMMIT_HASH, so
# `version` names the commit.
#
# `naersk`: nixpkgs' rustc instead of the flake's default, the toolchain of
# nushell's rust-toolchain.toml downloaded through rust-overlay. There is no
# nushell binary cache, so matching upstream's toolchain byte for byte buys
# nothing, and nixpkgs' rustc clears rust-toolchain.toml with room to spare.
# `rustPlatform` goes with it, for the bindgen hook of that toolchain.
#
# `crossEnv` is for droid. Naersk has no cross support of its own: it takes
# every tool it calls from the set it is given, thus `buildPackages` with only
# the `stdenv` and the libraries of the target, and cargo has to be told the
# target, its linker and the compiler for build scripts.
#
# The flake's overlay adds `nushellNaersk` only. It is put over nixpkgs'
# `nushell` here, and its plugins over `nushellPlugins`, thus
# `nushellPlugins.gstat` has the same source and version as the shell that
# loads it: a plugin from nixpkgs is built for the release nixpkgs carries and
# the protocol check turns it away. A package set without this overlay still
# has nixpkgs' `nushellPlugins.gstat`, so what tells the two apart is
# `nushellNaersk`, which only this overlay adds. Droid's set takes nothing but
# `nushell` from it and thus has no plugin to pick up by mistake.
inputs: final: prev: let
  upstream = inputs.nushell.overlays.naersk final prev;
  inherit (final) lib stdenv buildPackages;

  naersk = buildPackages.callPackage inputs.nushell.inputs.naersk {
    inherit stdenv;
    inherit (buildPackages) cargo rustc;
    # Where naersk finds openssl and pkg-config for openssl-sys. Spliced, so
    # that pkg-config runs here and openssl is the target's.
    pkgs = final.__splicedPackages;
  };

  crossEnv = let
    target = stdenv.hostPlatform.rust;
    buildCc = buildPackages.stdenv.cc;
  in
    lib.optionalAttrs (stdenv.buildPlatform != stdenv.hostPlatform) {
      depsBuildBuild = [buildCc];
      CARGO_BUILD_TARGET = target.rustcTarget;
      "CARGO_TARGET_${target.cargoEnvVarTarget}_LINKER" = "${stdenv.cc.targetPrefix}cc";
      HOST_CC = "${buildCc}/bin/cc";
      HOST_CXX = "${buildCc}/bin/c++";
      PKG_CONFIG_ALLOW_CROSS = 1;
    };
in {
  nushellNaersk = upstream.nushellNaersk.override {
    naersk = naersk // {buildPackage = args: naersk.buildPackage (args // crossEnv);};
    inherit (final) rustPlatform;
  };
  nushell = final.nushellNaersk;
  nushellPlugins = prev.nushellPlugins // final.nushellNaersk.plugins;
}
