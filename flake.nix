{
  description = "Notion Desktop (Notion's Linux Flatpak build) packaged for Nix";

  # nixpkgs is pinned with tack (.tack/pins.toml and .tack/pins.lock.json), not
  # as a flake input. Downstream tack projects can override it through
  # tackOverrides; everyone else can use the overlay with their own nixpkgs.
  outputs =
    { self, ... }@args:
    let
      inherit ((import ./.tack) { overrides = args.tackOverrides or { }; }) nixpkgs;
      systems = builtins.attrNames (builtins.fromJSON (builtins.readFile ./sources.json));
      forAllSystems =
        f:
        nixpkgs.lib.genAttrs systems (
          system:
          f (
            import nixpkgs {
              inherit system;
              config.allowUnfreePredicate = pkg: nixpkgs.lib.getName pkg == "notion-desktop";
            }
          )
        );
    in
    {
      packages = forAllSystems (pkgs: {
        notion-desktop = pkgs.callPackage ./package.nix { };
        default = self.packages.${pkgs.stdenv.hostPlatform.system}.notion-desktop;
      });

      # `nix flake check` builds the package for the current system.
      checks = nixpkgs.lib.genAttrs systems (system: {
        inherit (self.packages.${system}) notion-desktop;
      });

      overlays.default = final: _prev: {
        notion-desktop = final.callPackage ./package.nix { };
      };

      apps = forAllSystems (pkgs: {
        default = {
          type = "app";
          program = nixpkgs.lib.getExe self.packages.${pkgs.stdenv.hostPlatform.system}.default;
          meta.description = "Run Notion Desktop";
        };
      });

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShellNoCC {
          packages = with pkgs; [
            # lint
            actionlint
            deadnix
            nixfmt
            shellcheck
            statix
            # tasks
            just
            tack
            # .github/update-sources.sh
            gnupg
            jq
            ostree
          ];
        };
      });

      formatter = forAllSystems (pkgs: pkgs.nixfmt-tree);
    };
}
