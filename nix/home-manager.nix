self:
{
  config,
  options,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.moqs;

  # A setting, or the file it's read from at runtime instead ("urlFile" for "url").
  fromFile =
    name: value: file:
    if file != null then { "${name}File" = file; } else { ${name} = value; };

  # The panels read these JSON files next to shell.qml.
  settings =
    login: extra:
    builtins.toJSON (
      fromFile "url" login.url login.urlFile
      // fromFile "username" login.username login.usernameFile
      // {
        passwordCommand =
          if login.passwordCommand != null then
            login.passwordCommand
          else
            "cat ${lib.escapeShellArg login.passwordFile}";
      }
      // extra
    );

  # Where ~/.config/quickshell leads: launch.sh points it at what runs.
  current = "${config.xdg.cacheHome}/moqs/current";

  shell = pkgs.runCommand "moqs-config" { } ''
    cp -r ${self.packages.${pkgs.stdenv.hostPlatform.system}.default} $out
    chmod -R u+w $out
    cp ${
      pkgs.writeText "settings.json" (
        builtins.toJSON (
          {
            inherit (cfg) dragToOpen;
            launcher.search = cfg.launcher.searchEngine;
            lock.pam = cfg.lock.pamService;
            updates = lib.filterAttrs (_: v: v != null) { inherit (cfg.updates) flake host; };
            capture.ocr = cfg.capture.ocrLanguages;
          }
          // lib.optionalAttrs (cfg.themeFolder != null) { inherit (cfg) themeFolder; }
          // lib.optionalAttrs (cfg.wallpaper != null) { inherit (cfg) wallpaper; }
          // lib.optionalAttrs (cfg.vocab.server != null || cfg.vocab.tokenFile != null || cfg.vocab.tokenCommand != null) {
            vocab =
              lib.optionalAttrs (cfg.vocab.server != null) { inherit (cfg.vocab) server; }
            // lib.optionalAttrs (cfg.vocab.tokenCommand != null) { inherit (cfg.vocab) tokenCommand; }
            // lib.optionalAttrs (cfg.vocab.tokenFile != null) {
              tokenCommand = "cat ${lib.escapeShellArg cfg.vocab.tokenFile}";
            };
          }
        )
      )
    } $out/settings.json
    cp ${
      pkgs.writeText "airdrop.json" (
        builtins.toJSON (
          { inherit (cfg.airdrop) localsend; }
          // lib.optionalAttrs (cfg.airdrop.name != null) { inherit (cfg.airdrop) name; }
        )
      )
    } $out/airdrop.json
    ${lib.optionalString cfg.music.enable ''
      cp ${
        pkgs.writeText "music.json" (
          builtins.toJSON (
            {
              inherit (cfg.music) url;
              tokenCommand =
                if cfg.music.tokenCommand != null then
                  cfg.music.tokenCommand
                else
                  "cat ${lib.escapeShellArg cfg.music.tokenFile}";
            }
            // lib.optionalAttrs (cfg.music.name != null) { inherit (cfg.music) name; }
          )
        )
      } $out/music.json
      ln -s ${pkgs.callPackage ./music-python.nix { }} $out/music-python
    ''}
    ${lib.optionalString cfg.matrix.enable ''
      cp ${pkgs.writeText "matrix.json" (settings cfg.matrix { })} $out/matrix.json
    ''}
    ${lib.optionalString cfg.school.enable ''
      cp ${
        pkgs.writeText "school.json" (
          builtins.toJSON (
            {
              inherit (cfg.school) url cancelledRooms subjects;
              tokenCommand =
                if cfg.school.tokenCommand != null then
                  cfg.school.tokenCommand
                else
                  "cat ${lib.escapeShellArg cfg.school.tokenFile}";
            }
          )
        )
      } $out/school.json
    ''}
    ${lib.optionalString cfg.hass.enable ''
      cp ${
        pkgs.writeText "hass.json" (
          builtins.toJSON {
            inherit (cfg.hass) url sections;
            tokenCommand =
              if cfg.hass.tokenCommand != null then
                cfg.hass.tokenCommand
              else
                "cat ${lib.escapeShellArg cfg.hass.tokenFile}";
          }
        )
      } $out/hass.json
    ''}
    ${lib.optionalString cfg.ai.enable ''
      cp ${
        pkgs.writeText "ai.json" (
          builtins.toJSON (
            {
              inherit (cfg.ai)
                url
                model
                language
                prepareModel
                ;
            }
            // lib.optionalAttrs (cfg.ai.apiKeyCommand != null) { inherit (cfg.ai) apiKeyCommand; }
            // lib.optionalAttrs (cfg.ai.apiKeyFile != null) {
              apiKeyCommand = "cat ${lib.escapeShellArg cfg.ai.apiKeyFile}";
            }
          )
        )
      } $out/ai.json
    ''}
    ${lib.optionalString cfg.weather.enable ''
      cp ${
        pkgs.writeText "weather.json" (
          builtins.toJSON (fromFile "location" cfg.weather.location cfg.weather.locationFile)
        )
      } $out/weather.json
    ''}
  '';

  # Exactly one of a setting and its file: "username" or "usernameFile".
  oneOf =
    path: name: value: file: {
      assertion = (value != "") != (file != null);
      message = "services.moqs.${path}: set exactly one of ${name} or ${name}File.";
    };

  loginAssertions =
    name: login:
    lib.optionals login.enable [
      {
        assertion = (login.passwordFile == null) != (login.passwordCommand == null);
        message = "services.moqs.${name}: set exactly one of passwordFile or passwordCommand.";
      }
      (oneOf name "username" login.username login.usernameFile)
    ];
in
{
  # Renamed from vocab.aids and then vocab.mnemonics; the old names still work, with a warning.
  imports = [
    (lib.mkRenamedOptionModule [ "services" "moqs" "vocab" "aids" ] [ "services" "moqs" "ai" ])
    (lib.mkRenamedOptionModule [ "services" "moqs" "vocab" "mnemonics" ] [ "services" "moqs" "ai" ])
    # Navidrome is one of Music Assistant's sources now.
    (lib.mkRemovedOptionModule [ "services" "moqs" "navidrome" ] "The music panel is a Music Assistant client now: add Navidrome there as a music source (OpenSubsonic), and set services.moqs.music (enable, url, tokenFile or tokenCommand).")
    # The timetable comes from the class dashboard now, not from WebUntis.
    (lib.mkRemovedOptionModule [ "services" "moqs" "webuntis" ] "The timetable and homework come from the class dashboard (klas.tilt.mn) now: set services.moqs.school (enable, tokenFile or tokenCommand; cancelledRooms, subjects with `subject` in place of `untis`). Your own homework lives on the site too now.")
  ];

  options.services.moqs = import ./options.nix { inherit lib; } // {
    # The login screen is system-wide and lives in the NixOS module; this only catches it
    # being set here by mistake.
    greeter = lib.mkOption {
      type = lib.types.attrsOf lib.types.anything;
      default = { };
      visible = false;
    };
  };

  # Imported as a NixOS module by mistake, this would fail with confusing errors about
  # systemd.user.services; say what to do instead.
  config =
    if !(options ? home) then
      throw "moqs: homeManagerModules.default is a Home Manager module. In a NixOS configuration, import moqs.nixosModules.default and set services.moqs.user instead."
    else
      lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = cfg.greeter == { };
            message = "services.moqs.greeter is the login screen, which is system-wide: set it in your NixOS configuration (with nixosModules.default), not in Home Manager.";
          }
        ]
          ++ loginAssertions "matrix" cfg.matrix
          ++ lib.optionals cfg.music.enable [
            {
              assertion = cfg.music.url != "";
              message = "services.moqs.music: set url to Music Assistant's address.";
            }
            {
              assertion = (cfg.music.tokenFile == null) != (cfg.music.tokenCommand == null);
              message = "services.moqs.music: set exactly one of tokenFile or tokenCommand.";
            }
          ]
          ++ [
            {
              assertion = lib.hasInfix "%s" cfg.launcher.searchEngine;
              message = "services.moqs.launcher.searchEngine must contain %s, where the query goes.";
            }
          ]
          ++ lib.optional cfg.hass.enable {
            assertion = (cfg.hass.tokenFile == null) != (cfg.hass.tokenCommand == null);
            message = "services.moqs.hass: set exactly one of tokenFile or tokenCommand.";
          }
          ++ lib.optional cfg.school.enable {
            assertion = (cfg.school.tokenFile == null) != (cfg.school.tokenCommand == null);
            message = "services.moqs.school: set exactly one of tokenFile or tokenCommand.";
          }
          ++ lib.optional cfg.weather.enable (oneOf "weather" "location" cfg.weather.location cfg.weather.locationFile)
          ++ lib.optional cfg.ai.enable {
            assertion = cfg.ai.apiKeyFile == null || cfg.ai.apiKeyCommand == null;
            message = "services.moqs.ai: set at most one of apiKeyFile or apiKeyCommand.";
          };

        programs.quickshell = {
          enable = true;
          systemd = {
            enable = true;
            target = cfg.systemdTarget;
          };
        };

        # A link that launch.sh points at the shell's files or a theme's copy of them (see
        # below), so the default config, which `qs ipc call …` talks to, is whichever runs.
        xdg.configFile."quickshell".source = config.lib.file.mkOutOfStoreSymlink current;

        # The running shell keeps the files it started from when a rebuild repoints the
        # symlink above, so restart it whenever the shell changes. X-Restart-Triggers
        # changes the unit, and Home Manager restarts changed units on activation.
        systemd.user.services.quickshell.Unit.X-Restart-Triggers = [ "${shell}" ];

        # Started through launch.sh, which runs it in the theme picked in the control centre.
        systemd.user.services.quickshell.Service.ExecStart = lib.mkForce "${pkgs.runtimeShell} ${shell}/launch.sh ${lib.getExe config.programs.quickshell.package} ${shell} ${current}";

        # Programs the shell runs.
        home.packages =
          with pkgs;
          [
            brightnessctl
            cava
            cliphist
            curl
            grim
            hyprsunset
            libnotify
            (tesseract.override { enableLanguages = cfg.capture.ocrLanguages; })
            wf-recorder
            zenity
            wl-clipboard
            xdg-utils
          ]
          ++ lib.optional cfg.matrix.enable gomuks-web;

        systemd.user.services.gomuks-web = lib.mkIf (cfg.matrix.enable && cfg.matrix.gomuks.enable) {
          Unit = {
            Description = "gomuks web, the Matrix backend for moqs";
            After = [ "network-online.target" ];
          };
          Service = {
            ExecStart = lib.getExe' pkgs.gomuks-web "gomuks-web";
            Restart = "on-failure";
            RestartSec = 5;
          };
          Install.WantedBy = [ "default.target" ];
        };
      };
}
