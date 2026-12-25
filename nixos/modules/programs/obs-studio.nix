{
  pkgs,
  lib,
  config,
  utils,
  ...
}:

let
  cfg = config.programs.obs-studio;

  # Contents by path in ~/.config/obs-studio
  files = lib.filterAttrs (_: content: content != { }) (
    {
      "global.ini" = cfg.settings.global;
      "user.ini" = cfg.settings.user;
    }
    // lib.concatMapAttrs (
      name:
      lib.mapAttrs' (
        file:
        lib.nameValuePair "basic/profiles/${name}/${file}.${if file == "basic" then "ini" else "json"}"
      )
    ) cfg.settings.profiles
    // lib.mapAttrs' (name: lib.nameValuePair "basic/scenes/${name}.json") cfg.settings.scenes
    // lib.concatMapAttrs (
      plugin: lib.mapAttrs' (file: lib.nameValuePair "plugin_config/${plugin}/${file}.json")
    ) cfg.settings.plugins
  );

  # Run before each start, as OBS replaces its files (even links) when it saves
  writeSettings = pkgs.writeShellApplication {
    name = "obs-studio-write-settings";
    runtimeInputs = with pkgs; [
      coreutils
      crudini
      jq
    ];
    checkPhase = "";
    text = ''
      umask 077
      dir=''${XDG_CONFIG_HOME:-$HOME/.config}/obs-studio
      mkdir -p "$dir"
      cd "$dir"
      ${utils.genJqSecretsReplacementSnippet files ".nix.json"}
      jq -r 'keys[]' .nix.json | while read -r file; do
        mkdir -p "$(dirname "$file")"
        [[ ! -e $file ]] || cp --update=none "$file" "$file.pre-nix"
        ${lib.optionalString (!cfg.mutableSettings) ''rm -f "$file"''}
        touch "$file"
        if [[ $file == *.ini ]]; then
          jq -r --arg file "$file" '.[$file] | to_entries[] | "[\(.key)]", (.value | to_entries[] | "\(.key)=\(.value)")' .nix.json |
            crudini --ini-options=nospace --merge "$file"
        else
          jq --arg file "$file" --slurpfile old "$file" '($old[0] // {}) * .[$file]' .nix.json > .new.json
          mv .new.json "$file"
        fi
      done
      rm .nix.json
    '';
  };
in
{
  options.programs.obs-studio = {
    enable = lib.mkEnableOption "OBS Studio, free and open source software for video recording and live streaming";

    package = lib.mkPackageOption pkgs "obs-studio" {
      nullable = true;
    };

    finalPackage = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      visible = false;
      readOnly = true;
      description = "Resulting customized OBS Studio package.";
    };

    plugins = lib.mkOption {
      type = with lib.types; coercedTo (listOf package) lib.const (functionTo (listOf package));
      default = [ ];
      example = lib.literalExpression "with pkgs.obs-studio-plugins; [ wlrobs ]";
      description = ''
        OBS plugins. Use a function, `plugins: [ plugins.wlrobs ]`, to get them
        built against a custom {option}`package`.
      '';
    };

    settings = lib.mkOption {
      type = lib.types.submodule {
        options = lib.genAttrs [ "global" "user" "profiles" "scenes" "plugins" ] (
          name:
          lib.mkOption {
            type = lib.types.attrsOf (pkgs.formats.json { }).type;
            default = { };
            description = "OBS ${name} settings.";
          }
        );
      };
      default = { };
      example = {
        user.Basic.Profile = "Streaming";
        profiles.Streaming = {
          basic.Video.FPSCommon = 60;
          service.settings.key._secret = "/run/secrets/stream-key";
        };
        scenes.Desk.sources = [
          {
            name = "Screen";
            id = "pipewire-screen-capture-source";
          }
        ];
        plugins.obs-websocket.config.server_enabled = true;
      };
      description = ''
        Settings to write to {file}`~/.config/obs-studio` when OBS starts, in
        OBS's own format. Set `_secret` to a path to read a value from a file.
      '';
    };

    mutableSettings = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Whether to keep changes made in OBS to undeclared settings.";
    };

    enableVirtualCamera = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Installs and sets up the v4l2loopback kernel module, necessary for OBS
        to start a virtual camera.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.package == null -> files == { } && cfg.plugins pkgs.obs-studio-plugins == [ ];
        message = "programs.obs-studio: plugins and settings need a package.";
      }
    ];

    programs.obs-studio.finalPackage =
      let
        package =
          if cfg.package == null || cfg.plugins pkgs.obs-studio-plugins == [ ] then
            cfg.package
          else
            cfg.package.withPlugins cfg.plugins;
      in
      if package == null || files == { } then
        package
      else
        pkgs.symlinkJoin {
          inherit (package) name meta passthru;
          paths = [ package ];
          nativeBuildInputs = [ pkgs.makeWrapper ];
          postBuild = ''
            wrapProgram $out/bin/obs --run "${lib.getExe writeSettings} || true"
          '';
        };

    environment.systemPackages = lib.optional (cfg.finalPackage != null) cfg.finalPackage;

    boot = lib.mkIf cfg.enableVirtualCamera {
      kernelModules = [ "v4l2loopback" ];
      extraModulePackages = [ config.boot.kernelPackages.v4l2loopback ];

      extraModprobeConfig = ''
        options v4l2loopback devices=1 video_nr=1 card_label="OBS Cam" exclusive_caps=1
      '';
    };

    security.polkit.enable = lib.mkIf cfg.enableVirtualCamera true;
  };

  meta = {
    maintainers = with lib.maintainers; [
      CaptainJawZ
      GaetanLepage
      mistyttm
    ];
    teams = [ lib.teams.obs ];
  };
}
