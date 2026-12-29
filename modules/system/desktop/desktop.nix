{
  config,
  lib,
  pkgs,
  ...
}: {
  xdg.portal = {
    enable = true;
    extraPortals = [
      pkgs.xdg-desktop-portal-gtk
      pkgs.xdg-desktop-portal-gnome
    ];
    config = {
      # Forced: nixpkgs' `programs.niri` writes its own `niri` entry (gnome
      # first, Secret on gnome-keyring), and this one replaces it whole.
      niri = lib.mkForce {
        default = ["gtk"];
        "org.freedesktop.impl.portal.FileChooser" = ["gtk"];
        # gnome backend implements niri's per-window screencast picker;
        # gtk has no ScreenCast impl, so window sharing (Helium/Teams) needs this.
        "org.freedesktop.impl.portal.ScreenCast" = ["gnome"];
        "org.freedesktop.impl.portal.Screenshot" = ["gnome"];
        # This file replaces the niri-portals.conf niri ships, so its Secret
        # line has to be restated. Without it oo7-portal runs but is never
        # routed to (its .portal says UseIn=gnome, ignored once a conf exists).
        "org.freedesktop.impl.portal.Secret" = ["oo7-portal"];
      };
    };
  };

  # nixpkgs wraps every Electron/Chromium app so that this variable, and only
  # this variable, adds the ozone Wayland flags. Without it they all default to
  # X11 and run through xwayland-satellite. Set at the system level so it lands
  # in the PAM environment, which greetd's niri-session inherits.
  environment.sessionVariables.NIXOS_OZONE_WL = "1";

  # veila (modules/home-manager/desktop/veila.nix) authenticates against a
  # service named after itself and falls back to system-auth, which NixOS does
  # not have, so without this entry no password would ever unlock it.
  security.pam.services.veila = {};

  programs = {
    # nixpkgs' module: the session, niri's user units, polkit and portals.
    # `pkgs.niri` is a build of upstream main (see the niri input in flake.nix).
    niri = {
      enable = true;
      package = pkgs.niri;
      # Only registers Nautilus as the gnome portal's file chooser. The
      # chooser here is gtk's (portal config above), so it would only add
      # Nautilus to the closure.
      useNautilus = false;
    };
    xwayland.enable = true;
    dconf.enable = true;
    seahorse.enable = true;
  };

  # Nothing here relies on XDG autostart: what should run at login is a user
  # unit or niri's `spawn-at-startup`. An entry a package drops in would
  # otherwise start behind its back, and some packages ship one for a program
  # their module already runs as a unit: geoclue's demo agent ran twice beside
  # geoclue-agent.service, and xdg-user-dirs repeated what home-manager's
  # activation already did.
  #
  # Turning off runXdgAutostartIfNone alone did not stop that, since it only
  # drops nixpkgs' own pull on the target and niri.service carries
  # `Wants=xdg-desktop-autostart.target` itself. Masking the target holds
  # whoever wants it.
  services.xserver.desktopManager.runXdgAutostartIfNone = false;
  systemd.user.units."xdg-desktop-autostart.target".enable = false;

  # niri ships no polkit authentication agent and nixpkgs' module starts
  # none, so without this no password prompt ever appears. soteria rather
  # than polkit-kde-agent: the same dialog on GTK 4, which ironbar and loupe
  # already keep in the closure, instead of KDE Frameworks and breeze-icons.
  systemd.user.services.polkit-soteria = {
    description = "PolicyKit authentication agent";
    wantedBy = ["niri.service"];
    after = ["graphical-session.target"];
    partOf = ["graphical-session.target"];
    serviceConfig = {
      Type = "simple";
      ExecStart = "${pkgs.soteria}/bin/soteria";
      Restart = "on-failure";
      RestartSec = 1;
      TimeoutStopSec = 10;
    };
  };

  hardware = {
    bluetooth = {
      enable = true;
      powerOnBoot = lib.mkDefault false;
    };
    # No 32-bit stack: Steam is the Flathub build and brings its own
    # Platform.GL32 and Compat.i386, and nothing native here is 32-bit (no
    # wine, no lutris). enable32Bit was a second mesa and llvm, about 1G.
    graphics.enable = true;
  };

  services = {
    # Avahi (mDNS/DNS-SD) disabled — not used for printers/casting on this network
    avahi.enable = false;
    # speech-dispatcher defaults to enabled in nixpkgs; disable explicitly
    speechd.enable = false;
    # Nemo needs gvfs for trash://, the removable-drive sidebar (udisks2
    # volume monitor) and MTP. The module default is pkgs.gnome.gvfs, which
    # drags in gnome-online-accounts, libmsgraph and the OneDrive backend for
    # a cloud-accounts daemon that nothing here runs. The plain build keeps
    # everything Nemo uses and drops the GOA half. samba stays: vlc links it
    # too, so overriding it out of gvfs alone would cost smb:// in Nemo and
    # a local gvfs build per nixpkgs bump without freeing a byte.
    gvfs = {
      enable = true;
      package = pkgs.gvfs;
    };
    udisks2.enable = true;
    upower.enable = true;
    # For the Flathub apps in home-manager/apps/flatpak.nix.
    flatpak.enable = true;
  };

  # Steam is the Flathub build. programs.steam used to bring the udev rules
  # for controllers and the Steam Deck; the Flatpak cannot install them.
  # Hosts set their client flags through steamFlatpak.extraArgs
  # (home-manager/apps/steam.nix).
  hardware.steam-hardware.enable = true;

  systemd.services =
    {
      rfkill-unblock-bluetooth = {
        wantedBy = ["multi-user.target"];
        after = ["systemd-rfkill.service"];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${pkgs.util-linux}/bin/rfkill unblock bluetooth";
        };
      };
    }
    # Home Manager activation at boot runs before any session bus exists, so
    # dconfSettings wraps dconf in a throwaway dbus-run-session. dconf 51
    # (glib 2.90) activates gvfsd on that bus; its gvfsd-fuse mounts ~/.gvfs
    # for want of XDG_RUNTIME_DIR and segfaults when the bus goes away. The
    # core dump then holds the mount for systemd-coredump's five minutes, and
    # ironbar and rio hang on it until it is killed. Nothing in activation
    # needs gvfs, so GIO stays on the local VFS there.
    // lib.mapAttrs' (user: _:
      lib.nameValuePair "home-manager-${user}" {
        environment.GIO_USE_VFS = "local";
      })
    config.home-manager.users;
}
