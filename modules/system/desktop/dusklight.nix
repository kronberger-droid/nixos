# Twilight Princess PC port; needs a dump of the disc to play. Imported by the
# hosts that play it, whose saves sync through home-manager/apps/syncthing.nix.
# Keyboard input is off until it is picked as port 1's device in the controller
# settings: aurora starts every port with no device bound.
#
# Upstream's AppImage since nixpkgs is still on 2.0.3, which crashes on
# entering Malo Mart. Once `pkgs.dusklight` is 2.0.4 or later, go back to it.
# With gamemode on, the launcher entry goes through gamemoderun; `dusklight`
# from a shell still starts it bare.
{
  config,
  lib,
  pkgs,
  ...
}: let
  pname = "dusklight";
  version = "2.0.4";
  src = pkgs.fetchurl {
    url = "https://github.com/TwilitRealm/dusklight/releases/download/v${version}/Dusklight-v${version}-linux-x86_64.AppImage";
    hash = "sha256-Y/Z36yUUrHdjrKHVJhin6ZHZORgfVXgcfUM92VXQbP0=";
  };
  contents = pkgs.appimageTools.extract {inherit pname version src;};
  launcher =
    lib.optionalString config.programs.gamemode.enable
    "${lib.getExe' pkgs.gamemode "gamemoderun"} ";
in {
  environment.systemPackages = [
    (pkgs.appimageTools.wrapType2 {
      inherit pname version src;
      extraInstallCommands = ''
        entry=share/applications/dev.twilitrealm.dusk.desktop
        install -m 444 -D ${contents}/dev.twilitrealm.dusk.desktop $out/$entry
        substituteInPlace $out/$entry --replace-fail 'Exec=dusklight' \
          'Exec=${launcher}dusklight --cvar=backend.checkForUpdates=false'
        cp -r ${contents}/usr/share/icons $out/share/icons
      '';
    })
  ];
}
