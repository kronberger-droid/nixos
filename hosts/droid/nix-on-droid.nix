{
  pkgs,
  inputs,
  ...
}: let
  homeserver = import ../../modules/shared/homeserver.nix;
in {
  imports = [
    # Replaces upstream's installPackages activation (nix-env --install) with
    # a build-free `nix-env --set` — proot on this device cannot allocate the
    # builder pty that the on-device user-environment build needs, which
    # aborted every switch before home-manager activation. See file header.
    ./user-environment.nix

    # Pins proot-static back to unstable-2023-11-11: the 2024-05-04 build
    # upstream ships breaks ALL local derivation builds on this device with
    # the same pseudoterminal error. See file header.
    ./proot-pin.nix

    # The rust-overlay toolchain is built on the homeserver (the remote
    # builder further down in this file), so it no longer runs into proot's build env.
    ./rust.nix
  ];

  android-integration.termux-setup-storage.enable = true;

  # System-level packages. Shells, editor, git and CLI tools are managed by
  # home-manager (see ./home.nix), so only the bits that must exist outside
  # the HM profile live here.
  #
  # No bash here: user-environment.nix already puts bashInteractive in the
  # base set, and pkgs.bash is that same store path nowadays, so a second
  # entry was only a duplicate.
  environment.packages = with pkgs; [
    # coreutils comes from user-environment.nix, where uutils replaced GNU.
    # The `uu-`-prefixed build that sat here is redundant now.
    openssh
    claude-code-bin
    yazi
    # Fonts + tools needed by the home-manager font activation script
    nerd-fonts.jetbrains-mono
    findutils
    gnused
  ];

  # Backup etc files instead of failing to activate if a file already exists
  environment.etcBackupExtension = ".bak";

  environment.sessionVariables = {
    SHELL = "${pkgs.bashInteractive}/bin/bash";
    # Disable channels warning since we're using flakes
    NIX_PATH = "";
  };

  # Login shell is bash, NOT nushell directly. nushell is not a POSIX login
  # shell: recent versions hard-abort with "Nushell launched as a REPL, but
  # STDIN is not a TTY" when nix-on-droid execs them at login, which bricks the
  # app on open. Bash logs in cleanly and hands off to nushell only once there's
  # a real interactive TTY (see programs.bash.initExtra in home.nix), so nu
  # inherits the terminal and starts fine. The interactive shell is still nu.
  # bashInteractive spelled out, although pkgs.bash evaluates to the same
  # bash-interactive build on current nixpkgs (the readline-less one is
  # bashNonInteractive now). It used to be the minimal build, which as a login
  # shell gave a degraded, editing-less prompt; the explicit name keeps that
  # from coming back if the alias ever moves. It is also what nix-on-droid ships.
  user.shell = "${pkgs.bashInteractive}/bin/bash";

  # Pinned to the app's Android uid/gid (`id -u` / `id -g` on the phone).
  # nix-on-droid's default runs `id -u` in an IFD derivation, which with
  # max-jobs = 0 is built in the homeserver's sandbox and yields 1000:100.
  # /etc/passwd then lacks the real uid and ssh to the builder fails with
  # "No user exists for uid". A reinstall of the app changes the uid.
  user.uid = 10329;
  user.gid = 10329;

  # Read the changelog before changing this value
  system.stateVersion = "24.05";

  nix.extraOptions = ''
    experimental-features = nix-command flakes

    # Never build on-device: proot on this phone denies the pseudoterminal
    # Nix allocates for every local builder ("getting pseudoterminal
    # attributes: Permission denied"), so ALL builds are pushed to the
    # homeserver (aarch64 via binfmt emulation) as the `nix-remote` account,
    # a trusted Nix user with no sudo (see hosts/homeserver). max-jobs = 0
    # forces remote building even though the builder's system matches ours.
    # Requires ~/.ssh/id_ed25519 (authorized for nix-remote on the homeserver)
    # and its host key in known_hosts. Both routes to the homeserver are
    # listed — tailscale (its fd7a:: address, works from anywhere while the
    # Tailscale app is connected) first, home LAN (192.168.2.54) as fallback;
    # nix skips an unreachable builder and tries the next. Trade-off:
    # switching needs the homeserver reachable — acceptable, since local
    # builds cannot work at all. x86_64-linux is listed too, since droid's
    # nushell is cross-compiled from it (droidNushellOverlay in flake.nix).
    builders = ssh://nix-remote@[${homeserver.tailnet6}] aarch64-linux,x86_64-linux ; ssh://nix-remote@${homeserver.lan4} aarch64-linux,x86_64-linux
    builders-use-substitutes = true
    max-jobs = 0
  '';

  # Terminal colors from the shared base16 scheme, with the same slot policy
  # as theming/ansi.nix (which is a home-manager module and cannot be read
  # from here, so the mapping is restated; keep the two in step). This used
  # to be a hand-typed palette that had drifted from the scheme.
  terminal.colors = let
    s = (import ../../modules/home-manager/theming/base16-scheme.nix {}).scheme;
  in {
    background = "#${s.base00}";
    foreground = "#${s.base05}";
    cursor = "#${s.base05}";

    # Normal colors
    color0 = "#${s.base00}"; # black
    color1 = "#${s.base08}"; # red
    color2 = "#${s.base0B}"; # green
    color3 = "#${s.base0A}"; # yellow
    color4 = "#${s.base0D}"; # blue
    color5 = "#${s.base0E}"; # magenta
    color6 = "#${s.base0C}"; # cyan
    color7 = "#${s.base05}"; # white

    # Bright colors
    color8 = "#${s.base03}"; # bright black
    color9 = "#${s.base09}"; # bright red (base09; this scheme keeps it red, not orange)
    color10 = "#${s.base0B}"; # bright green
    color11 = "#${s.base0A}"; # bright yellow
    color12 = "#${s.base0D}"; # bright blue
    color13 = "#${s.base0E}"; # bright magenta
    color14 = "#${s.base0C}"; # bright cyan
    color15 = "#${s.base07}"; # bright white
  };

  # Configure home-manager
  home-manager = {
    config = ./home.nix;
    backupFileExtension = "hm-bak";
    useGlobalPkgs = true;
    extraSpecialArgs = {inherit inputs;};
  };
}
