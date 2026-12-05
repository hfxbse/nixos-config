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
      jq = lib.getExe pkgs.jq;
      opencode = lib.getExe cfg.package;
      shell-shim = pkgs.writeShellScriptBin "shell-shim" ''
        ${lib.getExe pkgs.sandbox-runtime} --settings $SANDBOX_SHELL_SANDBOX_CONFIG -- "$USER_SHELL" "$@"
      '';

      writeJson = name: attrs: pkgs.writeText name (toString (lib.toJSON attrs));
      baseSandboxConfig =
        let
          inherit (pkgs.stdenv.hostPlatform) isDarwin;
        in
        writeJson "srt-settings.json" {
          filesystem = {
            allowRead = [
              "/bin"
              # /etc
              "/etc/hosts"
              "/etc/localtime"
              "/etc/profiles"
              "/etc/ssl"
              "/etc/static"

              "/nix/store"
              "/nix/var"
              "/run"
              #/usr
              "/usr/bin"
              "/usr/lib"
              "/usr/libexec"
              "/usr/sbin/"
              "/usr/share"
              # /var
              "/var/db/timezone"
              "/var/run"
            ]
            ++ lib.optionals isDarwin [
              "/etc"
              "/private/etc/hosts"
              "/private/etc/localtime"
              "/private/etc/profiles"
              "/private/etc/ssl"
              "/private/etc/static"

              "/tmp"
              "/var"
              "/private/var/db/timezone"
              "/private/var/run"
            ];

            denyRead = [ "/" ];
            allowWrite = [ ];
            denyWrite = [ ];
          };

          network = {
            allowedDomains = [ ];
            deniedDomains = [ ];
            allowLocalBinding = true;
          };
        };
    in
    pkgs.writeShellScriptBin "opencode" ''
      set -Eeuo pipefail

      # Needs read and write permission to the `.git` directory for git to work
      function git_root_or_pwd {
        local root
        root=$(git rev-parse "$@" 2>/dev/null)
        if [ -n "$root" ]; then
          printf '%s/.git\n' "$root"
        else
          printf '%s\n' "$PWD"
        fi
      }

      GIT_ROOT=$(git_root_or_pwd --show-toplevel)
      GIT_SUB_ROOT=$(git_root_or_pwd --show-superproject-working-tree)

      RW_PATHS=("$PWD" "$GIT_ROOT" "$HOME/.nix-profile")
      if [ "$GIT_SUB_ROOT" != "$PWD" ]; then
          RW_PATHS+=("$GIT_SUB_ROOT")
      fi

      # In case of git worktrees
      GIT_COMMON=$(git rev-parse --git-common-dir 2>/dev/null || echo "$PWD")
      if [ "$GIT_COMMON" != "$PWD" ]; then
          RW_PATHS+=("$GIT_COMMON"/{objects,refs,packed-refs,config,hooks,info,branches,remotes,logs,shallow,worktrees,modules,description,lost-found})
      fi

      RO_PATHS=("''${RW_PATHS[@]}")
      RO_PATHS+=("$HOME/.config/git")
      if [ "$GIT_ROOT" != "$PWD" ]; then
          RO_PATHS+=("$(dirname "$GIT_ROOT")")
      fi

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
      cat $OPENCODE_CONFIG | ${jq}

      export SANDBOX_SHELL_SANDBOX_CONFIG=$(mktemp)
      cat "${baseSandboxConfig}" > $SANDBOX_SHELL_SANDBOX_CONFIG
      json_array_push $SANDBOX_SHELL_SANDBOX_CONFIG ".filesystem.allowRead" "string" "''${RO_PATHS[@]}"
      json_array_push $SANDBOX_SHELL_SANDBOX_CONFIG ".filesystem.allowWrite" "string" "''${RW_PATHS[@]}"

      # Get the user's shell instead of bash used by this script
      parent=$(ps -p "$PPID" -o comm= | sed 's/^-//')
      export USER_SHELL="$(command -v "$parent")"
      # Standalone required else the environment vars set by this script are ignored
      ${opencode} --standalone "$@"
    '';
}
