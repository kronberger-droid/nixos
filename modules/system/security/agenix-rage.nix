# rage rather than age as agenix's binary, for activation, the CLI and the
# password decrypt in core/users.nix. Both speak the same format, so the
# switch moves no secret.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  # The CLI with the system's Lix instead of the CppNix it bundles, which
  # warns "unknown setting 'deprecated-features'" on every run: that key is
  # Lix's spelling (core/nix-settings.nix). And on rage, which needs one fix:
  # `edit` appends `-o <tmpfile>` to the global DEFAULT_DECRYPT once per
  # file, so `agenix -r` passes the second file two of them. Go age keeps
  # the last, rage refuses the repeat. Made local to `edit`, which `decrypt`
  # still sees through bash's dynamic scope. --replace-fail breaks the build
  # once upstream changes the line, which is the cue to drop this. agenix's
  # own CLI tests run against rage in the install check.
  agenixCli =
    (inputs.agenix.packages.${pkgs.stdenv.hostPlatform.system}.default.override {
      nix = config.nix.package;
      inherit (config.age) ageBin;
    }).overrideAttrs (old: {
      # Its installPhase runs no postInstall hook, hence appended here.
      installPhase =
        old.installPhase
        + ''
          substituteInPlace $out/bin/agenix --replace-fail \
            'DEFAULT_DECRYPT+=(-o "''${CLEARTEXT_FILE}")' \
            'local DEFAULT_DECRYPT=("''${DEFAULT_DECRYPT[@]}" -o "''${CLEARTEXT_FILE}")'
        '';
    });
in {
  age.ageBin = lib.getExe pkgs.rage;
  # rage itself too, for `rage-keygen -y` on the host identity.
  environment.systemPackages = [agenixCli pkgs.rage];
}
