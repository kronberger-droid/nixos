{
  config,
  pkgs,
  lib,
  isNotebook,
  host,
  ...
}: let
  modifier = "Mod";
  terminal = config.terminal.bin;
  cwd = config.terminal.cwdScript;

  # A terminal command line for `spawn-sh`, optionally with the floating
  # app-id and a command to run. A shell line, not an argv, because the
  # working directory is a `$(...)`; niri hands it to `sh -c` itself.
  termSpawn = {
    floating ? false,
    exec ? null,
    cwdArg ? false,
  }: let
    idPart =
      if floating && config.terminal.floatingAppId != null
      then "${config.terminal.appIdFlag} ${config.terminal.floatingAppId} "
      else "";
    # Quoted: the directory is whatever the focused window sits in, spaces
    # and all.
    cwdPart =
      if cwdArg
      then "${config.terminal.workingDirFlag} \"$(${cwd})\" "
      else "";
    execPart =
      if exec != null
      then "${config.terminal.execFlag} ${exec} "
      else "";
  in "${terminal} ${idPart}${cwdPart}${execPart}";

  # Spawn on current workspace using niri's one-shot spawn rules
  spawnOnWs = pkgs.writeShellScript "spawn-on-ws" ''
    WS_ID=$(niri msg -j workspaces | ${pkgs.jq}/bin/jq -r '[.[] | select(.is_focused)][0].id')
    exec niri msg action spawn --rule "open-on-workspace-id $WS_ID" -- "$@"
  '';

  # Wrap a spawn command list to pin the window to the current workspace
  wsSpawn = cmd: ["${spawnOnWs}"] ++ cmd;

  presets = [
    {proportion = 0.33333;}
    {proportion = 0.5;}
    {proportion = 0.66667;}
    {proportion = 1.0;}
  ];

  # A bind with a name in the hotkey overlay (Mod+Shift+/). Without one the
  # overlay lists a spawn bind by its command line, here a store path.
  titled = title: bind: bind // {hotkey-overlay.title = title;};

  # Was waybar/scratchpad-toggle.sh, which never existed: waybar installs its
  # helpers without an extension, so this bind has been dead. Now the bar's
  # copy (ironbar.nix).
  scratchpadToggle = "${config.xdg.configHome}/ironbar/scripts/scratchpad";
in {
  # fuzzel used to be installed here and was never bound (sieb is the
  # launcher).

  # niri sets its own XDG_CURRENT_DESKTOP for everything it spawns (see
  # `environment` below); this covers shells started outside it. Same value,
  # since a Chromium/Electron app launched from a shell otherwise misses the
  # GNOME token and falls back to the plaintext password store.
  home.sessionVariables.XDG_CURRENT_DESKTOP = config.programs.niri.settings.environment.XDG_CURRENT_DESKTOP;

  programs.niri.settings = {
    # niri's built-in integration is on by default but finds no binary
    # (path is null), so it never ran; the xwayland-satellite unit in
    # session-services.nix owns :11. Off, so that is the only route.
    xwayland-satellite.enable = false;

    environment = {
      DISPLAY = ":11";

      # niri isn't in Chromium's desktop-environment table, so Electron/Chromium
      # apps auto-detect no keyring and fall back to the plaintext "basic" store
      # (newer Element outright refuses it). Chromium scans this colon list and
      # picks the first recognised token, so appending "GNOME" steers it to the
      # gnome-libsecret backend, which talks to the running oo7 Secret Service.
      # "niri" stays first so niri-portals.conf still wins (oo7 stays the portal).
      # Set here, not in home.sessionVariables, because niri overrides that.
      XDG_CURRENT_DESKTOP = "niri:GNOME";
    };

    # Input configuration
    input = {
      keyboard = {
        xkb = {
          layout = "us";
          options = "compose:menu";
        };
      };

      touchpad = lib.mkIf isNotebook ({
          tap = true;
          natural-scroll = true;
        }
        # Spectre's touchpad feels sluggish; bump libinput accel-speed (-1.0..1.0).
        // lib.optionalAttrs (host == "spectre") {
          accel-speed = 0.3;
        });

      mouse = {
        accel-speed = 0.4;
      };

      focus-follows-mouse.enable = true;
      warp-mouse-to-focus.enable = true;

      # Mod+3 while already on workspace 3 goes back to the one before.
      workspace-auto-back-and-forth = true;
    };

    # Layout configuration
    layout = {
      gaps = 4;
      center-focused-column = "never";
      # The wallpaper sits in the backdrop, behind the workspaces (see the
      # wpaperd layer rule below). A workspace paints its own background
      # over that, opaque by default, which left a flat colour everywhere
      # but the overview.
      background-color = "transparent";

      # Windows sharing a column start out as tabs; Mod+W stacks them.
      default-column-display = "tabbed";
      # One list for Mod+R and Mod+Shift+V, ending on the whole output, so
      # cycling either way can also fill the screen.
      preset-column-widths = presets;
      preset-window-heights = presets;

      default-column-width = {
        proportion = 0.5;
      };

      focus-ring = {
        enable = false;
      };

      border = {
        enable = true;
        width = 2;
        active.color = "#${config.scheme.base0F}";
        inactive.color = "#${config.scheme.base00}";
      };

      tab-indicator = {
        position = "top";
        place-within-column = true;
      };

      # Drop shadow — mainly adds depth where floating windows
      # (scratchpad, spotify, dialogs) overlap the tiled strip.
      shadow = {
        enable = true;
      };
    };

    # Hide the cursor after a few seconds of pointer inactivity.
    # NOTE: hide-on-key-press caused issues with OnlyOffice before, so it's
    # left off here — only the inactivity timeout is enabled. Bump/remove the
    # timeout if it feels off.
    #
    # theme/size from home.pointerCursor: niri exports XCURSOR_THEME and
    # XCURSOR_SIZE to everything it spawns from these, and left at the
    # defaults ("default", 24) that overrode the 22 theming/theme.nix sets for
    # every child, xwayland apps included.
    cursor = {
      theme = config.home.pointerCursor.name;
      size = config.home.pointerCursor.size;
      hide-after-inactive-ms = 5000;
    };

    # Startup commands
    spawn-at-startup = [
      # Warm the page cache by reading Helium's binary + resources into RAM.
      # No process stays running; just primes the kernel disk cache so the
      # first real launch skips cold I/O from /nix/store. Helium is a
      # bwrap-wrapped AppImage, so the heavy files (~290MB) live in the
      # *-extracted store path, not under pkgs.helium (an 8KB wrapper) — glob
      # by the stable -extracted suffix so it survives version bumps.
      {command = ["${pkgs.bash}/bin/bash" "-c" "cat /nix/store/*-helium-*-extracted/opt/helium/{helium,*.pak,*.dat,*.so*} > /dev/null 2>&1 &"];}
    ];

    animations = {
      enable = true;
      # niri's stock springs already convey "where windows went"; globally
      # compress them for a snappier feel.
      slowdown = 0.5;
      # Windows appear/vanish instantly — no open/close animation. Other
      # animations (workspace switch, movement, resize) are unaffected.
      window-open.enable = false;
      window-close.enable = false;
    };

    prefer-no-csd = true;

    # Tapping a screen corner opens the overview — a pointer-free entry point
    # to niri's touch-friendly window management (tap to focus, drag between
    # workspaces). Touch-down at a corner counts as the pointer reaching it.
    gestures.hot-corners = {
      top-left = true;
      top-right = false;
      bottom-left = false;
      bottom-right = false;
    };

    screenshot-path = "~/Pictures/Screenshots/screenshot-%Y-%m-%d-%H-%M-%S.png";

    hotkey-overlay = {
      skip-at-startup = true;
      # Drops the rows for niri's stock binds that are not bound here.
      hide-not-bound = true;
    };

    # The Alt-Tab switcher, on niri's default binds (Mod+Tab, Mod+grave for
    # the windows of one app). Only its highlight is set, to the border's
    # colors in place of the stock greys.
    recent-windows.highlight = {
      active-color = "#${config.scheme.base0F}";
      urgent-color = "#${config.scheme.base08}";
      corner-radius = 8;
    };

    # Keybindings
    binds = {
      # The touchpad key of a laptop's function row; a desktop has no such key.
      "XF86TouchpadToggle".action.toggle-touchpad = [];

      # Applications
      "${modifier}+Return" = titled "Terminal" {action.spawn-sh = termSpawn {cwdArg = true;};};
      "${modifier}+D" = titled "Launcher" {action.spawn = config.sieb.commands.launcher;};
      "${modifier}+B" = titled "Browser" {action.spawn = wsSpawn ["${pkgs.helium}/bin/helium"];};
      # A second Ladybird start only hands its arguments to the running
      # browser, which opens a tab unless told otherwise. No wsSpawn: after
      # that handoff the window belongs to the old process, out of reach of
      # a rule bound to this spawn.
      "${modifier}+S" = titled "Ladybird" {action.spawn = ["flatpak" "run" "org.ladybird.Ladybird" "--new-window"];};
      "${modifier}+M" = titled "Claude" {
        action.spawn-sh = termSpawn {
          cwdArg = true;
          exec = "claude";
        };
      };
      "${modifier}+Shift+Return" = titled "Floating terminal" {
        action.spawn-sh = termSpawn {
          floating = true;
          cwdArg = true;
        };
      };
      # An argv now: nothing in it needs a shell.
      "${modifier}+T" = titled "System monitor" {action.spawn = [terminal config.terminal.appIdFlag "sysmonitor" config.terminal.execFlag "${pkgs.bottom}/bin/btm"];};
      "${modifier}+X" = titled "Files (yazi)" {
        action.spawn-sh = termSpawn {
          floating = true;
          exec = "${pkgs.yazi}/bin/yazi \"$(${cwd})\"";
        };
      };
      "${modifier}+N" = titled "Files (nemo)" {action.spawn-sh = "${pkgs.nemo-with-extensions}/bin/nemo \"$(${cwd})\"";};

      # Scratchpad
      "${modifier}+Minus" = titled "Scratchpad" {action.spawn = ["${scratchpadToggle}" "toggle"];};

      # Saved workspaces; see ironbar/nu/workspaces.nu
      "${modifier}+Shift+O" = titled "Open a saved workspace" {action.spawn = ["${config.xdg.configHome}/ironbar/scripts/workspaces"];};
      "${modifier}+Shift+S" = titled "Save this workspace" {action.spawn = ["${config.xdg.configHome}/ironbar/scripts/workspaces" "save"];};
      "${modifier}+Shift+C" = titled "Close this workspace" {action.spawn = ["${config.xdg.configHome}/ironbar/scripts/workspaces" "close"];};

      # Session
      "${modifier}+Shift+Q".action.close-window = [];
      "${modifier}+Shift+E" = titled "Power menu" {action.spawn = config.sieb.commands.power;};
      "${modifier}+Shift+P" = titled "Passwords" {action.spawn = config.sieb.commands.rbw;};

      "${modifier}+Shift+D" = titled "Displays" {action.spawn = config.sieb.commands.displays;};

      # Notifications
      "${modifier}+Shift+N" = titled "Dismiss notifications" {action.spawn = ["${pkgs.mako}/bin/makoctl" "dismiss" "-a"];};

      # Screenshots
      "Print".action.screenshot = [];
      "${modifier}+Shift+A".action.screenshot = [];
      "Ctrl+Print".action.screenshot-screen = [];
      "Alt+Print".action.screenshot-window = [];
      # The same two with Shift go to the clipboard only, for a shot that is
      # pasted once and never needed again. The interactive one above has
      # this built in: Ctrl+C in its UI copies without saving.
      "Ctrl+Shift+Print".action.screenshot-screen = {write-to-disk = false;};
      "Alt+Shift+Print".action.screenshot-window = {write-to-disk = false;};

      # Screencasting. Pick "niri Dynamic Cast Target" in the share dialog
      # once, then these change what that stream shows; it stays empty until
      # the first pick. Windowed fullscreen tells the app it is fullscreen
      # (a slide deck drops its chrome) while it stays an ordinary column.
      "${modifier}+Ctrl+W".action.set-dynamic-cast-window = [];
      "${modifier}+Ctrl+M".action.set-dynamic-cast-monitor = [];
      "${modifier}+Ctrl+C".action.clear-dynamic-cast-target = [];
      "${modifier}+Ctrl+Shift+F".action.toggle-windowed-fullscreen = [];

      # UI
      "${modifier}+O".action.toggle-overview = [];
      "${modifier}+Shift+Slash".action.show-hotkey-overlay = [];
      "${modifier}+Escape" = {
        allow-inhibiting = false;
        action.toggle-keyboard-shortcuts-inhibit = [];
      };

      # Focus (Mod)
      "${modifier}+H".action.focus-column-left = [];
      "${modifier}+L".action.focus-column-right = [];
      "${modifier}+J".action.focus-window-down = [];
      "${modifier}+K".action.focus-window-up = [];
      "${modifier}+Left".action.focus-column-left = [];
      "${modifier}+Right".action.focus-column-right = [];
      "${modifier}+Down".action.focus-window-down = [];
      "${modifier}+Up".action.focus-window-up = [];
      "${modifier}+Home".action.focus-column-first = [];
      "${modifier}+End".action.focus-column-last = [];

      # Move columns/windows (Mod+Shift)
      "${modifier}+Shift+H".action.move-column-left = [];
      "${modifier}+Shift+L".action.move-column-right = [];
      "${modifier}+Shift+J".action.move-window-down = [];
      "${modifier}+Shift+K".action.move-window-up = [];
      "${modifier}+Shift+Left".action.move-column-left = [];
      "${modifier}+Shift+Right".action.move-column-right = [];
      "${modifier}+Shift+Down".action.move-window-down = [];
      "${modifier}+Shift+Up".action.move-window-up = [];
      "${modifier}+Shift+Home".action.move-column-to-first = [];
      "${modifier}+Shift+End".action.move-column-to-last = [];

      # Monitor focus (Mod+Alt)
      "${modifier}+Alt+H".action.focus-monitor-left = [];
      "${modifier}+Alt+L".action.focus-monitor-right = [];
      "${modifier}+Alt+K".action.focus-monitor-up = [];
      "${modifier}+Alt+J".action.focus-monitor-down = [];
      "${modifier}+Alt+Left".action.focus-monitor-left = [];
      "${modifier}+Alt+Right".action.focus-monitor-right = [];
      "${modifier}+Alt+Up".action.focus-monitor-up = [];
      "${modifier}+Alt+Down".action.focus-monitor-down = [];

      # Move to monitor (Mod+Alt+Shift)
      "${modifier}+Alt+Shift+H".action.move-column-to-monitor-left = [];
      "${modifier}+Alt+Shift+L".action.move-column-to-monitor-right = [];
      "${modifier}+Alt+Shift+K".action.move-column-to-monitor-up = [];
      "${modifier}+Alt+Shift+J".action.move-column-to-monitor-down = [];
      "${modifier}+Alt+Shift+Left".action.move-column-to-monitor-left = [];
      "${modifier}+Alt+Shift+Right".action.move-column-to-monitor-right = [];
      "${modifier}+Alt+Shift+Up".action.move-column-to-monitor-up = [];
      "${modifier}+Alt+Shift+Down".action.move-column-to-monitor-down = [];

      # Column sizing
      "${modifier}+R".action.switch-preset-column-width = [];
      # Same story as the scratchpad bind above: the .sh path never existed.
      "${modifier}+Shift+R" = titled "Screen recording" {action.spawn = ["${config.xdg.configHome}/ironbar/scripts/screenrec" "toggle"];};
      "${modifier}+Shift+V".action.switch-preset-window-height = [];
      "${modifier}+Ctrl+R".action.reset-window-height = [];
      "${modifier}+F".action.maximize-column = [];
      "${modifier}+Shift+F".action.fullscreen-window = [];
      "${modifier}+Ctrl+F".action.expand-column-to-available-width = [];
      "${modifier}+C".action.center-column = [];
      # Column/window resizing
      "${modifier}+Ctrl+Minus".action.set-column-width = "-10%";
      "${modifier}+Ctrl+Equal".action.set-column-width = "+10%";
      "${modifier}+Ctrl+Shift+Minus".action.set-window-height = "-10%";
      "${modifier}+Ctrl+Shift+Equal".action.set-window-height = "+10%";

      # Column stacking
      "${modifier}+BracketLeft".action.consume-or-expel-window-left = [];
      "${modifier}+BracketRight".action.consume-or-expel-window-right = [];
      "${modifier}+Comma".action.consume-window-into-column = [];
      "${modifier}+Period".action.expel-window-from-column = [];

      # Tabs
      "${modifier}+W".action.toggle-column-tabbed-display = [];

      # Floating
      "${modifier}+Space".action.switch-focus-between-floating-and-tiling = [];
      "${modifier}+Shift+Space".action.toggle-window-floating = [];

      # Workspaces (focus)
      "${modifier}+1".action.focus-workspace = 1;
      "${modifier}+2".action.focus-workspace = 2;
      "${modifier}+3".action.focus-workspace = 3;
      "${modifier}+4".action.focus-workspace = 4;
      "${modifier}+5".action.focus-workspace = 5;
      "${modifier}+6".action.focus-workspace = 6;
      "${modifier}+7".action.focus-workspace = 7;
      "${modifier}+8".action.focus-workspace = 8;
      "${modifier}+9".action.focus-workspace = 9;

      # Workspaces (move column to)
      "${modifier}+Shift+1".action.move-column-to-workspace = 1;
      "${modifier}+Shift+2".action.move-column-to-workspace = 2;
      "${modifier}+Shift+3".action.move-column-to-workspace = 3;
      "${modifier}+Shift+4".action.move-column-to-workspace = 4;
      "${modifier}+Shift+5".action.move-column-to-workspace = 5;
      "${modifier}+Shift+6".action.move-column-to-workspace = 6;
      "${modifier}+Shift+7".action.move-column-to-workspace = 7;
      "${modifier}+Shift+8".action.move-column-to-workspace = 8;
      "${modifier}+Shift+9".action.move-column-to-workspace = 9;

      # Workspace cycling
      "${modifier}+Page_Down".action.focus-workspace-down = [];
      "${modifier}+Page_Up".action.focus-workspace-up = [];
      "${modifier}+U".action.focus-workspace-down = [];
      "${modifier}+I".action.focus-workspace-up = [];
      "${modifier}+Shift+Page_Down".action.move-column-to-workspace-down = [];
      "${modifier}+Shift+Page_Up".action.move-column-to-workspace-up = [];
      "${modifier}+Shift+U".action.move-column-to-workspace-down = [];
      "${modifier}+Shift+I".action.move-column-to-workspace-up = [];

      # Workspace reordering
      "${modifier}+Ctrl+Page_Down".action.move-workspace-down = [];
      "${modifier}+Ctrl+Page_Up".action.move-workspace-up = [];
      "${modifier}+Ctrl+U".action.move-workspace-down = [];
      "${modifier}+Ctrl+I".action.move-workspace-up = [];

      # Mouse wheel (workspace)
      "${modifier}+WheelScrollDown" = {
        cooldown-ms = 150;
        action.focus-workspace-down = [];
      };
      "${modifier}+WheelScrollUp" = {
        cooldown-ms = 150;
        action.focus-workspace-up = [];
      };
      "${modifier}+Shift+WheelScrollDown" = {
        cooldown-ms = 150;
        action.move-column-to-workspace-down = [];
      };
      "${modifier}+Shift+WheelScrollUp" = {
        cooldown-ms = 150;
        action.move-column-to-workspace-up = [];
      };

      # Mouse wheel (columns)
      "${modifier}+WheelScrollRight" = {
        cooldown-ms = 150;
        action.focus-column-right = [];
      };
      "${modifier}+WheelScrollLeft" = {
        cooldown-ms = 150;
        action.focus-column-left = [];
      };
      "${modifier}+Shift+WheelScrollRight".action.move-column-right = [];
      "${modifier}+Shift+WheelScrollLeft".action.move-column-left = [];
      "${modifier}+Ctrl+WheelScrollDown".action.focus-column-right = [];
      "${modifier}+Ctrl+WheelScrollUp".action.focus-column-left = [];
      "${modifier}+Ctrl+Shift+WheelScrollDown".action.move-column-right = [];
      "${modifier}+Ctrl+Shift+WheelScrollUp".action.move-column-left = [];

      # The side buttons walk the columns too: few mice have a wheel that
      # tilts for the two binds above.
      "${modifier}+MouseBack".action.focus-column-left = [];
      "${modifier}+MouseForward".action.focus-column-right = [];

      # Window-in-column (e.g. tabs), same combo on wheel and touchpad
      "${modifier}+Alt+WheelScrollDown" = {
        cooldown-ms = 150;
        action.focus-window-down = [];
      };
      "${modifier}+Alt+WheelScrollUp" = {
        cooldown-ms = 150;
        action.focus-window-up = [];
      };
      "${modifier}+Alt+TouchpadScrollDown" = {
        cooldown-ms = 150;
        action.focus-window-down = [];
      };
      "${modifier}+Alt+TouchpadScrollUp" = {
        cooldown-ms = 150;
        action.focus-window-up = [];
      };

      # Volume and brightness
      "XF86AudioRaiseVolume" = {
        hotkey-overlay.hidden = true;
        allow-when-locked = true;
        action.spawn = ["${pkgs.wireplumber}/bin/wpctl" "set-volume" "@DEFAULT_AUDIO_SINK@" "0.1+" "-l" "1.0"];
      };
      "XF86AudioLowerVolume" = {
        hotkey-overlay.hidden = true;
        allow-when-locked = true;
        action.spawn = ["${pkgs.wireplumber}/bin/wpctl" "set-volume" "@DEFAULT_AUDIO_SINK@" "0.1-"];
      };
      "XF86AudioMute" = {
        hotkey-overlay.hidden = true;
        allow-when-locked = true;
        action.spawn = ["${pkgs.wireplumber}/bin/wpctl" "set-mute" "@DEFAULT_AUDIO_SINK@" "toggle"];
      };
      "XF86AudioMicMute" = {
        hotkey-overlay.hidden = true;
        allow-when-locked = true;
        action.spawn = ["${pkgs.wireplumber}/bin/wpctl" "set-mute" "@DEFAULT_AUDIO_SOURCE@" "toggle"];
      };
      "XF86MonBrightnessUp" = {
        hotkey-overlay.hidden = true;
        allow-when-locked = true;
        action.spawn = ["${pkgs.brightnessctl}/bin/brightnessctl" "--class=backlight" "set" "+10%"];
      };
      "XF86MonBrightnessDown" = {
        hotkey-overlay.hidden = true;
        allow-when-locked = true;
        action.spawn = ["${pkgs.brightnessctl}/bin/brightnessctl" "--class=backlight" "set" "10%-"];
      };

      # Media
      "XF86AudioNext" = {
        hotkey-overlay.hidden = true;
        allow-when-locked = true;
        action.spawn = ["${pkgs.playerctl}/bin/playerctl" "next"];
      };
      "XF86AudioPrev" = {
        hotkey-overlay.hidden = true;
        allow-when-locked = true;
        action.spawn = ["${pkgs.playerctl}/bin/playerctl" "previous"];
      };
      "XF86AudioPlay" = {
        hotkey-overlay.hidden = true;
        allow-when-locked = true;
        action.spawn = ["${pkgs.playerctl}/bin/playerctl" "play-pause"];
      };
    };

    # sieb (desktop/sieb.nix) asks for blur behind its panel itself, through
    # `ext-background-effect`. Its layer surface is a transparent backdrop
    # over the whole output with the panel on a subsurface, so `blur = true`
    # here would replace that region with the whole screen. This rule only
    # turns xray off: the layer is above the windows, and with xray the
    # panel would show a blurred wallpaper in their place.
    layer-rules = [
      {
        matches = [{namespace = "^sieb$";}];
        background-effect.xray = false;
      }

      # Notifications stay out of every capture a third party takes: the
      # screencast portal and wlr-screencopy, which is what wl-screenrec
      # (the bar's recorder) uses. "screencast" would cover the portal only.
      # niri's own screenshots still show them. sieb is left alone although
      # the rbw picker is one of its menus: its surface spans the output, so
      # blocking it would black out the whole frame while any menu is open.
      {
        matches = [{namespace = "^notifications$";}];
        block-out-from = "screen-capture";
      }

      # The wallpaper goes into the backdrop, so it shows behind the
      # overview and between workspaces where there was a flat grey. It also
      # stops moving with the workspaces: they slide over one still image.
      # Needs `layout.background-color` transparent, or the workspaces
      # cover it. wpaperd names its surfaces `wpaperd-<output>`.
      {
        matches = [{namespace = "^wpaperd-";}];
        place-within-backdrop = true;
      }
    ];

    # Window rules
    window-rules = [
      # Default all windows to slightly rounded corners
      {
        geometry-corner-radius = {
          top-left = 4.0;
          top-right = 4.0;
          bottom-left = 4.0;
          bottom-right = 4.0;
        };
        clip-to-geometry = true;
      }

      # Floating windows default size
      {
        matches = [{is-floating = true;}];
        default-column-width = {proportion = 0.5;};
        default-window-height = {proportion = 0.6;};
      }

      # Floating shell
      {
        matches = [{app-id = "^floating_shell$";}];
        open-floating = true;
        default-column-width = {proportion = 0.5;};
        default-window-height = {proportion = 0.6;};
      }

      # The system monitor (bottom), sized for its default layout. Matched by
      # app-id (set via the terminal's --app-id/--class flag at launch)
      # because a TUI's terminal title arrives via OSC after the window is
      # already sized. Both the Mod+Shift+T keybind and the
      # bar's cpu module launch with this app-id.
      {
        matches = [{app-id = "^sysmonitor$";}];
        open-floating = true;
        default-column-width = {fixed = 1200;};
        default-window-height = {fixed = 750;};
        min-width = 1000;
        min-height = 650;
      }

      # Nemo file manager
      {
        matches = [{app-id = "^nemo$";}];
        open-floating = true;
        default-column-width = {proportion = 0.5;};
        default-window-height = {proportion = 0.6;};
      }

      # File dialogs
      {
        matches = [{title = "(?i)(open|save) (file|folder|as)";}];
        open-floating = true;
        default-column-width = {proportion = 0.5;};
        default-window-height = {proportion = 0.6;};
      }

      # xdg-desktop-portal-gtk file picker (Firefox, Chromium, anything portal-routed)
      {
        matches = [{app-id = "^xdg-desktop-portal-gtk$";}];
        open-floating = true;
        default-column-width = {proportion = 0.5;};
        default-window-height = {proportion = 0.6;};
        max-width = 1280;
        max-height = 860;
      }

      # spotify_player popup (right-side panel)
      {
        matches = [{app-id = "^spotify_popup$";}];
        open-floating = true;
        default-column-width = {proportion = 0.45;};
        default-window-height = {proportion = 1.0;};
        default-floating-position = {
          x = -4;
          y = 0;
          relative-to = "top-right";
        };
      }

      # Scratchpad terminal (left-side panel)
      {
        matches = [{app-id = "^scratchpad$";}];
        open-floating = true;
        default-column-width = {proportion = 0.33333;};
        default-window-height = {proportion = 1.0;};
        default-floating-position = {
          x = 4;
          y = 0;
          relative-to = "top-left";
        };
      }

      # Picture-in-picture floats, and may not take focus when the browser
      # activates it: it gets marked urgent instead. Firefox titles it with
      # hyphens, Chromium (Helium) without.
      {
        matches = [{title = "^Picture[- ]in[- ][Pp]icture$";}];
        open-floating = true;
        on-xdg-activate = "set-urgent";
      }

      # A window being shared gets the urgent color as its border, focused
      # or not. Only for a cast of that window (the dynamic cast target
      # included), not for one that is merely visible in a monitor cast.
      {
        matches = [{is-window-cast-target = true;}];
        border = {
          active.color = "#${config.scheme.base08}";
          inactive.color = "#${config.scheme.base08}";
        };
      }

      # Floating windows are see-through while focused too. They sit on top
      # of the tiled strip, so xray is off for them: the blur is of the
      # windows underneath, where xray would show the wallpaper through
      # those. niri calls non-xray blur experimental. It is recomputed
      # whenever what lies below changes, and it drops out during open and
      # close animations, which are off here anyway.
      #
      # This sits above the inactive rule so that one still sets the opacity
      # of an unfocused floating window; a later rule wins per property, and
      # nothing below touches xray.
      #
      # A window that keeps its client-side decorations gets its border as a
      # filled rectangle behind it, which would tint a see-through window in
      # the accent color. Hence `draw-border-with-background`.
      {
        matches = [{is-floating = true;}];
        opacity = 0.9;
        draw-border-with-background = false;
        background-effect = {
          blur = true;
          xray = false;
        };
      }

      # Inactive window opacity. The blur is drawn behind the window, so
      # `opacity` sets how much of it shows: at 0.95 it was close to
      # invisible. It fades the window's content by the same amount, so this
      # is also the legibility knob. Xray is niri's default with blur: tiled
      # windows blur the wallpaper once instead of whatever is below them.
      {
        matches = [{is-focused = false;}];
        opacity = 0.85;
        background-effect.blur = true;
      }
    ];
  };
}
