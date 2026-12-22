{
  lib,
  pkgs,
  username,
  ...
}: {
  imports = [
    ./hardware-configuration.nix
    ../common.nix
    ../../modules/system/hardware/scx-schedulers.nix
    ../../modules/profiles/vpn-workstation.nix
    ../../modules/system/hardware/droidcam.nix
    ../../modules/system/boot/disk-layout.nix
    ../../modules/system/boot/secureboot-tpm.nix
  ];

  # Filesystems, swap, the LUKS entry and boot.resumeDevice all come out of
  # this; see the module for the layout and the install commands.
  disk-layout = {
    device = "/dev/disk/by-id/nvme-CT1000P3PSSD8_24344A99EF58";
    # 16G of RAM. The image is compressed and rarely full-size, but a
    # hibernate that fails only when memory is full is the worst kind.
    swapSize = "20G";
  };

  # The rest of Steam is in home-manager/apps/steam.nix.
  home-manager.users.${username}.steamFlatpak.extraArgs = ["-cef-disable-gpu"];

  programs.gamemode = {
    enable = true;
    settings = {
      general = {
        renice = -10;
        inhibit_screensaver = 1;
        desiredgov = "performance";
        # intel_pstate runs in active mode here (the default; only the
        # laptops pass intel_pstate=active explicitly), which offers just
        # `performance` and `powersave`. `schedutil` does not exist in that
        # mode, so the restore step silently failed and the box stayed
        # pinned to `performance` after the first game.
        defaultgov = "powersave";
      };
      cpu = {
        park_cores = "no";
        pin_policy = "prefer-high-performance";
      };
      # No custom start/end scripts. The previous pair wrote 0 to
      # cpufreq/boost on game start (that disables turbo), a string into
      # rps_max_freq_mhz (an integer in MHz), and swapped the I/O scheduler to
      # a different one on exit than on entry, all through sudo from a session
      # daemon with no tty. desiredgov = performance above is the whole intent.
    };
  };

  # iHD only, as on the laptops: the i965 driver is for pre-Broadwell chips.
  hardware.graphics.extraPackages = [pkgs.intel-media-driver];

  # Limit build parallelism to keep the system responsive. 16 threads; two
  # jobs at 6 cores each leave 4 free. cores is per job, so the old 12 let
  # two builds take 24.
  nix.settings = {
    cores = 6;
    max-jobs = 2; # Max parallel derivation builds
  };

  # Always-on box, not a laptop — power the radio on boot so a trusted
  # bluetooth keyboard reconnects on its own (default is false for laptops).
  hardware.bluetooth.powerOnBoot = true;

  # Off NetworkManager: iwd does wifi, networkd ethernet. See
  # modules/system/networking/iwd.nix for the stages.
  networking.iwdSwap.stage = "standalone";

  # What Mullvad assigned to this host's key (secrets/mullvad-wg-key-intelNuc.age).
  services.mullvad-wg.addresses = ["10.65.114.54/32" "fc00:bbbb:bbbb:bb01::2:7235/128"];

  # Twilight Princess PC port; needs a dump of the disc to play. Keyboard
  # input is off until it is picked as port 1's device in the controller
  # settings: aurora starts every port with no device bound.
  # Upstream's AppImage since nixpkgs is still on 2.0.3, which crashes on
  # entering Malo Mart. Once `pkgs.dusklight` is 2.0.4 or later, go back to it.
  # The launcher entry goes through gamemoderun, so the gamemode settings
  # above apply; `dusklight` from a shell still starts it bare.
  environment.systemPackages = [
    (let
      pname = "dusklight";
      version = "2.0.4";
      src = pkgs.fetchurl {
        url = "https://github.com/TwilitRealm/dusklight/releases/download/v${version}/Dusklight-v${version}-linux-x86_64.AppImage";
        hash = "sha256-Y/Z36yUUrHdjrKHVJhin6ZHZORgfVXgcfUM92VXQbP0=";
      };
      contents = pkgs.appimageTools.extract {inherit pname version src;};
    in
      pkgs.appimageTools.wrapType2 {
        inherit pname version src;
        extraInstallCommands = ''
          entry=share/applications/dev.twilitrealm.dusk.desktop
          install -m 444 -D ${contents}/dev.twilitrealm.dusk.desktop $out/$entry
          substituteInPlace $out/$entry --replace-fail 'Exec=dusklight' \
            'Exec=${lib.getExe' pkgs.gamemode "gamemoderun"} dusklight --cvar=backend.checkForUpdates=false'
          cp -r ${contents}/usr/share/icons $out/share/icons
        '';
      })
  ];

  users.users.${username}.extraGroups = ["gamemode"];

  system.stateVersion = "26.11";
}
