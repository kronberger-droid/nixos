# `enroll-tpm`: one command for the TPM half of boot/secureboot-tpm.nix, with
# the host's LUKS partition as its default. sbctl and systemd-cryptenroll
# come from the system that module configures.
{
  runCommand,
  nushell,
  device,
}:
runCommand "enroll-tpm" {meta.mainProgram = "enroll-tpm";} ''
  mkdir -p $out/bin
  substitute ${./enroll-tpm.nu} $out/bin/enroll-tpm \
    --replace-fail '@nu@' '${nushell}' \
    --replace-fail '@device@' '${device}'
  chmod +x $out/bin/enroll-tpm
''
