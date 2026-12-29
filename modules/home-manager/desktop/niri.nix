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

  # `_children` keeps them in order and repeats the node, where an attrset
  # would keep one.
  presets._children = [
    {proportion = 0.33333;}
    {proportion = 0.5;}
    {proportion = 0.66667;}
    {proportion = 1.0;}
  ];

  # A bind with a name in the hotkey overlay (Mod+Shift+/). Without one the
  # overlay lists a spawn bind by its command line, here a store path.
  titled = title: bind: lib.recursiveUpdate bind {_props.hotkey-overlay-title = title;};

  # The media and brightness keys: they work on the lock screen too, and a
  # null title keeps them out of the hotkey overlay.
  hardwareKey = bind:
    lib.recursiveUpdate bind {
      _props = {
        allow-when-locked = true;
        hotkey-overlay-title = null;
      };
    };

  # A wheel or touchpad scroll fires a bind once per step. The cooldown keeps
  # one flick to one workspace or window.
  throttled = bind: lib.recursiveUpdate bind {_props.cooldown-ms = 150;};

  # Was waybar/scratchpad-toggle.sh, which never existed: waybar installs its
  # helpers without an extension, so this bind has been dead. Now the bar's
  # copy (ironbar.nix).
  scratchpadToggle = "${config.xdg.configHome}/ironbar/scripts/scratchpad";

  # The rules go out as one `window-rule` or `layer-rule` node each, in this
  # order; a later rule wins per property. `match` takes the criteria as
  # properties.
  windowRules = [
    # Default all windows to slightly rounded corners
    {
      geometry-corner-radius = [4.0 4.0 4.0 4.0];
      clip-to-geometry = true;
    }

    # Floating windows default size
    {
      match._props.is-floating = true;
      default-column-width.proportion = 0.5;
      default-window-height.proportion = 0.6;
    }

    # Floating shell
    {
      match._props.app-id = "^floating_shell$";
      open-floating = true;
      default-column-width.proportion = 0.5;
      default-window-height.proportion = 0.6;
    }

    # The system monitor (bottom), sized for its default layout. Matched by
    # app-id (set via the terminal's --app-id/--class flag at launch)
    # because a TUI's terminal title arrives via OSC after the window is
    # already sized. Both the Mod+Shift+T keybind and the
    # bar's cpu module launch with this app-id.
    {
      match._props.app-id = "^sysmonitor$";
      open-floating = true;
      default-column-width.fixed = 1200;
      default-window-height.fixed = 750;
      min-width = 1000;
      min-height = 650;
    }

    # The bar's TUI popups (ironbar/nu/tui.nu), under the end of the bar their
    # modules are on.
    {
      match._props.app-id = "^popup-";
      open-floating = true;
      open-focused = true;
      default-column-width.proportion = 0.35;
      default-window-height.proportion = 0.45;
      default-floating-position._props = {
        x = 4;
        y = 0;
        relative-to = "top-right";
      };
    }

    # impala's tables are fixed-width, the device table alone about 88
    # columns, so the size goes in pixels: 0.6 that fit the laptop panel's
    # width spread across most of a 32" screen, and 0.45 of the panel's 1000
    # logical rows left the tables cramped. 1000px is about 100 columns of
    # rio's 16px font.
    {
      match._props.app-id = "^popup-wifi$";
      default-column-width.fixed = 1000;
      default-window-height.fixed = 700;
    }

    # Nemo file manager
    {
      match._props.app-id = "^nemo$";
      open-floating = true;
      default-column-width.proportion = 0.5;
      default-window-height.proportion = 0.6;
    }

    # File dialogs
    {
      match._props.title = "(?i)(open|save) (file|folder|as)";
      open-floating = true;
      default-column-width.proportion = 0.5;
      default-window-height.proportion = 0.6;
    }

    # xdg-desktop-portal-gtk file picker (Firefox, Chromium, anything portal-routed)
    {
      match._props.app-id = "^xdg-desktop-portal-gtk$";
      open-floating = true;
      default-column-width.proportion = 0.5;
      default-window-height.proportion = 0.6;
      max-width = 1280;
      max-height = 860;
    }

    # Spotifast (right-side panel)
    {
      match._props.app-id = "^spotifast$";
      open-floating = true;
      default-column-width.proportion = 0.45;
      default-window-height.proportion = 1.0;
      default-floating-position._props = {
        x = 4;
        y = 0;
        relative-to = "top-right";
      };
    }

    # Scratchpad terminal (left-side panel)
    {
      match._props.app-id = "^scratchpad$";
      open-floating = true;
      default-column-width.proportion = 0.33333;
      default-window-height.proportion = 1.0;
      default-floating-position._props = {
        x = 4;
        y = 0;
        relative-to = "top-left";
      };
    }

    # Picture-in-picture floats, and may not take focus when the browser
    # activates it: it gets marked urgent instead. Firefox titles it with
    # hyphens, Chromium (Helium) without.
    {
      match._props.title = "^Picture[- ]in[- ][Pp]icture$";
      open-floating = true;
      on-xdg-activate = "set-urgent";
    }

    # A window being shared gets the urgent color as its border, focused
    # or not. Only for a cast of that window (the dynamic cast target
    # included), not for one that is merely visible in a monitor cast.
    {
      match._props.is-window-cast-target = true;
      border = {
        active-color = "#${config.scheme.base08}";
        inactive-color = "#${config.scheme.base08}";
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
      match._props.is-floating = true;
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
      match._props.is-focused = false;
      opacity = 0.85;
      background-effect.blur = true;
    }
  ];

  layerRules = [
    # sieb (desktop/sieb.nix) asks for blur behind its panel itself, through
    # `ext-background-effect`. Its layer surface is a transparent backdrop
    # over the whole output with the panel on a subsurface, so `blur = true`
    # here would replace that region with the whole screen. This rule only
    # turns xray off: the layer is above the windows, and with xray the
    # panel would show a blurred wallpaper in their place.
    {
      match._props.namespace = "^sieb$";
      background-effect.xray = false;
    }

    # Notifications stay out of every capture a third party takes: the
    # screencast portal and wlr-screencopy, which is what wl-screenrec
    # (the bar's recorder) uses. "screencast" would cover the portal only.
    # niri's own screenshots still show them. sieb is left alone although
    # the rbw picker is one of its menus: its surface spans the output, so
    # blocking it would black out the whole frame while any menu is open.
    #
    # `kind="hide"` leaves the toast out of the frame rather than drawing a
    # black box in its place. niri warns that hiding shows whatever the
    # surface covers; a toast in the corner covers nothing worth hiding.
    {
      match._props.namespace = "^notifications$";
      block-out-from = {
        _args = ["screen-capture"];
        _props.kind = "hide";
      };
    }

    # The wallpaper goes into the backdrop, so it shows behind the
    # overview and between workspaces where there was a flat grey. It also
    # stops moving with the workspaces: they slide over one still image.
    # Needs `layout.background-color` transparent, or the workspaces
    # cover it. wpaperd names its surfaces `wpaperd-<output>`.
    {
      match._props.namespace = "^wpaperd-";
      place-within-backdrop = true;
    }
  ];
in {
  # fuzzel used to be installed here and was never bound (sieb is the
  # launcher).

  # niri sets its own XDG_CURRENT_DESKTOP for everything it spawns (see
  # `environment` below); this covers shells started outside it. Same value,
  # since a Chromium/Electron app launched from a shell otherwise misses the
  # GNOME token and falls back to the plaintext password store.
  home.sessionVariables.XDG_CURRENT_DESKTOP = config.wayland.windowManager.niri.settings.environment.XDG_CURRENT_DESKTOP;

  # home-manager's module writes ~/.config/niri/config.kdl from `settings`
  # and runs `niri validate` on it at build time. The rest of niri is the
  # system's (system/desktop/desktop.nix): its user units, the session and
  # the portals. xwayland-satellite is session-services.nix's unit on :11,
  # not niri's on-demand one, so its binary stays off the PATH.
  #
  # `settings` turns attrsets into KDL nodes: a value becomes the node's
  # argument, a list its arguments, `{}` a bare flag, `_props` its
  # properties and `_children` repeated or ordered children. Node names are
  # niri's own, so the wiki applies as written.
  wayland.windowManager.niri = {
    enable = true;
    package = pkgs.niri;
    systemd.enable = false;
    portalPackage = null;
    xwaylandSatellitePackage = null;

    settings = {
      # niri's built-in integration is on by default but finds no binary
      # (path is null), so it never ran; the xwayland-satellite unit in
      # session-services.nix owns :11. Off, so that is the only route.
      xwayland-satellite.off = {};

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
      input =
        {
          keyboard.xkb = {
            layout = "us";
            options = "compose:menu";
          };

          mouse.accel-speed = 0.4;

          focus-follows-mouse = {};
          warp-mouse-to-focus = {};

          # Mod+3 while already on workspace 3 goes back to the one before.
          workspace-auto-back-and-forth = {};
        }
        // lib.optionalAttrs isNotebook {
          touchpad =
            {
              tap = {};
              natural-scroll = {};
            }
            # Spectre's touchpad feels sluggish; bump libinput accel-speed (-1.0..1.0).
            // lib.optionalAttrs (host == "spectre") {
              accel-speed = 0.3;
            };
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

        # One list for Mod+R and Mod+Shift+V, ending on the whole output, so
        # cycling either way can also fill the screen.
        preset-column-widths = presets;
        preset-window-heights = presets;

        default-column-width.proportion = 0.5;

        focus-ring.off = {};

        border = {
          on = {};
          width = 2;
          active-color = "#${config.scheme.base0F}";
          inactive-color = "#${config.scheme.base00}";
        };

        tab-indicator = {
          position = "top";
          place-within-column = true;
        };

        # Drop shadow — mainly adds depth where floating windows
        # (scratchpad, spotifast, dialogs) overlap the tiled strip.
        shadow.on = {};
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
        xcursor-theme = config.home.pointerCursor.name;
        xcursor-size = config.home.pointerCursor.size;
        hide-after-inactive-ms = 5000;
      };

      animations = {
        on = {};
        # niri's stock springs already convey "where windows went"; globally
        # compress them for a snappier feel.
        slowdown = 0.5;
        # Windows appear/vanish instantly — no open/close animation. Other
        # animations (workspace switch, movement, resize) are unaffected.
        window-open.off = {};
        window-close.off = {};
      };

      prefer-no-csd = {};

      # Tapping a screen corner opens the overview — a pointer-free entry point
      # to niri's touch-friendly window management (tap to focus, drag between
      # workspaces). Touch-down at a corner counts as the pointer reaching it.
      # Only the corners listed are on.
      gestures.hot-corners.top-left = {};

      screenshot-path = "~/Pictures/Screenshots/screenshot-%Y-%m-%d-%H-%M-%S.png";

      hotkey-overlay = {
        skip-at-startup = {};
        # Drops the rows for niri's stock binds that are not bound here.
        hide-not-bound = {};
      };

      # The Alt-Tab switcher, on niri's default binds (Mod+Tab, Mod+grave for
      # the windows of one app). Only its highlight is set, to the border's
      # colors in place of the stock greys.
      recent-windows.highlight = {
        active-color = "#${config.scheme.base0F}";
        urgent-color = "#${config.scheme.base08}";
        corner-radius = 8;
      };

      # Rules repeat their node name, so they go through the top-level
      # `_children`, which other modules append to (terminals/viewer.nix).
      _children =
        map (rule: {window-rule = rule;}) windowRules
        ++ map (rule: {layer-rule = rule;}) layerRules
        ++ [
          # Startup commands
          #
          # Warm the page cache by reading Helium's binary + resources into RAM.
          # No process stays running; just primes the kernel disk cache so the
          # first real launch skips cold I/O from /nix/store. Helium is a
          # bwrap-wrapped AppImage, so the heavy files (~290MB) live in the
          # *-extracted store path, not under pkgs.helium (an 8KB wrapper) — glob
          # by the stable -extracted suffix so it survives version bumps.
          {spawn-at-startup = ["${pkgs.bash}/bin/bash" "-c" "cat /nix/store/*-helium-*-extracted/opt/helium/{helium,*.pak,*.dat,*.so*} > /dev/null 2>&1 &"];}
        ];

      # Keybindings
      binds = {
        # The touchpad key of a laptop's function row; a desktop has no such key.
        "XF86TouchpadToggle".toggle-touchpad = {};

        # Applications
        "${modifier}+Return" = titled "Terminal" {spawn-sh = termSpawn {cwdArg = true;};};
        "${modifier}+D" = titled "Launcher" {spawn = config.sieb.commands.launcher;};
        "${modifier}+B" = titled "Browser" {spawn = wsSpawn ["${pkgs.helium}/bin/helium"];};
        # A second Ladybird start only hands its arguments to the running
        # browser, which opens a tab unless told otherwise. No wsSpawn: after
        # that handoff the window belongs to the old process, out of reach of
        # a rule bound to this spawn.
        "${modifier}+S" = titled "Ladybird" {spawn = ["flatpak" "run" "org.ladybird.Ladybird" "--new-window"];};
        "${modifier}+M" = titled "Claude" {
          spawn-sh = termSpawn {
            cwdArg = true;
            exec = "claude";
          };
        };
        "${modifier}+Shift+Return" = titled "Floating terminal" {
          spawn-sh = termSpawn {
            floating = true;
            cwdArg = true;
          };
        };
        # An argv now: nothing in it needs a shell.
        "${modifier}+T" = titled "System monitor" {spawn = [terminal config.terminal.appIdFlag "sysmonitor" config.terminal.execFlag "${pkgs.bottom}/bin/btm"];};
        "${modifier}+X" = titled "Files (yazi)" {
          spawn-sh = termSpawn {
            floating = true;
            exec = "${pkgs.yazi}/bin/yazi \"$(${cwd})\"";
          };
        };
        "${modifier}+N" = titled "Files (nemo)" {spawn-sh = "${pkgs.nemo-with-extensions}/bin/nemo \"$(${cwd})\"";};

        # Scratchpad
        "${modifier}+Minus" = titled "Scratchpad" {spawn = ["${scratchpadToggle}" "toggle"];};

        # Saved workspaces; see ironbar/nu/workspaces.nu
        "${modifier}+Shift+O" = titled "Open a saved workspace" {spawn = ["${config.xdg.configHome}/ironbar/scripts/workspaces"];};
        "${modifier}+Shift+S" = titled "Save this workspace" {spawn = ["${config.xdg.configHome}/ironbar/scripts/workspaces" "save"];};
        "${modifier}+Shift+C" = titled "Close this workspace" {spawn = ["${config.xdg.configHome}/ironbar/scripts/workspaces" "close"];};

        # Session
        "${modifier}+Shift+Q".close-window = {};
        "${modifier}+Shift+E" = titled "Power menu" {spawn = config.sieb.commands.power;};
        "${modifier}+Shift+P" = titled "Passwords" {spawn = config.sieb.commands.rbw;};

        "${modifier}+Shift+D" = titled "Displays" {spawn = config.sieb.commands.displays;};

        # Notifications
        "${modifier}+Shift+N" = titled "Dismiss notifications" {spawn = ["${pkgs.mako}/bin/makoctl" "dismiss" "-a"];};

        # Screenshots
        "Print".screenshot = {};
        "${modifier}+Shift+A".screenshot = {};
        "Ctrl+Print".screenshot-screen = {};
        "Alt+Print".screenshot-window = {};
        # The same two with Shift go to the clipboard only, for a shot that is
        # pasted once and never needed again. The interactive one above has
        # this built in: Ctrl+C in its UI copies without saving.
        "Ctrl+Shift+Print".screenshot-screen._props.write-to-disk = false;
        "Alt+Shift+Print".screenshot-window._props.write-to-disk = false;

        # Screencasting. Pick "niri Dynamic Cast Target" in the share dialog
        # once, then these change what that stream shows; it stays empty until
        # the first pick. Windowed fullscreen tells the app it is fullscreen
        # (a slide deck drops its chrome) while it stays an ordinary column.
        "${modifier}+Ctrl+W".set-dynamic-cast-window = {};
        "${modifier}+Ctrl+M".set-dynamic-cast-monitor = {};
        "${modifier}+Ctrl+C".clear-dynamic-cast-target = {};
        "${modifier}+Ctrl+Shift+F".toggle-windowed-fullscreen = {};

        # UI
        "${modifier}+O".toggle-overview = {};
        # Mod tapped on its own. A release bind fires only if nothing else
        # was pressed while Mod was held, so every Mod+key bind still works,
        # and applications still see the Mod press and release.
        "${modifier}+Shift+Slash".show-hotkey-overlay = {};
        "${modifier}+Escape" = {
          _props.allow-inhibiting = false;
          toggle-keyboard-shortcuts-inhibit = {};
        };

        # Focus (Mod)
        "${modifier}+H".focus-column-left = {};
        "${modifier}+L".focus-column-right = {};
        "${modifier}+J".focus-window-down = {};
        "${modifier}+K".focus-window-up = {};
        "${modifier}+Left".focus-column-left = {};
        "${modifier}+Right".focus-column-right = {};
        "${modifier}+Down".focus-window-down = {};
        "${modifier}+Up".focus-window-up = {};
        "${modifier}+Home".focus-column-first = {};
        "${modifier}+End".focus-column-last = {};

        # Move columns/windows (Mod+Shift)
        "${modifier}+Shift+H".move-column-left = {};
        "${modifier}+Shift+L".move-column-right = {};
        "${modifier}+Shift+J".move-window-down = {};
        "${modifier}+Shift+K".move-window-up = {};
        "${modifier}+Shift+Left".move-column-left = {};
        "${modifier}+Shift+Right".move-column-right = {};
        "${modifier}+Shift+Down".move-window-down = {};
        "${modifier}+Shift+Up".move-window-up = {};
        "${modifier}+Shift+Home".move-column-to-first = {};
        "${modifier}+Shift+End".move-column-to-last = {};

        # Monitor focus (Mod+Alt)
        "${modifier}+Alt+H".focus-monitor-left = {};
        "${modifier}+Alt+L".focus-monitor-right = {};
        "${modifier}+Alt+K".focus-monitor-up = {};
        "${modifier}+Alt+J".focus-monitor-down = {};
        "${modifier}+Alt+Left".focus-monitor-left = {};
        "${modifier}+Alt+Right".focus-monitor-right = {};
        "${modifier}+Alt+Up".focus-monitor-up = {};
        "${modifier}+Alt+Down".focus-monitor-down = {};

        # Move to monitor (Mod+Alt+Shift)
        "${modifier}+Alt+Shift+H".move-column-to-monitor-left = {};
        "${modifier}+Alt+Shift+L".move-column-to-monitor-right = {};
        "${modifier}+Alt+Shift+K".move-column-to-monitor-up = {};
        "${modifier}+Alt+Shift+J".move-column-to-monitor-down = {};
        "${modifier}+Alt+Shift+Left".move-column-to-monitor-left = {};
        "${modifier}+Alt+Shift+Right".move-column-to-monitor-right = {};
        "${modifier}+Alt+Shift+Up".move-column-to-monitor-up = {};
        "${modifier}+Alt+Shift+Down".move-column-to-monitor-down = {};

        # Column sizing
        "${modifier}+R".switch-preset-column-width = {};
        # Same story as the scratchpad bind above: the .sh path never existed.
        "${modifier}+Shift+R" = titled "Screen recording" {spawn = ["${config.xdg.configHome}/ironbar/scripts/screenrec" "toggle"];};
        "${modifier}+Shift+V".switch-preset-window-height = {};
        "${modifier}+Ctrl+R".reset-window-height = {};
        "${modifier}+F".maximize-column = {};
        "${modifier}+Shift+F".fullscreen-window = {};
        "${modifier}+Ctrl+F".expand-column-to-available-width = {};
        "${modifier}+C".center-column = {};
        # Column/window resizing
        "${modifier}+Ctrl+Minus".set-column-width = "-10%";
        "${modifier}+Ctrl+Equal".set-column-width = "+10%";
        "${modifier}+Ctrl+Shift+Minus".set-window-height = "-10%";
        "${modifier}+Ctrl+Shift+Equal".set-window-height = "+10%";

        # Column stacking
        "${modifier}+BracketLeft".consume-or-expel-window-left = {};
        "${modifier}+BracketRight".consume-or-expel-window-right = {};
        "${modifier}+Comma".consume-window-into-column = {};
        "${modifier}+Period".expel-window-from-column = {};

        # Tabs
        "${modifier}+W".toggle-column-tabbed-display = {};

        # Floating
        "${modifier}+Space".switch-focus-between-floating-and-tiling = {};
        "${modifier}+Shift+Space".toggle-window-floating = {};

        # Workspaces (focus)
        "${modifier}+1".focus-workspace = 1;
        "${modifier}+2".focus-workspace = 2;
        "${modifier}+3".focus-workspace = 3;
        "${modifier}+4".focus-workspace = 4;
        "${modifier}+5".focus-workspace = 5;
        "${modifier}+6".focus-workspace = 6;
        "${modifier}+7".focus-workspace = 7;
        "${modifier}+8".focus-workspace = 8;
        "${modifier}+9".focus-workspace = 9;

        # Workspaces (move column to)
        "${modifier}+Shift+1".move-column-to-workspace = 1;
        "${modifier}+Shift+2".move-column-to-workspace = 2;
        "${modifier}+Shift+3".move-column-to-workspace = 3;
        "${modifier}+Shift+4".move-column-to-workspace = 4;
        "${modifier}+Shift+5".move-column-to-workspace = 5;
        "${modifier}+Shift+6".move-column-to-workspace = 6;
        "${modifier}+Shift+7".move-column-to-workspace = 7;
        "${modifier}+Shift+8".move-column-to-workspace = 8;
        "${modifier}+Shift+9".move-column-to-workspace = 9;

        # Workspace cycling
        "${modifier}+Page_Down".focus-workspace-down = {};
        "${modifier}+Page_Up".focus-workspace-up = {};
        "${modifier}+U".focus-workspace-down = {};
        "${modifier}+I".focus-workspace-up = {};
        "${modifier}+Shift+Page_Down".move-column-to-workspace-down = {};
        "${modifier}+Shift+Page_Up".move-column-to-workspace-up = {};
        "${modifier}+Shift+U".move-column-to-workspace-down = {};
        "${modifier}+Shift+I".move-column-to-workspace-up = {};

        # Workspace reordering
        "${modifier}+Ctrl+Page_Down".move-workspace-down = {};
        "${modifier}+Ctrl+Page_Up".move-workspace-up = {};
        "${modifier}+Ctrl+U".move-workspace-down = {};
        "${modifier}+Ctrl+I".move-workspace-up = {};

        # Mouse wheel (workspace)
        "${modifier}+WheelScrollDown" = throttled {focus-workspace-down = {};};
        "${modifier}+WheelScrollUp" = throttled {focus-workspace-up = {};};
        "${modifier}+Shift+WheelScrollDown" = throttled {move-column-to-workspace-down = {};};
        "${modifier}+Shift+WheelScrollUp" = throttled {move-column-to-workspace-up = {};};

        # Mouse wheel (columns)
        "${modifier}+WheelScrollRight" = throttled {focus-column-right = {};};
        "${modifier}+WheelScrollLeft" = throttled {focus-column-left = {};};
        "${modifier}+Shift+WheelScrollRight".move-column-right = {};
        "${modifier}+Shift+WheelScrollLeft".move-column-left = {};
        "${modifier}+Ctrl+WheelScrollDown".focus-column-right = {};
        "${modifier}+Ctrl+WheelScrollUp".focus-column-left = {};
        "${modifier}+Ctrl+Shift+WheelScrollDown".move-column-right = {};
        "${modifier}+Ctrl+Shift+WheelScrollUp".move-column-left = {};

        # The side buttons walk the columns too: few mice have a wheel that
        # tilts for the two binds above.
        "${modifier}+MouseBack".focus-column-left = {};
        "${modifier}+MouseForward".focus-column-right = {};

        # Window-in-column (e.g. tabs), same combo on wheel and touchpad
        "${modifier}+Alt+WheelScrollDown" = throttled {focus-window-down = {};};
        "${modifier}+Alt+WheelScrollUp" = throttled {focus-window-up = {};};
        "${modifier}+Alt+TouchpadScrollDown" = throttled {focus-window-down = {};};
        "${modifier}+Alt+TouchpadScrollUp" = throttled {focus-window-up = {};};

        # Volume and brightness
        "XF86AudioRaiseVolume" = hardwareKey {spawn = ["${pkgs.wireplumber}/bin/wpctl" "set-volume" "@DEFAULT_AUDIO_SINK@" "0.1+" "-l" "1.0"];};
        "XF86AudioLowerVolume" = hardwareKey {spawn = ["${pkgs.wireplumber}/bin/wpctl" "set-volume" "@DEFAULT_AUDIO_SINK@" "0.1-"];};
        "XF86AudioMute" = hardwareKey {spawn = ["${pkgs.wireplumber}/bin/wpctl" "set-mute" "@DEFAULT_AUDIO_SINK@" "toggle"];};
        "XF86AudioMicMute" = hardwareKey {spawn = ["${pkgs.wireplumber}/bin/wpctl" "set-mute" "@DEFAULT_AUDIO_SOURCE@" "toggle"];};
        "XF86MonBrightnessUp" = hardwareKey {spawn = ["${pkgs.brightnessctl}/bin/brightnessctl" "--class=backlight" "set" "+10%"];};
        "XF86MonBrightnessDown" = hardwareKey {spawn = ["${pkgs.brightnessctl}/bin/brightnessctl" "--class=backlight" "set" "10%-"];};

        # Media
        "XF86AudioNext" = hardwareKey {spawn = ["${pkgs.playerctl}/bin/playerctl" "next"];};
        "XF86AudioPrev" = hardwareKey {spawn = ["${pkgs.playerctl}/bin/playerctl" "previous"];};
        "XF86AudioPlay" = hardwareKey {spawn = ["${pkgs.playerctl}/bin/playerctl" "play-pause"];};
      };
    };
  };
}
