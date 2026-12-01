{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.web-mcp;
  mkOrigin = host: port: {
    port = lib.mkOption {
      type = lib.types.ints.between 1 65535;
      default = port;
    };

    host = lib.mkOption {
      type = lib.types.str;
      default = host;
    };
  };
in
{
  options.web-mcp = (mkOrigin "localhost" 3000) // {
    allowOrigin = lib.mkOption {
      type = lib.types.str;
      default = "*";
    };

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.fastcrw;
    };

    searxng = (mkOrigin "localhost" 8088) // {
      enable = (lib.mkEnableOption "Whether to enable a local SearXNG instant") // {
        default = true;
      };

      package = lib.mkOption {
        type = lib.types.package;
        default = pkgs.searxng;
      };
    };

    lightpanda = (mkOrigin "127.0.0.1" 9222) // {
      enable = (lib.mkEnableOption "Whether to enable a local Lightpanda instant") // {
        default = true;
      };

      package = lib.mkOption {
        type = lib.types.package;
        default = pkgs.lightpanda;
      };
    };

    llama-cpp.enable = (lib.mkEnableOption "Whether to use llama.cpp for LLM extraction") // {
      default = true;
    };

    runScript = lib.mkOption {
      type = lib.types.package;
    };
  };

  config.web-mcp.runScript =
    let
      mkCmd =
        {
          extraVars ? { },
        }:
        lib.concatStringsSep " " (
          [
            (lib.getExe pkgs.mcp-proxy)
            "--host=${cfg.host}"
            "--port=${toString cfg.port}"
            "--allow-origin='${cfg.allowOrigin}'"
          ]
          ++ (lib.optional cfg.searxng.enable "--env CRW_SEARCH__SEARCH_BACKEND_URL http://${cfg.searxng.host}:${toString cfg.searxng.port}")
          ++ (lib.optional cfg.lightpanda.enable "--env CRW_RENDERER__LIGHTPANDA__WS_URL ws://${cfg.lightpanda.host}:${toString cfg.lightpanda.port}")
          ++ lib.mapAttrsToList (name: value: "--env ${name} ${toString value}") extraVars
          ++ [
            "${lib.getExe cfg.package} mcp"
          ]
        );
    in
    pkgs.writeShellScriptBin "web-mcp-run" ''
      ${lib.optionalString cfg.searxng.enable ''
        export SEARXNG_SETTINGS_PATH=$(mktemp)
        cat > $SEARXNG_SETTINGS_PATH << EOF
          use_default_settings: true
          server:
            secret_key: "$(${lib.getExe pkgs.openssl} rand -base64 32)"
            bind_address: "${cfg.searxng.host}"
            port: ${toString cfg.searxng.port}
          search:
            formats:
              - html
              - json
        EOF

        ${lib.getExe cfg.searxng.package} &
        SEARXNG_PID="$!"
      ''}

      ${lib.optionalString cfg.lightpanda.enable ''
        ${
          lib.concatStringsSep " " [
            (lib.getExe pkgs.lightpanda)
            "--host ${toString cfg.lightpanda.host}"
            "--port ${toString cfg.lightpanda.port}"
            "--obey-robots"
          ]
        } &

        PANDA_PID="$!"
      ''}

      trap '
        kill -0 "$SEARXNG_PID" 2>/dev/null && kill "$SEARXNG_PID"
        kill -0 "$PANDA_PID" 2>/dev/null && kill "$PANDA_PID"
        kill -0 "$LLAMA_PID" 2>/dev/null && kill "$LLAMA_PID"

        wait "$SEARXNG_PID" 2>/dev/null || true
        wait "$PANDA_PID" 2>/dev/null || true
        wait "$LLAMA_PID" 2>/dev/null || true
      ' EXIT INT

      ${
        let
          llmVars = {
            CRW_EXTRACTION__LLM__API_KEY = "dummy";
            CRW_EXTRACTION__LLM__BASE_URL = "http://${config.llamaRun.options.host}:${toString config.llamaRun.options.port}/v1";
            CRW_EXTRACTION__LLM__MODEL = ''"$WEB_MCP_LLM_EXTRACTION_MODEL"'';
            CRW_EXTRACTION__LLM__PROVIDER = "openai-compatible";
            CRW_EXTRACTION__LLM__TIMEOUT_MS = 300000;
          };
          defaultCmd = ''
            echo 'Command: ${mkCmd { }}'
            ${mkCmd { }}
          '';
        in
        if cfg.llama-cpp.enable then
          ''
            ${lib.getExe config.llamaRun.runScript} "$LLAMA_OPTIONS" &
            LLAMA_PID="$!"

            if [ -n "$WEB_MCP_LLM_EXTRACTION_MODEL" ]; then
              echo '[INFO] Command: ${mkCmd { extraVars = llmVars; }}'
              ${mkCmd { extraVars = llmVars; }}
            else
              echo -e "[\033[33mWARN\033[0m] Environment variable WEB_MCP_LLM_EXTRACTION_MODEL not set. LLM web scraping disabled."
              echo '[INFO] Command: ${mkCmd { }}'
              ${mkCmd { }}
            fi
          ''
        else
          defaultCmd
      }
    '';
}
