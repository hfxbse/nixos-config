{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs?ref=nixos-unstable";
    microvm = {
      url = "github:microvm-nix/microvm.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    lightpanda = {
      url = "github:crayonnova/lightpanda-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs:
    let
      perSystem =
        generator:
        inputs.nixpkgs.lib.genAttrs [
          "x86_64-linux"
          "aarch64-darwin"
        ] (system: generator system inputs.nixpkgs.legacyPackages.${system});

    in
    {
      packages = perSystem (
        system: pkgs:
        let
          aiLib = inputs.nixpkgs.lib.extend (
            final: prev: {
              evalAiConfig = import ./lib/evalAiConfig.nix;
            }
          );

          callPackage' = file: pkgs.callPackage (import file) { };
          pkgs' = (
            import inputs.nixpkgs {
              inherit system;
              overlays = [
                inputs.lightpanda.overlays.default
                inputs.self.overlays.sdcpp
              ];

              config.allowUnfreePredicate =
                pkg:
                builtins.elem (inputs.nixpkgs.lib.getName pkg) [
                  "cccl"
                  "cuda_crt"
                  "cuda_cudart"
                  "cuda_nvcc"
                  "cuda_nvrtc"
                  "libcublas"
                  "libnvvm"
                ];
            }
          );

          aiConfig = aiLib.evalAiConfig {
            lib = aiLib;
            pkgs = pkgs';
            microvm = inputs.microvm.nixosModules.microvm;
            modules = [ { config.llamaRun.package = pkgs.llama-cpp-vulkan; } ];
          };
        in
        {
          llama-cpp = aiConfig.config.llamaRun.runScript;
          opencode = aiConfig.config.opencode.runScript;
          web-mcp = aiConfig.config.web-mcp.runScript;

          neural-pixel = callPackage' ./neural-pixel.nix;
          sdcpp-webui = callPackage' ./sdcpp-webui.nix;
          stable-diffusion-cpp = pkgs'.stable-diffusion-cpp;
          stable-diffusion-cpp-vulkan = pkgs'.stable-diffusion-cpp-vulkan;
        }
        // inputs.nixpkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
          stable-diffusion-cpp-cuda = pkgs'.stable-diffusion-cpp-cuda;
          stable-diffusion-cpp-rocm = pkgs'.stable-diffusion-cpp-rocm;
        }
      );

      overlays.sdcpp =
        final: prev:
        ((import ./stable-diffusion-cpp.nix) final prev)
        // {
          inherit (inputs.self.packages.${prev.stdenv.hostPlatform.system}) sdcpp-webui;
        };
    };
}
