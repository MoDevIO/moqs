{
  description = "moqs: a minimal Quickshell shell for Hyprland";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      # The QML sources only; settings files are added by the module.
      packages = forAllSystems (pkgs: {
        default = pkgs.callPackage ./nix/package.nix { };
        # For running from a checkout: `nix build .#music-python -o music-python` gives the
        # music player its Python libraries, as the module does.
        music-python = pkgs.callPackage ./nix/music-python.nix { };
        # For running from a checkout: `nix build .#german-words -o german-words.txt` gives the
        # vocabulary's sound-alike keywords their word list, as the package has.
        german-words = (pkgs.callPackage ./nix/package.nix { }).germanWords;
      });

      # Keyed, so importing a module twice (say, homeManagerModules.default by hand and
      # again through the NixOS module) loads it once.
      homeManagerModules = {
        moqs = {
          key = "moqs/home-manager";
          _file = ./nix/home-manager.nix;
          imports = [ (import ./nix/home-manager.nix self) ];
        };
        default = self.homeManagerModules.moqs;
      };

      nixosModules = {
        moqs = {
          key = "moqs/nixos";
          _file = ./nix/nixos.nix;
          imports = [ (import ./nix/nixos.nix self) ];
        };
        default = self.nixosModules.moqs;
      };

      formatter = forAllSystems (pkgs: pkgs.nixfmt);
    };
}
