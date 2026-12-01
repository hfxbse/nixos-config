{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.llamaRun;
in
{
  options.llamaRun = {
    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.llama-cpp;
    };

    options = lib.mkOption {
      type = lib.types.submodule {
        freeformType = lib.types.attrsOf lib.types.str;
        options = {
          host = lib.mkOption {
            type = lib.types.str;
            default = "localhost";
          };

          port = lib.mkOption {
            type = lib.types.ints.between 1 65535;
            default = 9931;
          };
        };
      };
    };

    runScript = lib.mkOption {
      type = lib.types.package;
    };
  };

  config.llamaRun.runScript =
    let
      cmd = "${lib.getExe cfg.package} serve ${
        lib.concatMapAttrsStringSep " " (name: value: "--${name} ${toString value}") cfg.options
      }";

    in
    pkgs.writeShellScriptBin "llama-run" ''
      echo 'Command: ${cmd}' $@
      ${cmd} $@
    '';
}
