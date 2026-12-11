# The host's own agenix identity: a post-quantum age key (ML-KEM-768 +
# X25519), and the only one agenix decrypts with. The ssh host keys stay for
# sshd, deploy-rs and the build offload, and no secret is encrypted to them.
#
# A key derived from the ssh host key would not do: that key's public half
# is on the network, a quantum computer gets the seed from it, and with the
# seed whatever was derived. So the key is fresh, made on the host the first
# time it boots this config, the way sshd makes its host keys. Its recipient
# is then read off the host into pq-recipients.nix:
#
#   sudo rage-keygen -y <path>
#
# A new host decrypts nothing until its recipient is in
# secrets/pq-recipients.nix and the secrets are re-keyed on intelNuc.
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
    # In place of agenix's default, the ssh host keys: every secret is
    # encrypted to PQ recipients alone (age will not mix the two in a file),
    # so a host key would only ever widen who can decrypt the old copies.
    age.identityPaths = [cfg.path];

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
