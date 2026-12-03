# `install-host`: the recovery stick's installer. The tools it calls (nix,
# nixos-install, sbctl, cryptsetup and the rest) come from the stick's PATH,
# and the partitioning tools from the disko script the host's facts name.
{
  runCommand,
  nushell,
}:
runCommand "install-host" {meta.mainProgram = "install-host";} ''
  mkdir -p $out/bin
  substitute ${./install-host.nu} $out/bin/install-host \
    --replace-fail '@nu@' '${nushell}'
  chmod +x $out/bin/install-host
''
