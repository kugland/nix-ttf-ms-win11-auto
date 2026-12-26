{
  description = "Port of ttf-ms-win11{,-fod}-auto* packages to Nix";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  inputs.flake-parts.url = "github:hercules-ci/flake-parts";
  inputs.devshell.url = "github:numtide/devshell";
  inputs.flake-compat.url = "https://flakehub.com/f/edolstra/flake-compat/1.tar.gz";

  outputs = inputs @ {
    nixpkgs,
    flake-parts,
    ...
  }:
    flake-parts.lib.mkFlake {inherit inputs;}
    {
      imports = [
        inputs.devshell.flakeModule
      ];
      # Built from the consumer's package set, so applying the overlay does
      # not instantiate another nixpkgs. The fonts are unfree; the consumer's
      # nixpkgs must allow them.
      flake.overlays.default = final: _prev: import ./packages.nix {pkgs = final;};
      systems = [
        "i686-linux"
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
      perSystem = {
        pkgs,
        system,
        ...
      }: {
        _module.args.pkgs = import nixpkgs {
          inherit system;
          config.allowUnfree = true;
        };
        packages = let
          fonts = import ./packages.nix {inherit pkgs;};
        in
          fonts // {default = fonts.ttf-ms-win11-auto-all;};
        devshells.default = {
          commands = [
            {
              help = "Update the package definitions in pkgs/*.json";
              name = "update-pkgs";
              command = "${pkgs.bash}/bin/bash ${./.}/update-pkgs.sh update";
            }
            {
              help = "Force update the package definitions in pkgs/*.json";
              name = "update-pkgs-force";
              command = "${pkgs.bash}/bin/bash ${./.}/update-pkgs.sh force-update";
            }
          ];
          packages = with pkgs; [
            git
            jq
            parallel
            (pkgs.python3.withPackages (p: [
              p.fontforge
            ]))
          ];
        };
      };
    };
}
