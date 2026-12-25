{ ... }:

let
  declarative =
    { pkgs, ... }:
    {
      imports = [
        ./common/x11.nix
        ./common/user-account.nix
      ];

      environment.systemPackages = [ pkgs.jq ];
      environment.etc.secret.text = "hunter2";

      programs.obs-studio = {
        enable = true;
        plugins = plugins: [ plugins.obs-vkcapture ];
        settings = {
          global.General.MaxLogs = 5;
          user = {
            General.FirstRun = true;
            Basic = {
              Profile = "My Profile";
              SceneCollection = "Desk";
            };
          };
          profiles."My Profile" = {
            basic.Video = {
              BaseCX = 1280;
              BaseCY = 720;
            };
            service = {
              type = "rtmp_custom";
              settings = {
                server = "rtmp://localhost/live";
                key._secret = "/etc/secret";
              };
            };
          };
          scenes.Desk = {
            version = 2;
            current_scene = "Main";
            DesktopAudioDevice1 = {
              name = "Desktop Audio";
              id = "pulse_output_capture";
            };
            sources = [
              {
                name = "Background";
                id = "color_source_v3";
                volume = 0.5;
                filters = [
                  {
                    name = "Crop";
                    id = "crop_filter";
                    settings.left = 10;
                  }
                ];
              }
              {
                name = "Break";
                id = "scene";
              }
              {
                name = "Main";
                id = "scene";
                settings.items =
                  map
                    (name: {
                      inherit name;
                      visible = true;
                      pos.x = 100;
                      scale = {
                        x = 0.5;
                        y = 1;
                      };
                    })
                    [
                      "Break"
                      "Background"
                    ];
              }
            ];
          };
          plugins.obs-websocket.config = {
            server_port = 4466;
            server_password._secret = "/etc/secret";
          };
        };
      };
    };
in
{
  name = "obs-studio";

  nodes.machine =
    { pkgs, ... }:
    {
      imports = [
        ./common/x11.nix
        ./common/user-account.nix
      ];

      programs.obs-studio = {
        enable = true;
        plugins = with pkgs.obs-studio-plugins; [
          wlrobs
          obs-vkcapture
        ];
        enableVirtualCamera = true;
      };
    };

  nodes.readonly = declarative;
  nodes.mutable = {
    imports = [ declarative ];
    programs.obs-studio.mutableSettings = true;
  };

  testScript = ''
    start_all()

    machine.wait_for_x()
    machine.succeed("obs --version")

    # virtual camera tests
    machine.succeed("lsmod | grep v4l2loopback")
    machine.succeed("ls /dev/video1")
    machine.succeed("obs --startvirtualcam >&2 &")
    machine.wait_for_window("OBS")
    machine.sleep(5)

    # test plugins
    machine.succeed("which obs-vkcapture")

    # declarative configuration
    config = "/root/.config/obs-studio"
    profile = f"'{config}/basic/profiles/My Profile/basic.ini'"

    def run_obs(node):
        node.succeed("obs >/tmp/obs.log 2>&1 &")
        node.wait_until_succeeds("grep \"Switched to scene 'Main'\" /tmp/obs.log")
        node.wait_for_window("Profile: My Profile - Scenes: Desk")
        # OBS saves its configuration when it exits
        node.succeed("pkill -INT -x .obs-wrapped")
        node.wait_until_fails("pgrep -x .obs-wrapped")
        node.succeed("grep 'base resolution: *1280x720' /tmp/obs.log")

    for node in [readonly, mutable]:
        node.wait_for_x()
        node.succeed("which obs-vkcapture")
        run_obs(node)
        node.succeed(
            f"grep MaxLogs=5 {config}/global.ini",
            f"jq -e '.settings.key == \"hunter2\"' {config}/basic/profiles/*/service.json",
            f"jq -e '.server_port == 4466 and .server_password == \"hunter2\"' {config}/plugin_config/obs-websocket/config.json",
        )
        # What OBS loaded from the scene collection, and saved again
        node.succeed(
            "grep \"Loaded global audio device.*'Desktop Audio'\" /tmp/obs.log",
            f"jq -e '.sources[] | select(.name == \"Background\") | .volume == 0.5 and .filters[0].settings.left == 10' {config}/basic/scenes/Desk.json",
            f"jq -e '.sources[] | select(.name == \"Main\") | .settings.items | length == 2 and (.[1] | .visible and .pos == {{x: 100, y: 0}} and .scale == {{x: 0.5, y: 1}} and .id > 0) and (map(.id) | unique | length == 2)' {config}/basic/scenes/Desk.json",
        )
        # Change a declared and an undeclared setting
        node.succeed(f"sed -i 's/^BaseCX=.*/BaseCX=1000/; /^\\[Output\\]/d' {profile}")
        node.succeed(f"printf '\n[Output]\nDelaySec=42\n' >> {profile}")
        run_obs(node)

    mutable.succeed(f"grep DelaySec=42 {profile}")
    readonly.fail(f"grep DelaySec=42 {profile}")
  '';
}
