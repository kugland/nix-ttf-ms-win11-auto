# Builds every font package from pkgs/*.json, plus ttf-ms-win11-auto-all.
#
# The attribute names are computed with builtins only, so listing them
# (builtins.attrNames) does not force `pkgs`. Consumers rely on this to build
# an unfree allowlist from the overlay without instantiating anything.
{pkgs}: let
  jsonFiles =
    builtins.filter
    (fileName: builtins.match ".*\\.json" fileName != null)
    (builtins.attrNames (builtins.readDir ./pkgs));

  fonts = builtins.listToAttrs (map (jsonFileName: let
      pkgName = builtins.head (builtins.match "(.*)\\.json" jsonFileName);
      pkgData = builtins.fromJSON (builtins.readFile ./pkgs/${jsonFileName});
    in {
      name = pkgName;
      value = import ./mkPackage.nix {
        inherit pkgs pkgName;
        inherit (pkgData) archive files iso outputHash parentDir version;
      };
    })
    jsonFiles);
in
  fonts
  // {
    ttf-ms-win11-auto-all = pkgs.symlinkJoin {
      name = "ttf-ms-win11-auto-all";
      paths = builtins.attrValues fonts;
    };
  }
