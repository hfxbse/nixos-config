{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.opencode;
  hostPkgs = pkgs;

  openCodePassword = "dummy";
in
{
  options.opencode = {
    port = lib.mkOption {
      type = lib.types.ints.between 1 65535;
      default = 4096;
    };

    microvm = lib.mkOption {
      type = lib.types.path;
    };

    runScript = lib.mkOption {
      type = lib.types.package;
    };

    client.package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.opencode;
    };

    server = {
      useHostCache = lib.mkEnableOption { } // {
        default = true;
      };

      useHostConfig = lib.mkEnableOption { } // {
        default = true;
      };

      shell = lib.mkOption {
        type = lib.types.functionTo lib.types.package;
        default = pkgs: pkgs.bashInteractive;
      };

      package = lib.mkOption {
        type = lib.types.functionTo lib.types.package;
        default = pkgs: pkgs.opencode;
      };

      path = lib.mkOption {
        type = lib.types.functionTo (lib.types.listOf lib.types.package);
        default =
          pkgs: with pkgs; [
            git
            curl
            nix
          ];
      };
    };
  };

  config.opencode.runScript =
    let
      opencode-vm-hostname = "opencode-server";
      opencode-vm-home = "/var/lib/opencode";
      opencode-vm-work-dir = "${opencode-vm-home}/project";

      opencode-dir-config = ".config/opencode";
      opencode-dir-cache = ".cache/opencode";
      opencode-redirects-dir = ".opencode-server";
      opencode-redirect-cache = "${opencode-redirects-dir}/cache";
      opencode-redirect-config = "${opencode-redirects-dir}/config";

      opencode-server =
        (lib.nixosSystem {
          system = with pkgs.stdenv.hostPlatform; if isDarwin then "aarch64-linux" else system;
          modules = [
            cfg.microvm
            ({ config, pkgs, ... }: {
              programs.git = {
                enable = true;
                config.safe.directory = [
                  opencode-vm-work-dir
                  "${opencode-vm-work-dir}/*"
                ];
              };

              users.groups.opencode = { };
              users.users = {
                root.password = "root";
                opencode = {
                  isSystemUser = true;
                  createHome = true;
                  home = opencode-vm-home;
                  group = "opencode";
                  shell = cfg.server.shell pkgs;
                };
              };

              systemd.services.opencode = {
                wantedBy = [ "multi-user.target" ];
                path = [ (cfg.server.shell pkgs) ] ++ cfg.server.path pkgs;
                environment.OPENCODE_PASSWORD = openCodePassword;
                serviceConfig =
                  let
                    opencode = cfg.server.package pkgs;
                    v1 = lib.versionOlder opencode.version "2.0.0";
                  in
                  {
                    User = "opencode";
                    Group = "opencode";
                    ReadWritePaths = "/nix";
                    Restart = "always";
                    RestartSec = 2;
                    StandardError = "journal+console";
                    StandardOutput = "journal+console";
                    StateDirectory = "opencode";
                    WorkingDirectory = opencode-vm-work-dir;
                    # Needed to access project files.
                    # The VM user UID and GID does not match that of the user on the host system
                    # Dynamically matching them seems impractical without impure evaluation of the Nix expression
                    AmbientCapabilities = "CAP_DAC_OVERRIDE";
                    CapabilityBoundingSet = "CAP_DAC_OVERRIDE";
                    NoNewPrivileges = true;

                    ExecStart = " ${lib.getExe opencode} ${
                       if v1 then "web --log-level DEBUG" else "serve --log-level debug"
                     } --print-logs --port ${toString cfg.port} --hostname [::]";

                    # Hardening
                    PrivateTmp = true;
                    ProtectSystem = "strict";
                    ProtectHome = "read-only";
                  };
              };

              networking.firewall.allowedTCPPorts = [ cfg.port ];
              services.qemuGuest.enable = true;

              networking.hostName = opencode-vm-hostname;
              microvm = {
                mem = 4096;
                balloon = true;
                deflateOnOOM = true;
                socket = ".${config.networking.hostName}.monitor.sock";

                vmHostPackages = hostPkgs;
                hypervisor = "qemu";
                qemu.extraArgs = [
                  "-nographic"
                  "-chardev"
                  "socket,id=qga0,path=.${config.networking.hostName}.guest-agent.sock,server=on,wait=off"
                  "-device"
                  "virtio-serial"
                  "-device"
                  "virtserialport,chardev=qga0,name=org.qemu.guest_agent.0"
                ];

                interfaces = [
                  {
                    type = "user";
                    id = "eth0";
                    mac = "02:00:00:00:00:01";
                  }
                ];
                forwardPorts = [
                  {
                    from = "host";
                    host.port = cfg.port;
                    guest.port = cfg.port;
                  }
                ];
                shares =
                  map (share: lib.recursiveUpdate share { proto = "9p"; }) [
                    {
                      tag = "ro-store";
                      source = "/nix/store";
                      mountPoint = "/nix/.ro-store";
                      readOnly = true;
                    }
                    {
                      tag = "project-dir";
                      source = ".";
                      mountPoint = opencode-vm-work-dir;
                    }
                  ]
                  ++ lib.optional cfg.server.useHostCache {
                    tag = "opencode-cache";
                    source = opencode-redirect-cache;
                    mountPoint = "${opencode-vm-home}/${opencode-dir-cache}";
                  }
                  ++ lib.optional cfg.server.useHostConfig {
                    tag = "opencode-config";
                    source = opencode-redirect-config;
                    mountPoint = "/etc/opencode";
                    readOnly = true;
                  };

                writableStoreOverlay = "/nix/.rw-store";
              };

              system.stateVersion = "26.11";
            })
          ];
        }).config.microvm.declaredRunner;
    in
    pkgs.writeShellScriptBin "opencode" ''
      set -Eeuo pipefail

      function cleanup {
        echo "Stopping the OpenCode server VM..."
        kill "$SERVER_PID" > /dev/null 2>&1 || true
        wait "$SERVER_PID" || true
        rm -r "${opencode-redirects-dir}"
        echo "OpenCode Server stopped."
      }
      trap cleanup EXIT

      # Workaround as this gets put inside a literal string
      # Meaning $HOME or ~ do not expand when the VM starts
      mkdir -p "${opencode-redirects-dir}"
      ${lib.concatMapStrings
        ({ source, target }: ''
          ln -sf "$HOME/${source}" "${target}"
        '')
        [
          {
            source = opencode-dir-cache;
            target = opencode-redirect-cache;
          }
          {
            source = opencode-dir-config;
            target = opencode-redirect-config;
          }
        ]
      }

      echo "Starting the OpenCode server VM..."
      ${lib.getExe opencode-server} > /dev/null 2>&1 &
      SERVER_PID="$!"

      ${lib.getExe pkgs.curl} \
          -sSf \
          --max-time 2 \
          --retry 30 \
          --retry-connrefused \
          --retry-delay 1 \
          http://127.0.0.1:${toString cfg.port}/ > /dev/null

      echo "OpenCode server starting up..."
      sleep 5
      echo "Successfully started OpenCode server"

      # Redirect links containing the absolute project path on disk to the VM working directory
      PWD_PARENT=$(dirname "$PWD")
      GUEST_MSG=$(${lib.getExe pkgs.jq} -cn \
        --arg pwd "$PWD" \
        --arg pwd_parent "$PWD_PARENT" \
        '{
          "execute": "guest-exec",
          "arguments": {
            "path": "/bin/sh",
            "arg": [
              "-c",
              ("mkdir -p " + ($pwd_parent | @sh) + " && ln -snf /var/lib/opencode/project " + ($pwd | @sh))
            ]
          }
        }')

      echo "$GUEST_MSG" | ${lib.getExe pkgs.socat} \
          -t2 - \
          UNIX-CONNECT:".${opencode-vm-hostname}.guest-agent.sock"

      OPENCODE_PASSWORD="${openCodePassword}" ${lib.getExe cfg.client.package} \
          --server http://localhost:${toString cfg.port} \
          "$@"
    '';
}
