{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.opencode;
in
{
  options.opencode = {
    runScript = lib.mkOption {
      type = lib.types.package;
    };

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.opencode;
    };
  };

  config.opencode.runScript =
    let
      inherit (pkgs.stdenv.hostPlatform) isDarwin;

      jq = lib.getExe pkgs.jq;
      opencode = lib.getExe cfg.package;
      shell-shim = pkgs.writeShellScriptBin "shell-shim" ''
        mkdir -p "${srtTmp}"
        export JAVA_TOOL_OPTIONS="-Djava.io.tmpdir=$FAKE_TMP $JAVA_TOOL_OPTIONS"
        ${lib.getExe pkgs.sandbox-runtime} --settings $SANDBOX_SHELL_SANDBOX_CONFIG -- "$USER_SHELL" "$@"
      '';

      readAllowEntries =
        file:
        lib.pipe file [
          lib.readFile
          (lib.splitString "\n")
          (lib.filter (line: line != "" && !(lib.hasPrefix "#" line)))
        ];
      writeJson = name: attrs: pkgs.writeText name (toString (lib.toJSON attrs));

      # Hard-coded value of srt, those mfs
      srtTmp = "/tmp/claude";
      rwPaths = [
        srtTmp
      ]
      ++ readAllowEntries ./allow-lists/paths-rw.txt
      ++ lib.optionals isDarwin (
        [ "/private${srtTmp}" ] ++ readAllowEntries ./allow-lists/paths-rw-darwin-extra.txt
      );
      baseSandboxConfig = writeJson "srt-settings.json" {
        javaAgentJarPath = "${pkgs.sandbox-runtime}/lib/node_modules/@anthropic-ai/sandbox-runtime/vendor/srt-proxy-agent.jar";
        filesystem = {
          allowRead = [
            srtTmp
          ]
          ++ readAllowEntries ./allow-lists/paths-ro.txt
          ++ readAllowEntries ./allow-lists/paths-rw.txt
          ++ lib.optionals isDarwin (
            [ "/private${srtTmp}" ]
            ++ readAllowEntries ./allow-lists/paths-ro-darwin-extra.txt
            ++ readAllowEntries ./allow-lists/paths-rw-darwin-extra.txt
          );
          allowWrite = rwPaths;
          denyRead = [ "/" ];
          denyWrite = [ ];
        };

        network = {
          allowedDomains = readAllowEntries ./allow-lists/domains.txt;
          deniedDomains = [ ];
          allowLocalBinding = true;
          allowUnixSockets = lib.optionals isDarwin [
            # Required for the JVM to attach to itself
            # Used by Mockito for example
            "/var/folders"
            "/private/var/folders"
          ];
        };
      };
    in
    pkgs.writeShellScriptBin "opencode" ''
      set -Eeuo pipefail
      PROJECT_DIR=$(readlink -f "$PWD")

      # Needs read and write permission to the `.git` directory for git to work
      function git_root_or_project_dir {
        local root
        root=$(git rev-parse "$@" 2>/dev/null)
        if [ -n "$root" ]; then
          printf '%s/.git\n' "$(readlink -f "$root")"
        else
          printf '%s\n' "$PROJECT_DIR"
        fi
      }

      GIT_ROOT=$(git_root_or_project_dir --show-toplevel)
      GIT_SUB_ROOT=$(git_root_or_project_dir --show-superproject-working-tree)

      RW_PATHS=("$PROJECT_DIR" "$GIT_ROOT" "$HOME/.nix-profile")
      if [ "$GIT_SUB_ROOT" != "$PROJECT_DIR" ]; then
          RW_PATHS+=("$GIT_SUB_ROOT")
      fi

      # In case of git worktrees
      GIT_COMMON="$(readlink -f "$(git rev-parse --git-common-dir 2>/dev/null || echo "$PROJECT_DIR")")"
      if [ "$GIT_COMMON" != "$PROJECT_DIR" ]; then
          RW_PATHS+=("$GIT_COMMON"/{objects,refs,packed-refs,config,hooks,info,branches,remotes,logs,shallow,worktrees,modules,description,lost-found})
      fi

      RO_PATHS=("''${RW_PATHS[@]}")
      RO_PATHS+=("$HOME/.config/git")
      if [ "$GIT_ROOT" != "$PROJECT_DIR" ]; then
          RO_PATHS+=("$(dirname "$GIT_ROOT")")
      fi

      export FAKE_TMP="$(mktemp -d)"
      real_path_fake_tmp="$(readlink -f "$FAKE_TMP")"
      RO_PATHS+=("$FAKE_TMP" "$real_path_fake_tmp")
      RW_PATHS+=("$FAKE_TMP" "$real_path_fake_tmp")

      function json_array_push {
        local file=$1 path=$2 mode=$3 vals updated
        shift 3
        vals=$(${jq} -nc --arg m "$mode" '
            $ARGS.positional
            | if $m == "json" then map(fromjson)
              elif $m == "string" then .
              else error("bad mode: \($m)") end' --args -- "$@") || return
        updated=$(jq --arg p "$path" --argjson v "$vals" '
            ($p | ltrimstr(".") | split(".")) as $k
            | setpath($k; (getpath($k) // []) + $v)' "$file") || return
        echo "$updated" > "$file"
      }

      function opencode_push_permissions {
        local file=$1 action=$2 effect=$3
        shift 3
        for path in "$@"; do
          json="$(${jq} -nc --arg a "$action" --arg p "$path" --arg e "$effect" '{action: $a, resource: $p, effect: $e}')"
          json_array_push $file ".permissions" "json" "$json"
        done
      }

      export OPENCODE_CONFIG=$(mktemp)
      cat ${
        writeJson "opencode-config.json" {
          shell = lib.getExe shell-shim;
          permissions = [
            {
              action = "read";
              resource = "/*";
              effect = "deny";
            }
            {
              action = "edit";
              resource = "/*";
              effect = "deny";
            }
            {
              action = "external_directory";
              resource = "/*";
              effect = "deny";
            }
          ];
        }
      } > $OPENCODE_CONFIG
      opencode_push_permissions $OPENCODE_CONFIG "read" "allow" "''${RO_PATHS[@]}"
      opencode_push_permissions $OPENCODE_CONFIG "edit" "allow" "''${RW_PATHS[@]}"
      opencode_push_permissions $OPENCODE_CONFIG "external_directory" "allow" "''${RO_PATHS[@]}"

      export SANDBOX_SHELL_SANDBOX_CONFIG=$(mktemp)
      cat "${baseSandboxConfig}" > $SANDBOX_SHELL_SANDBOX_CONFIG
      json_array_push $SANDBOX_SHELL_SANDBOX_CONFIG ".filesystem.allowRead" "string" "''${RO_PATHS[@]}"
      json_array_push $SANDBOX_SHELL_SANDBOX_CONFIG ".filesystem.allowWrite" "string" "''${RW_PATHS[@]}"

      # Make sure the RW paths exist; they cannot be created from inside the sandbox.
      # Creating them would write to the parent directory, which we don't want.
      mkdir -p ${
        lib.pipe rwPaths [
          (map (lib.replaceStrings [ "~/" ] [ "$HOME/" ]))
          (lib.concatMapStringsSep " " (path: ''"${path}"''))
        ]
      }

      # Get the user's shell instead of bash used by this script
      parent=$(ps -p "$PPID" -o comm= | sed 's/^-//')
      export USER_SHELL="$(command -v "$parent")"
      # Standalone required else the environment vars set by this script are ignored
      ${opencode} --standalone "$@"
    '';
}
