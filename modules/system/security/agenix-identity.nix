# The host's own agenix identity: a post-quantum age key (ML-KEM-768 +
# X25519), apart from the ssh host keys. Those stay for sshd, deploy-rs and
# the build offload; they stop being what the secrets are encrypted to once
# secrets/secrets.nix moves to the recipients in secrets/pq-recipients.nix.
#
# A key derived from the ssh host key would not do: that key's public half
# is on the network, a quantum computer gets the seed from it, and with the
# seed whatever was derived. So the key is fresh, made on the host the first
# time it boots this config, the way sshd makes its host keys. Its recipient
# is then read off the host into pq-recipients.nix:
#
#   sudo rage-keygen -y <path>
#
# Until the secrets are re-keyed to it, the key decrypts nothing and agenix
# goes on with the ssh host keys after it in identityPaths.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.security.agenixIdentity;
in {
  options.security.agenixIdentity.path = lib.mkOption {
    type = lib.types.str;
    default = "/var/lib/agenix/identity.txt";
    description = ''
      The host's post-quantum age identity, made on first boot if missing.
      Read before any bind mount exists, so on an ephemeral root this is the
      path under /persist itself (boot/ephemeral-root.nix).
    '';
  };

  config = {
    # agenix's default, the rsa and ed25519 host keys, with the PQ key
    # first. A path that is not there yet is skipped with a warning.
    age.identityPaths =
      [cfg.path]
      ++ map (k: k.path) (
        lib.filter (k: k.type == "ed25519" || k.type == "rsa") config.services.openssh.hostKeys
      );

    systemd.services.agenix-identity = {
      description = "Generate the host's post-quantum agenix identity";
      wantedBy = ["sysinit.target"];
      before = ["agenix-install-secrets.service" "decrypt-user-password.service"];
      unitConfig = {
        DefaultDependencies = false;
        ConditionPathExists = "!${cfg.path}";
        RequiresMountsFor = dirOf cfg.path;
      };
      serviceConfig = {
        Type = "oneshot";
        UMask = "0077";
      };
      # Through a temp file, so a cut-off run leaves no half key that the
      # condition above would take for done.
      script = ''
        mkdir -p ${dirOf cfg.path}
        rm -f ${cfg.path}.tmp
        ${pkgs.rage}/bin/rage-keygen --pq -o ${cfg.path}.tmp
        mv ${cfg.path}.tmp ${cfg.path}
      '';
    };
  };
}
