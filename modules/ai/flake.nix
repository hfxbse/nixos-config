{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs?ref=nixos-unstable";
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
              overlays =
                with inputs;
                builtins.attrValues self.overlays
                ++ [
                  inputs.lightpanda.overlays.default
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
            modules = [ { config.llamaRun.package = pkgs.llama-cpp-vulkan; } ];
          };
        in
        {
          sandbox-runtime = pkgs'.sandbox-runtime;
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

      overlays = {
        # Upstream does not build the java agent jar required for the proxy to work
        srt-java-agent = final: prev: {
          sandbox-runtime = prev.sandbox-runtime.overrideAttrs (prevAttrs: {
            nativeBuildInputs = (prevAttrs.nativeBuildInputs or [ ]) ++ [
              prev.bun
              prev.openjdk
            ];

            buildPhase = ''
              runHook preBuild

              npm run build
              npm run build:java-agent

              runHook postBuild
            '';
          });
        };
        # OpenCode shiting the bed the second you look at it funny, as usual
        opencode-v2-regression-fixes = final: prev: {
          opencode = prev.opencode.overrideAttrs (prevAttrs: {
            patches = (prevAttrs.patches or [ ]) ++ [
              # See https://github.com/anomalyco/opencode/pull/48858
              ./opencode-v2-fixup.patch
            ];
          });
        };
        sdcpp =
          final: prev:
          ((import ./stable-diffusion-cpp.nix) final prev)
          // {
            inherit (inputs.self.packages.${prev.stdenv.hostPlatform.system}) sdcpp-webui;
          };
      };
    };
}
