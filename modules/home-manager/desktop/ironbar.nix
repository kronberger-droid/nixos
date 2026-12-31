{
  config,
  osConfig ? null,
  isNotebook,
  pkgs,
  lib,
  ...
}: let
  # Helper scripts live as real files under ./ironbar/nu/ rather than inline
  # Nix strings: they stay syntax-highlighted and lintable (`nu -n --ide-check
  # 20 <file>`) and need no ''${} escaping. Store paths arrive as replaceVars
  # placeholders (@nu@, @bridge@, …), a plain textual substitution, and
  # replaceVars fails the build both on an unfilled @var@ and on an unused
  # attr, so the table below cannot drift from the scripts.
  #
  # Each script binds its binaries to consts up top (`const WPCTL =
  # "@wireplumber@/bin/wpctl"`) rather than spelling `^@wireplumber@/bin/wpctl`
  # at the call site. A bare @var@ is not parseable nushell, so tree-sitter
  # reads the whole line as an error and mis-highlights the rest of it; inside
  # a string the marker is just characters.
  #
  # The shebang runs nu through `env -S` because the kernel hands everything
  # after the interpreter to it as one argv entry, and nu rejects
  # "-n --no-std-lib" packed that way. --no-std-lib is worth the extra exec:
  # it took startup from ~11 ms to ~7 ms on 0.116, which every poll pays.
  #
  # Executable, since the bar and the helpers run each other by store path.
  script = name: vars:
    pkgs.replaceVarsWith {
      src = ./ironbar/nu + "/${name}.nu";
      replacements =
        vars
        // {
          inherit (pkgs) coreutils;
          nu = pkgs.nushell;
        };
      isExecutable = true;
    };

  # Installed names carry no extension. niri's binds reach two of them here.
  scriptPath = name: "${config.xdg.configHome}/ironbar/scripts/${name}";

  # setsid for lib.nu's `detach`, flock for the volume scroll's lock.
  utilLinux = pkgs.util-linux;

  # The helpers several scripts share: `detach` and `spawn-terminal`. Built
  # straight through replaceVars rather than `script`, which would hand it @nu@
  # and @coreutils@ it has no use for, and never installed under scripts/: each
  # consumer gets the store path as @barLib@ and `use`s that, so a script finds
  # it however it was started. That `use` line is the one placeholder nushell
  # resolves at parse time, so an --ide-check on the source tree reports the
  # module as not found there. flake.nix's nu-parse check points it at a
  # substituted copy instead.
  barLib = pkgs.replaceVars ./ironbar/nu/lib.nu {
    inherit utilLinux;
    inherit (pkgs) ironbar wireplumber;
    terminalBin = config.terminal.bin;
    terminalAppIdFlag = config.terminal.appIdFlag;
    terminalExecFlag = config.terminal.execFlag;
  };

  bridge = script "bridge" {inherit barLib;};
  level = script "level" {inherit barLib;};
  # A built-in that shows a glyph, with its reading in the tooltip; see
  # level.nu. Never text that slides out on hover: the right side of the bar
  # is right-aligned, so that moved every module left of it, often out from
  # under the pointer.
  levelled = name: m:
    m
    // {
      tooltip = "#${name}_tip";
      on_mouse_enter = "${level} ${name}";
    };

  # Where workspaces.nu keeps its saves; nushell gets it too, see below.
  workspacesDir = "${config.xdg.dataHome}/niri-workspaces";

  # sieb.commands.prompt is an argv list; the scripts want one path.
  siebPrompt = pkgs.writeShellScript "sieb-prompt" "exec ${lib.escapeShellArgs config.sieb.commands.prompt} \"$@\"";

  scripts = {
    # sieb.commands are argv lists; one wrapper each so menu.nu gets a path.
    menu = {
      inherit barLib;
      siebLauncher = pkgs.writeShellScript "sieb-launcher" "exec ${lib.escapeShellArgs config.sieb.commands.launcher}";
      siebPower = pkgs.writeShellScript "sieb-power" "exec ${lib.escapeShellArgs config.sieb.commands.power}";
    };
    temp = {};
    cpu = {};
    ram = {};
    network = {inherit (pkgs) iproute2;};
    vpn = {
      inherit bridge barLib;
      vpns = builtins.toJSON vpns;
      inherit (pkgs) systemd libnotify tailscale;
      on = "#${config.scheme.base0B}";
      off = "#${config.scheme.base03}";
    };
    bluetooth = {
      inherit bridge;
      inherit (pkgs) systemd bluez;
    };
    mpris = {
      inherit barLib;
      inherit (pkgs) playerctl systemd;
    };
    volume_level = {
      inherit barLib;
      inherit (pkgs) pulseaudio;
    };
    battery = {
      inherit (pkgs) mako libnotify;
      warning = toString batteryWarning;
      critical = toString batteryCritical;
    };
    # niri's brightness keys run this one.
    brightness = {inherit (pkgs) systemd;};
    watched = {inherit barLib;};
    claude = {
      inherit barLib;
      # Written by users/claude.nix's session-status service.
      sessions = "/home/claude/.local/state/session-status/sessions.json";
      inherit (pkgs) libnotify;
      needs = "#${config.scheme.base0A}";
      failed = "#${config.scheme.base08}";
    };
    dnd = {
      inherit bridge;
      inherit (pkgs) mako libnotify;
    };
    idle = {
      inherit bridge;
      inherit (pkgs) systemd;
    };
    screenrec = {
      inherit bridge barLib;
      inherit (pkgs) libnotify procps slurp;
      inherit siebPrompt;
      wlScreenrec = pkgs.wl-screenrec;
    };
    workspaces = {
      inherit siebPrompt workspacesDir;
      inherit (pkgs) helium libnotify;
      terminalBin = config.terminal.bin;
      terminalEmulator = config.terminal.emulator;
      terminalWorkingDirFlag = config.terminal.workingDirFlag;
      terminalExecFlag = config.terminal.execFlag;
      # What a restored terminal starts again, by program name; anything
      # else comes back as a bare shell in the same directory.
      rerun = builtins.toJSON ["hx" "nvim" "claude" "yazi" "btm"];
    };
    scratchpad = {
      inherit barLib;
      inherit (pkgs) zellij;
    };
    tui = {
      inherit barLib;
      inherit (pkgs) bottom bluetui calcurse wiremix;
      # impala needs iwd without NetworkManager on top; see the system's
      # networking/iwd.nix. nmtui keeps the colours it always had.
      wifiTui =
        if (osConfig.networking.iwdSwap.stage or "off") == "standalone"
        then "${pkgs.impala}/bin/impala"
        else
          pkgs.writeShellScript "nmtui-connect" ''
            NEWT_COLORS='root=white,black:window=white,black:border=blue,black:listbox=white,black:actlistbox=black,blue:label=white,black:title=brightblue,black:button=white,black:actbutton=black,blue:compactbutton=white,black:checkbox=white,black:actcheckbox=black,blue:entry=white,black:textbox=white,black' exec ${pkgs.networkmanager}/bin/nmtui connect
          '';
    };
  };

  run = name: args: "${scriptPath name} ${args}";

  # A label fed by a status script through bridge.nu. Text and tooltip are
  # ironvars the bridge sets; `name` is what it targets for the class swap.
  # The poll is a `{{ms:…}}` script that pushes and prints nothing, so the
  # label shows the ironvar alone, and a toggle pushing between polls lands at
  # once. Short-lived on purpose: a watch script would outlive `ironbar
  # reload`, which does not reap them.
  status = name: ms: extra:
    {
      type = "label";
      inherit name;
      class = "mod";
      label = "#${name}_text{{${toString ms}:${bridge} poll ${name} ${scriptPath name}}}";
      tooltip = "#${name}_tip";
    }
    // extra;
  # The scripts that stream: they print a record per event.
  streamed = name: extra:
    status name 0 extra
    // {label = "#${name}_text{{watch:${bridge} listen ${name} ${scriptPath name}}}";};

  # A status that shows only when something needs a look: its script prints
  # no text while all is well.
  attention = name: ms: extra: status name ms (extra // {show_if = "#${name}_shown";});

  # Claude Code's own icon, from Simple Icons (CC0).
  claudeIcon = pkgs.replaceVars ./ironbar/claude-code.svg {color = "#${config.scheme.base05}";};

  sep = {
    type = "label";
    class = "sep";
    label = "|";
  };

  # Rounded pills (menu, power, clock, scratchpad, the recording badge) carry
  # `pill`, which is where the stylesheet's vertical centring lives.
  button = class: glyph: cmd: {
    type = "custom";
    inherit class;
    bar = [
      {
        type = "button";
        label = glyph;
        on_click = "!${cmd}";
      }
    ];
  };

  # One row of the VPN popup: a state dot and the name, left-aligned.
  dropRow = class: dot: text: cmd: {
    type = "button";
    inherit class;
    on_click = "!${cmd}";
    widgets = [
      {
        type = "box";
        halign = "start";
        widgets = [
          {
            type = "label";
            class = "dot";
            label = dot;
          }
          {
            type = "label";
            label = text;
          }
        ];
      }
    ];
  };
  # One row of the panel: glyph, name, and the reading its script pushes.
  reading = glyph: text: name: cmd: {
    type = "button";
    class = "drop-row";
    on_click = "!${cmd}";
    tooltip = "#${name}_tip";
    widgets = [
      {
        type = "label";
        class = "dot";
        label = glyph;
      }
      {
        type = "label";
        label = text;
      }
      {
        type = "label";
        class = "value";
        label = "#${name}_detail";
      }
    ];
  };
  trayIcon = 18;

  # The VPN popup's entries, in the order its rows appear. vpn.nu gets the
  # same list and pushes each row's state dot as `vpn_dot_<n>`. An empty unit
  # is Tailscale, which vpn.nu drives through its own CLI.
  vpns =
    [
      {
        name = "Tailscale";
        label = "TAIL";
        unit = "";
      }
      {
        name = "PIA VPN";
        label = "PIA";
        unit = "pia-vpn.service";
      }
      {
        name = "TU Wien VPN";
        label = "TU";
        unit = "openconnect-tuwien.service";
      }
    ]
    ++ lib.optional (osConfig.services.mullvad-wg.enable or false) {
      name = "Mullvad";
      label = "MUL";
      unit = "mullvad-wg.service";
    };
  vpnRow = i: v: dropRow "drop-row" "#vpn_dot_${toString i}" v.name (run "vpn" "toggle '${v.name}'");

  wpctl = "${pkgs.wireplumber}/bin/wpctl";

  # The volume module has no scroll of its own, so the common on_scroll
  # runs wpctl. A hi-res wheel reaches GTK as smooth deltas of 1/8 notch,
  # and ironbar runs on_scroll only once those add up to 10, so at the
  # default speed of 1 a step took ten notches; at 10 a notch is one step.
  # flock -n keeps two steps from overlapping, since `2%+` reads the volume
  # and writes it back, and drops what lands on a held lock rather than
  # queueing it, which also paces a touchpad's far denser deltas. Unmuting
  # on scroll spares turning the volume up and hearing nothing.
  volumeStep = dir: "${utilLinux}/bin/flock -n \"$XDG_RUNTIME_DIR/bar-volume-scroll.lock\" sh -c '${wpctl} set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 2%${dir} && ${wpctl} set-mute @DEFAULT_AUDIO_SINK@ 0'; ${level} volume";

  # Built-in: a click opens the mixer (output, mute, mic, per-app). The bar
  # shows the level as one of three glyphs. The mic stays in the popup: one
  # format serves the sink and the source label alike.
  volumeModule = levelled "volume" {
    type = "volume";
    class = "mod";
    format = "{icon}";
    mute_format = "{icon}";
    show_sources = false;
    popup_orientation = "vertical";
    sink_slider_orientation = "horizontal";
    source_slider_orientation = "horizontal";
    use_default_profiles = false;
    icons = {
      volume = "";
      muted = "󰝟";
      mic_volume = "";
      mic_muted = "";
    };
    profiles = {
      low = {
        when = 33;
        icons.volume = "";
      };
      medium = {
        when = 66;
        icons.volume = "";
      };
    };
    on_click_right = "${wpctl} set-mute @DEFAULT_AUDIO_SINK@ toggle; ${level} volume";
    on_click_middle = run "tui" "audio";
    on_scroll_up = volumeStep "+";
    on_scroll_down = volumeStep "-";
    smooth_scroll_speed = 10;
  };

  # waybar's battery glyphs, empty to full, spread evenly: 0-9% the first,
  # 90% and up the last. Profiles match the lowest `when` at or above the
  # charge and tag the module `profile-<name>` (not the docs'
  # `.battery.<threshold>`), so the warning (30%) and critical (15%) bands
  # get profiles of their own. Every discharge profile says `charging =
  # false`, or charging at 10% would match the 15% profile before the
  # charging one.
  batteryGlyphs = ["󱃍" "󰁺" "󰁼" "󰁽" "󰁾" "󰁿" "󰂀" "󰂁" "󰂂" "󰁹"];
  # battery.nu notifies at the same two levels.
  batteryWarning = 30;
  batteryCritical = 15;
  batteryBands =
    [
      {
        name = "critical-0";
        at = 9;
        glyph = 0;
      }
      {
        name = "critical-1";
        at = batteryCritical;
        glyph = 1;
      }
      {
        name = "warning-1";
        at = 19;
        glyph = 1;
      }
      {
        name = "warning-2";
        at = 29;
        glyph = 2;
      }
      {
        name = "warning-3";
        at = batteryWarning;
        glyph = 3;
      }
    ]
    ++ map (g: {
      name = "level-${toString g}";
      at = g * 10 + 9;
      glyph = g;
    }) (lib.range 3 8);
  batteryClasses = kind: map (b: ".battery.profile-${b.name}") (lib.filter (b: lib.hasPrefix kind b.name) batteryBands);

  # The bar has no scroll hook of its own, only its modules do, and ironbar
  # never lets one expand. So the middle is a module: a label far wider than
  # any output, set to ellipsize, which a GTK label takes as leave to shrink
  # to almost nothing. The CenterBox hands the two ends their natural width
  # and this whatever is left, and the stylesheet hides the text. Only the
  # vertical axis of the wheel reaches on_scroll. A touchpad sends far denser
  # deltas than a wheel, hence the lower speed on the notebooks; see
  # volumeStep for the arithmetic.
  #
  # The scroll runs columns.nu, which needs niri's config once more with the
  # focus warp taken out; see there. `/-` is KDL for "skip this node". The
  # grep fails the build if the setting is ever renamed or dropped, since a
  # copy that still warps would look like a bar bug. The generator indents
  # with tabs, hence any whitespace.
  niri = lib.getExe config.wayland.windowManager.niri.package;
  niriNoWarp = pkgs.runCommand "niri-no-warp.kdl" {} ''
    sed 's|^\([[:space:]]*\)warp-mouse-to-focus|\1/-warp-mouse-to-focus|' ${config.xdg.configFile."niri/config.kdl".source} > $out
    grep -q '/-warp-mouse-to-focus' $out
    ${niri} validate -c $out
  '';
  columns = script "columns" {
    inherit niri;
    noWarp = niriNoWarp;
    realConfig = "${config.xdg.configHome}/niri/config.kdl";
  };
  spacer = {
    type = "label";
    name = "spacer";
    label = lib.concatStrings (lib.genList (_: ".") 800);
    truncate = "end";
    on_scroll_up = "${columns} left";
    on_scroll_down = "${columns} right";
    on_mouse_exit = "${columns} leave";
    smooth_scroll_speed =
      if isNotebook
      then 3
      else 10;
  };

  # The columns of the focused workspace, see minimap.nu. More columns than
  # slots go undrawn.
  mapSlots = 12;
  minimap = script "minimap" {
    inherit barLib;
    slots = toString mapSlots;
    lit = "#${config.scheme.base05}";
    dim = "#${config.scheme.base03}";
  };
  columnMap = {
    type = "custom";
    name = "map";
    inherit (spacer) on_scroll_up on_scroll_down on_mouse_exit smooth_scroll_speed;
    bar =
      [
        {
          type = "label";
          label = "{{watch:${minimap}}}";
        }
      ]
      ++ map (n: {
        type = "button";
        class = "column";
        widgets = [
          {
            type = "label";
            label = "#map_${toString n}";
          }
        ];
        tooltip = "#map_${toString n}_tip";
        show_if = "#map_${toString n}_shown";
        transition_type = "none";
        on_click = "!${niri} msg action focus-column ${toString n}";
      }) (lib.range 1 mapSlots);
  };

  bar = {
    position = "top";
    height = 30;
    anchor_to_edges = true;
    # A click anywhere outside closes the popup.
    popup_autohide = true;

    start = [
      (button "launcher pill" "" (run "menu" "launcher"))
      {
        type = "workspaces";
        sort = "index";
      }
      (streamed "scratchpad" {
        class = "mod pill";
        on_click_left = run "scratchpad" "toggle";
      })
    ];

    center = [spacer];

    end =
      [
        # Whatever changes width comes first. The list is right-aligned, so
        # these grow into the empty middle and nothing right of them moves.
        # The volume's percentage is the exception.
        #
        # The attention slot: each prints no text while there is nothing to
        # say, which hides it. Their readings are always in the panel below.
        (streamed "watched" {show_if = "#watched_shown";})
        (status "screenrec" 30000 {
          class = "mod pill";
          show_if = "#screenrec_shown";
          on_click_left = run "screenrec" "toggle";
        })
        (attention "cpu" 5000 {on_click_left = run "tui" "monitor";})
        (attention "ram" 5000 {on_click_left = run "tui" "monitor";})
        (attention "temp" 5000 {on_click_left = run "tui" "monitor";})
        (attention "idle" 30000 {on_click_left = run "idle" "toggle";})
        (attention "dnd" 30000 {on_click_left = run "dnd" "toggle";})
        {
          type = "custom";
          name = "claude";
          class = "mod";
          show_if = "#claude_shown";
          tooltip = "#claude_tip";
          on_click_left = run "claude" "open";
          bar = [
            {
              type = "image";
              src = "${claudeIcon}";
              size = 16;
            }
            {
              type = "label";
              class = "dots";
              label = "#claude_text{{5000:${bridge} poll claude ${scriptPath "claude"}}}";
            }
          ];
        }

        (streamed "mpris" {
          show_if = "#mpris_shown";
          on_click_left = run "mpris" "toggle";
          on_click_right = run "mpris" "next";
          on_click_middle = run "mpris" "focus";
        })
        # VPN: the toggles live in a popup.
        {
          type = "custom";
          name = "vpn";
          class = "mod";
          tooltip = "#vpn_tip";
          on_click_right = run "vpn" "disconnect-all";
          bar = [
            {
              type = "button";
              label = "󰖂#vpn_text{{15000:${run "vpn" "push"}}}";
              on_click = "popup:toggle";
            }
          ];
          popup = [
            {
              type = "box";
              orientation = "v";
              class = "dropdown";
              widgets =
                lib.imap0 vpnRow vpns
                ++ [(dropRow "drop-row danger" "✕" "disconnect all" (run "vpn" "disconnect-all"))];
            }
          ];
        }
        sep

        (status "bluetooth" 30000 {
          on_click_left = run "tui" "bluetooth";
          on_click_right = run "bluetooth" "toggle";
        })
        (status "network" 5000 {on_click_left = run "tui" "wifi";})

        # The percentage, left of the glyph for a moment after a change, so the
        # glyph stays put. Never on hover. The label only runs the script.
        {
          type = "label";
          label = "{{watch:${scriptPath "volume_level"}}}";
        }
        (volumeModule
          // {
            name = "volume_level";
            format = "{percentage}%";
            mute_format = "{percentage}%";
            show_if = "#volume_level_shown";
            transition_type = "none";
          })
        volumeModule
      ]
      # Battery and backlight, on the hosts that have them, in one group with
      # the volume. The separator after the group is there on every host.
      ++ lib.optionals isNotebook [
        (levelled "battery" {
          type = "battery";
          class = "mod";
          show_icon = false;
          use_default_profiles = false;
          format = lib.last batteryGlyphs;
          profiles =
            lib.listToAttrs (map (b:
                lib.nameValuePair b.name {
                  when = {
                    percent = b.at;
                    charging = false;
                  };
                  format =
                    lib.optionalString (!lib.hasPrefix "level" b.name) "{percentage}% "
                    + builtins.elemAt batteryGlyphs b.glyph;
                })
              batteryBands)
            // {
              charging = {
                when = {
                  percent = 100;
                  charging = true;
                };
                format = "{percentage}% 󰂄";
              };
            };
        })
        # Built-in scroll, 1% a unit: a wheel notch is 1%, and a touchpad,
        # this host's usual input, moves it by the distance swiped.
        (levelled "brightness" {
          type = "brightness";
          class = "mod";
          # The built-in scroll sets the level; these only reread it for the
          # label, once per notch as on the volume.
          on_scroll_up = "${level} brightness";
          on_scroll_down = "${level} brightness";
          smooth_scroll_speed = 10;
          use_default_profiles = false;
          format = "󰃠";
          profiles = {
            low = {
              when = 33;
              format = "󰃞";
            };
            medium = {
              when = 66;
              format = "󰃟";
            };
          };
        })
      ]
      ++ [
        sep
        # The panel: the tray, and the readings the bar keeps to itself
        # while they are fine. A popup hangs off the bar, so opening it moves
        # nothing.
        {
          type = "custom";
          name = "panel";
          bar = [
            {
              type = "button";
              # On the button, not the module: only the button takes the
              # click, and its padding is most of the target.
              class = "handle";
              label = "";
              on_click = "popup:toggle";
            }
          ];
          popup = [
            {
              type = "box";
              orientation = "v";
              class = "dropdown";
              widgets = [
                {
                  type = "tray";
                  icon_size = trayIcon;
                }
                (reading "" "CPU" "cpu" (run "tui" "monitor"))
                (reading "" "Memory" "ram" (run "tui" "monitor"))
                (reading "" "Temperature" "temp" (run "tui" "monitor"))
                (reading "" "Stay awake" "idle" (run "idle" "toggle"))
                (reading "" "Do not disturb" "dnd" (run "dnd" "toggle"))
              ];
            }
          ];
        }

        {
          type = "clock";
          class = "pill";
          format = "%e %b %Y %H:%M";
          disable_popup = true;
          on_click_left = run "tui" "calendar";
        }
        (button "power pill" "" (run "menu" "power"))
      ];
  };

  # The map is a bar of its own on top of the other. Within that one it would
  # be centred between the two ends, which differ in width; a window that is
  # anchored to neither side the compositor centres on the screen. Without an
  # exclusive zone it is placed below the bar, hence the margin.
  mapBar = {
    name = "map-bar";
    inherit (bar) position height;
    anchor_to_edges = false;
    exclusive_zone = false;
    margin.top = -bar.height;
    center = [columnMap];
  };

  # Every ironvar the config reads gets a default, so nothing renders as a
  # literal `#name` before its first push. Read off the generated config
  # rather than listed, so a module added above cannot be missed.
  strings = v:
    if builtins.isString v
    then [v]
    else if builtins.isList v
    then lib.concatMap strings v
    else if builtins.isAttrs v
    then lib.concatMap strings (builtins.attrValues v)
    else [];
  ironvarNames =
    map builtins.head (builtins.filter builtins.isList
      (lib.concatMap (builtins.split "#([a-z0-9_-]+)") (strings [bar mapBar])));

  configFile = {
    ironvar_defaults = lib.genAttrs (lib.unique ironvarNames) (n:
      if lib.any (s: lib.hasSuffix s n) ["_shown"]
      then "false"
      else "");
    # Several bars on one output need `monitors`, which matches by the start
    # of the output's description. The empty string starts them all.
    monitors."" = [bar mapBar];
  };

  # Metrics carried over from the eww bar this replaced: 30px bar, 26px
  # pills, 24px workspace buttons.
  style = with config.scheme; ''
    /* Generated from modules/home-manager/theming/base16-scheme.nix. */
    @define-color base00 #${base00};
    @define-color base02 #${base02};
    @define-color base03 #${base03};
    @define-color base05 #${base05};
    @define-color base08 #${base08};
    @define-color base0A #${base0A};
    @define-color base0B #${base0B};
    @define-color base0F #${base0F};
    @define-color panel_bg alpha(@base00, 0.9);
    @define-color accent_bg alpha(@base0F, 0.9);
    @define-color urgent_bg alpha(@base08, 0.9);

    /* Symbols first, so glyphs present in both come from the symbols font. */
    * {
      all: unset;
      font-family: "Symbols Nerd Font Mono", "JetBrains Mono Nerd Font";
      font-size: 14px;
      color: @base05;
    }

    .background, #bar {
      background-color: transparent;
    }
    #bar {
      padding: 0 2px;
    }

    /* Flat modules, no background. */
    .mod, .tray, .battery {
      padding: 0 5px;
      margin: 0 5px;
      min-height: 26px;
    }
    /* As wide as those, but all of it takes the click. */
    .handle { padding: 0 10px; }

    /* Rounded pills: a 26px pill centred in the 30px bar. ironbar stretches
       every module to the bar's height and GTK CSS has no valign, so the 2px
       above and below is margin. After .mod, which scratchpad and the
       recording badge carry as well. */
    .pill {
      border-radius: 15px;
      padding: 0 10px;
      margin: 2px 5px;
      min-height: 26px;
    }
    /* A picture has no width of its own and would shrink to nothing. */
    #claude picture { min-width: 18px; min-height: 18px; }
    #claude .dots { font-size: 9px; padding-left: 3px; }
    /* `launcher`, not `menu`: GTK4 gives every popover menu the class
       `.menu`, so a launcher named that painted the tray's menus as pills
       and greyed every item at once on hover. */
    .launcher, .clock, .power { background-color: @accent_bg; }

    /* GTK4 places glyphs at fractional advances where GTK3 rounded them to
       whole pixels, so the same string sets slightly wider. Only the clock
       is long enough for it to show: ~6px over its 17 characters. The fix
       proper is the gtk-hint-font-metrics setting, which GTK4 has no CSS
       property for and would change every GTK4 app. */
    .clock label { letter-spacing: -0.4px; }

    .mod:hover, .launcher:hover label, .power:hover label, .clock:hover label {
      color: @base03;
    }

    /* Close to the glyph it belongs to. */
    #volume_level { padding-right: 0; margin-right: 0; }

    .sep {
      padding: 0 2px;
      margin: 0;
      color: @base03;
    }

    #spacer { color: transparent; }
    /* A shadow, not a border: a border would take room from the bar. */
    #spacer.watched { box-shadow: inset 0 2px @base08; }
    #watched { color: @base08; }

    /* On hover a low box around the lines, which is the button's child: the
       button, and what takes the click, stays as tall as the bar. The label is
       taller than the box and reaches out of it. */
    .column { padding: 0 1px; }
    .column > box { margin: 8px 0 11px; padding: 0 3px; min-height: 11px; border-radius: 4px; }
    .column label { margin: -8px 0 -11px; }
    /* For an empty workspace: GTK skips the frame of a window with nothing to
       draw, which would leave the last lines standing. One step of alpha
       counts as something and is not visible. */
    #map-bar #bar { min-width: 20px; background-color: rgba(0, 0, 0, 0.004); }
    .column:hover > box { background-color: @base02; }
    /* A workspace switch, see minimap.nu. The bar's edge cuts the lines off. */
    @keyframes rise-a { 0%, 25% { transform: translateY(30px); opacity: 0; } }
    @keyframes rise-b { 0%, 25% { transform: translateY(30px); opacity: 0; } }
    @keyframes drop-a { 0%, 25% { transform: translateY(-30px); opacity: 0; } }
    @keyframes drop-b { 0%, 25% { transform: translateY(-30px); opacity: 0; } }
    #map.rise-a { animation: rise-a 240ms ease-out; }
    #map.rise-b { animation: rise-b 240ms ease-out; }
    #map.drop-a { animation: drop-a 240ms ease-out; }
    #map.drop-b { animation: drop-b 240ms ease-out; }

    .handle label { color: @base03; }
    .handle:hover label { color: @base05; }

    #screenrec.recording { background-color: @urgent_bg; }
    #scratchpad.open { background-color: @accent_bg; }
    #scratchpad.closed { background-color: @panel_bg; }

    .tray .item { margin: 0 5px; }
    /* `icon_size` as a floor: a GtkPicture's own minimum is 0, and in the
       bar the spacer squeezes both ends to their minimum. */
    .tray .item picture {
      min-width: ${toString trayIcon}px;
      min-height: ${toString trayIcon}px;
    }
    .tray .item:first-child { margin-left: 0; }
    .tray .item:last-child { margin-right: 0; }

    .critical, .critical label { color: @base08; }
    #bluetooth.off, #vpn.disconnected label { color: @base03; }
    .warning, .warning label { color: @base0A; }

    /* 3px: the group is centred around its 24px buttons, like the pills. */
    .workspaces {
      background-color: @panel_bg;
      border-radius: 15px;
      margin: 3px 5px;
    }
    .workspaces .item {
      border-radius: 15px;
      padding: 0 10px;
      min-width: 32px;
      min-height: 24px;
    }
    .workspaces .item:hover { background-color: @base02; }
    .workspaces .item.focused { background-color: @accent_bg; }
    .workspaces .item.urgent { color: @base08; }

    /* The volume mixer's sliders. Padding, not margin, on the scale: a
       press anywhere in it that misses the knob counts as a trough press,
       so the padding is the click target, not just the 4px trough. */
    .popup-volume { min-width: 260px; }
    .popup-volume scale {
      padding: 10px 0;
      min-width: 160px;
    }
    .popup-volume scale trough {
      min-height: 4px;
      border-radius: 2px;
      background-color: @base02;
    }
    .popup-volume scale highlight {
      border-radius: 2px;
      background-color: @base05;
    }
    .popup-volume scale slider {
      min-width: 12px;
      min-height: 12px;
      margin: -4px 0;
      border-radius: 6px;
      background-color: @base0F;
    }
    .popup-volume .btn-mute, .popup-volume dropdown > button {
      border-radius: 6px;
      padding: 4px 8px;
    }
    .popup-volume .btn-mute:hover, .popup-volume dropdown > button:hover {
      background-color: @base02;
    }
    .popup-volume .btn-mute:checked label { color: @base03; }
    .popup-volume .apps-box .title { color: @base03; }


    ${lib.concatMapStringsSep ", " (c: "${c} label") (batteryClasses "critical")} { color: @base08; }
    ${lib.concatMapStringsSep ", " (c: "${c} label") (batteryClasses "warning")} { color: @base0A; }

    /* GTK4 gives the tooltip node `.background` too, and a class outranks
       a bare `tooltip`, so the transparent rule above won wherever this
       sat in the file. */
    tooltip.background {
      background-color: @base00;
      border-radius: 6px;
      padding: 4px 8px;
    }

    /* Popups are not bar text, so they set 13px JetBrains Mono rather than
       the bar's symbols-first 14px. */
    .popup {
      background-color: @base00;
      border-radius: 8px;
      padding: 8px;
      min-width: 180px;
    }
    .popup * {
      font-family: "JetBrains Mono Nerd Font";
      font-size: 13px;
    }
    .drop-row {
      border-radius: 6px;
      padding: 8px;
      margin-bottom: 4px;
    }
    .drop-row.danger { margin-bottom: 0; }
    .drop-row:hover { background-color: @base02; }
    .drop-row .dot { margin-right: 10px; }
    .popup .drop-row.danger label { color: @base08; }
    /* A module's class is on its popup too, so `.handle` dims these. */
    .popup .drop-row label { color: @base05; }
    .popup .drop-row .value {
      margin-left: 10px;
      color: @base03;
    }
    .dropdown .tray { padding-bottom: 6px; }

    /* The tray's menus are GTK4 PopoverMenus, left bare by `all: unset`;
       styled as the VPN popup. Each item is a modelbutton, so hover lights
       one row rather than the whole menu. */
    popover.menu > contents {
      background-color: @base00;
      border-radius: 8px;
      padding: 8px;
      min-width: 180px;
    }
    popover.menu modelbutton {
      border-radius: 6px;
      padding: 8px;
    }
    popover.menu modelbutton:hover { background-color: @base02; }
    popover.menu label {
      font-family: "JetBrains Mono Nerd Font";
      font-size: 13px;
      color: @base05;
    }
    popover.menu modelbutton:disabled label { color: @base03; }
    popover.menu separator {
      min-height: 1px;
      margin: 4px 8px;
      background-color: @base02;
    }
  '';
in {
  home.packages = [
    pkgs.ironbar
    # playerctl backs the mpris module and is handy from a shell.
    pkgs.playerctl
  ];

  # For pruning saves by hand: `ls $env.NIRI_WORKSPACES`.
  programs.nushell.environmentVariables.NIRI_WORKSPACES = workspacesDir;

  xdg.configFile =
    {
      "ironbar/config.json".text = builtins.toJSON configFile;
      "ironbar/style.css".text = style;
    }
    // lib.mapAttrs' (n: vars:
      lib.nameValuePair "ironbar/scripts/${n}" {
        source = script n vars;
      })
    scripts;

  systemd.user.services.ironbar = {
    Unit = {
      Description = "ironbar";
      PartOf = ["graphical-session.target"];
      # graphical-session.target is named explicitly, not left implicit: a
      # target orders itself after everything it wants, and with WantedBy
      # alone that ordering can form a cycle systemd breaks by dropping
      # whichever job it likes.
      After = ["graphical-session.target"];
      # Without a compositor there is nothing to draw on, and the unit would
      # restart-loop until it hit the start limit.
      ConditionEnvironment = "WAYLAND_DISPLAY";
      # The CSS hot-reloads, the config does not, and home-manager restarts
      # only units whose own definition changed. Listing the config's paths
      # makes a config change a unit change. Derived from xdg.configFile so a
      # script added above joins without being remembered.
      X-Restart-Triggers =
        map (f: toString f.source)
        (lib.attrValues
          (lib.filterAttrs (n: _: lib.hasPrefix "ironbar/" n) config.xdg.configFile));
    };
    Service = {
      ExecStart = "${pkgs.ironbar}/bin/ironbar";
      # The scratchpad popup spawns a terminal that inherits this directory,
      # so zellij opens in $HOME rather than wherever the unit started.
      WorkingDirectory = config.home.homeDirectory;
      # Everything the bar launches (sieb's drun, the scratchpad terminal)
      # inherits this unit's environment, which is systemd's, not niri's:
      # without these it has no DISPLAY for X11 apps and the plain
      # XDG_CURRENT_DESKTOP that leaves Electron on the basic keyring. Taken
      # from niri's own block so the two cannot drift.
      Environment =
        lib.mapAttrsToList (n: v: "${n}=${v}")
        (lib.filterAttrs (_: v: v != null) config.wayland.windowManager.niri.settings.environment);
      Restart = "on-failure";
    };
    Install.WantedBy = ["graphical-session.target"];
  };

  systemd.user.services.battery = lib.mkIf isNotebook {
    Unit = {
      Description = "Low battery notifications";
      After = ["graphical-session.target"];
      PartOf = ["graphical-session.target"];
    };
    Service = {
      # The store path, so a changed script restarts the unit.
      ExecStart = "${script "battery" scripts.battery}";
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = ["graphical-session.target"];
  };
}
