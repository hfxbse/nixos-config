{
  lib,
  pkgs,
  modules ? [ ],
  ...
}@inputs:
(lib.evalModules (
  lib.recursiveUpdate
    (lib.removeAttrs inputs [
      "lib"
      "pkgs"
    ])
    {
      modules = modules ++ [
        ../modules
        {
          _module.args.pkgs = pkgs;
        }
      ];
    }
))
