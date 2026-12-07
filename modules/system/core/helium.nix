{lib, ...}: {
  # Helium — privacy-focused Chromium fork from imputnet, shipped only as an
  # x86_64 AppImage. Factored into its own overlay module so a host can get
  # `pkgs.helium` without importing all of
  # modules/system/core/packages.nix.
  #
  # ARM note: there is no aarch64 AppImage upstream, so this overlay is a no-op
  # for usefulness on aarch64. Only import + reference this on x86_64-linux
  # hosts; an aarch64 host would need Chromium instead.
  nixpkgs.overlays = [
    (_: prev: {
      helium = let
        pname = "helium";
        version = "0.22.7.1";
        src = prev.fetchurl {
          url = "https://github.com/imputnet/helium-linux/releases/download/${version}/helium-${version}-x86_64.AppImage";
          hash = "sha256-3j75w3LG5p3eQM7SW8eG/z0/HmMDjElBF4wHDYqscD8=";
        };
        # `extract`, not `extractType2`: the latter is a deprecated alias for
        # exactly this function and warns on every eval. `wrapType2` below is
        # not deprecated, only `wrapType1` is, so it stays as-is.
        appimageContents = prev.appimageTools.extract {inherit pname version src;};
      in
        prev.appimageTools.wrapType2 {
          inherit pname version src;

          # The FHS sandbox gives the app a tmpfs /etc that links only a fixed
          # set of host entries, so the policies programs.chromium writes below
          # would be invisible. The host /etc sits at /.host-etc inside.
          extraBwrapArgs = ["--symlink /.host-etc/chromium /etc/chromium"];

          extraInstallCommands = ''
            install -m 444 -D ${appimageContents}/helium.desktop \
              $out/share/applications/helium.desktop
            install -m 444 -D ${appimageContents}/helium.png \
              $out/share/icons/hicolor/512x512/apps/helium.png
            substituteInPlace $out/share/applications/helium.desktop \
              --replace-fail 'Exec=helium' 'Exec=helium --ozone-platform=wayland'
          '';

          meta = {
            description = "Privacy-focused Chromium fork from imputnet";
            homepage = "https://helium.computer";
            platforms = ["x86_64-linux"];
          };
        };
    })
  ];

  # Helium keeps unbranded Chromium's policy dir, /etc/chromium/policies, so
  # the chromium module's policy files reach it. `enable` writes only those
  # files, it does not install Chromium. Forcelisted extensions cannot be
  # removed or disabled from the browser UI.
  programs.chromium = {
    enable = true;
    extensions = [
      "nngceckbapebfimnlniiiahkandclblb" # Bitwarden
      "ekhagklcjbdpajgpjgmbionohlpdbjgc" # Zotero Connector
      "eimadpbcbfnmbkopoojfekhnkhdbieeh" # Dark Reader
    ];
    # Helium's bundled uBlock, by its component id. Its fork rewrites "My
    # filters" from this on every launch whenever they differ, so rules added
    # in the dashboard are lost: edit the .txt file instead. The filter lists
    # are left at Helium's defaults.
    extraOpts."3rdparty".extensions.blockjmkbacgjkknlgpkjjiijinjdanf.toOverwrite.filters =
      lib.splitString "\n" (builtins.readFile ./helium-ublock-filters.txt);
  };
}
