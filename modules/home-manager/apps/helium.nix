{
  config,
  pkgs,
  ...
}: {
  home.packages = [pkgs.helium];

  # Widevine, so Netflix and other DRM sites play. Helium inherits
  # ungoogled-chromium's removal of the component updater that would normally
  # download the CDM, but the loader is still compiled in. On Linux that loader
  # reads this hint file at startup to find a CDM outside the install dir, so
  # pointing it at the nixpkgs blob is enough and the Helium package itself
  # stays untouched. Linux only gets Widevine L3: Netflix caps at 720p.
  xdg.configFile."net.imput.helium/WidevineCdm/latest-component-updated-widevine-cdm".text = builtins.toJSON {
    Path = "${pkgs.widevine-cdm}/share/google/chrome/WidevineCdm";
  };

  # Dark Reader in the scheme's colors. It takes no settings from policies, as
  # uBlock does in system/core/helium.nix, only through its own import: popup,
  # Settings, Advanced, Import Settings. Once per browser profile, and again
  # when a color here changes. The import leaves the site lists alone but
  # replaces `theme` whole, so the keys that are Dark Reader's defaults have to
  # be here as well.
  xdg.configFile."darkreader/base16.json".text = builtins.toJSON {
    theme = {
      mode = 1;
      brightness = 100;
      contrast = 100;
      grayscale = 0;
      sepia = 0;
      useFont = false;
      fontFamily = "Open Sans";
      textStroke = 0;
      engine = "dynamicTheme";
      stylesheet = "";
      darkSchemeBackgroundColor = "#${config.scheme.base00}";
      darkSchemeTextColor = "#${config.scheme.base05}";
      lightSchemeBackgroundColor = "#dcdad7";
      lightSchemeTextColor = "#181a1b";
      scrollbarColor = "";
      selectionColor = "auto";
      styleSystemControls = false;
      lightColorScheme = "Default";
      darkColorScheme = "Default";
      immediateModify = false;
    };
  };
}
