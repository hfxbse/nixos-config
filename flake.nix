{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs?ref=nixos-unstable";

    nix-darwin.url = "github:nix-darwin/nix-darwin/master";
    nix-darwin.inputs.nixpkgs.follows = "nixpkgs";

    nixvim.url = "./modules/nixvim";
    nixvim.inputs.nixpkgs.follows = "nixpkgs";

    ai.url = "./modules/ai";
    ai.inputs.nixpkgs.follows = "nixpkgs";

    backups.url = "./modules/backups";
    backups.inputs.nixpkgs.follows = "nixpkgs";

    servers.url = "./modules/servers";
    servers.inputs.nixpkgs.follows = "nixpkgs";

    nixos.url = "./modules/nixos";
    nixos.inputs.nixpkgs.follows = "nixpkgs";

    ci.url = "./modules/ci";
    ci.inputs.nixpkgs.follows = "nixpkgs";

    nix.url = "./modules/nix";
    nix.inputs.nixpkgs.follows = "nixpkgs";

    single-user.url = "./modules/single-user";
    single-user.inputs.nixpkgs.follows = "nixpkgs";

    desktop.url = "./modules/desktop";
    desktop.inputs.nixpkgs.follows = "nixpkgs";

    development.url = "./modules/development/";
    development.inputs.nixpkgs.follows = "nixpkgs";

    gaming.url = "./modules/gaming";
    shell.url = "./modules/shell";

    facter-ipu6-fix.url = "github:hfxbse/nixpkgs?ref=ipu6-warning-update";

    flake-compat.url = "github:edolstra/flake-compat";
  };

  outputs =
    { self, nixpkgs, ... }@inputs:
    let
      mergeInputs = builtins.foldl' nixpkgs.lib.recursiveUpdate;
      homeManagerSetup = { config, ... }: {
        single-user.home-manager.extraModules = builtins.attrValues self.homeModules;
        home-manager.users.${config.single-user.username}.development.user = {
          fullName = nixpkgs.lib.mkDefault "Fabian Haas";
        };
      };
    in
    {
      checks = with inputs; mergeInputs nixvim.checks [ ];

      darwinModules =
        with inputs;
        mergeInputs nix.darwinModules [
          desktop.darwinModules
          nixvim.darwinModules
          shell.darwinModules
          single-user.darwinModules
        ];

      homeModules =
        with inputs;
        mergeInputs nixvim.homeModules [
          desktop.homeModules
          development.homeModules
          gaming.homeModules
        ];

      nixosModules = {
        facter-ipu6-fix = rec {
          imports = map (module: "${inputs.facter-ipu6-fix}/nixos/modules/${module}") disabledModules;
          disabledModules = [
            "hardware/facter/camera/ipu6.nix"
            "hardware/video/webcam/ipu6.nix"
          ];
        };
      }
      // (
        with inputs;
        mergeInputs backups.nixosModules [
          desktop.nixosModules
          gaming.nixosModules
          nix.nixosModules
          nixos.nixosModules
          nixvim.nixosModules
          servers.nixosModules
          shell.nixosModules
          single-user.nixosModules
        ]
      );

      packages =
        with inputs;
        mergeInputs ai.packages [
          backups.packages
          ci.packages
          desktop.packages
          nixvim.packages
          servers.packages
          {
            # Standalone one-off packages
            x86_64-linux =
              nixpkgs.lib.genAttrs
                [
                  "flaketex"
                  "jeniffer2"
                  "quick-template"
                  "scan-crop"
                ]
                (
                  name:
                  with nixpkgs.legacyPackages.x86_64-linux;
                  with javaPackages;
                  with python3Packages;
                  callPackage (import ./derivations/${name}.nix) { latex = texliveFull; }
                );
          }
        ];

      overlays =
        with inputs;
        mergeInputs ai.overlays [
          backups.overlays
          desktop.overlays
          nixvim.overlays
          servers.overlays
        ];

      devShells = with inputs; mergeInputs ci.devShells [ ];

      templates = {
        default = self.templates.baseline;
        baseline = {
          description = "A baseline flake";
          path = ./templates/baseline;
        };
      };

      nixosConfigurations = nixpkgs.lib.genAttrs [ "ice-skate" "snowball" "geras" ] (
        name:
        nixpkgs.lib.nixosSystem rec {
          system = "x86_64-linux";
          modules = (builtins.attrValues self.nixosModules) ++ [
            ./hosts/${name}/configuration.nix
            homeManagerSetup
            {
              nixpkgs.overlays = [
                (final: prev: {
                  quick-template = self.packages.${system}.quick-template;
                })
              ];
            }
          ];
        }
      );

      darwinConfigurations = nixpkgs.lib.genAttrs [ "MN-EXM79RNYVFQ1" ] (
        name:
        inputs.nix-darwin.lib.darwinSystem {
          system = "aarch64-darwin";
          modules = (builtins.attrValues self.darwinModules) ++ [
            ./hosts/${name}/configuration.nix
            homeManagerSetup
          ];
        }
      );
    };
}
