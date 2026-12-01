{
  lib,
  pkgs,
  modules ? [ ],
  microvm,
  ...
}@inputs:
(lib.evalModules (
  lib.recursiveUpdate
    (lib.removeAttrs inputs [
      "lib"
      "microvm"
      "pkgs"
    ])
    {
      modules = modules ++ [
        ../modules
        {
          _module.args.pkgs = pkgs;
          opencode = { inherit microvm; };
        }
      ];
    }
))
