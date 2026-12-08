{
  lib,
  config,
  ...
}: {
  options.boot.systemd-boot-defaults.enable = lib.mkEnableOption "systemd-boot as the boot loader";

  # The menu settings hold for every host, whichever loader writes them:
  # lanzaboote (secureboot-tpm.nix) copies editor and timeout into loader.conf
  # and takes its generation limit from here. Only the loader itself hangs on
  # the option.
  config.boot.loader = {
    systemd-boot = {
      enable = lib.mkDefault config.boot.systemd-boot-defaults.enable;
      # With TPM auto-unlock, an editable cmdline (init=/bin/sh) is root on
      # the decrypted disk, which is the one thing Secure Boot exists to stop.
      editor = false;
      # Each generation with its own kernel and initrd is another ~60M on
      # the ESP, 1G on the disko hosts. Twenty of those do not fit, which is
      # how the homeserver's deploy died on ENOSPC; ten stay under 600M.
      configurationLimit = lib.mkDefault 10;
    };
    # The default 5s on the menu, on every boot, is four too many.
    timeout = 0;
  };
}
