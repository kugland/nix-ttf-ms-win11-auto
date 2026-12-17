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

  pkgData = builtins.listToAttrs (map (jsonFileName: {
      name = builtins.head (builtins.match "(.*)\\.json" jsonFileName);
      value = builtins.fromJSON (builtins.readFile ./pkgs/${jsonFileName});
    })
    jsonFiles);

  fonts = builtins.mapAttrs (pkgName: data:
    import ./mkPackage.nix {
      inherit pkgs pkgName;
      inherit (data) outputHash version;
      sources = [data];
    })
  pkgData;

  # ttf-ms-win11-auto-all extracts all the fonts in a single VM run, with one
  # source per archive holding the files of every package that uses it. Each
  # archive's packages share a version. A file in more than one package
  # (msgothic.ttc, identical in both) is extracted twice; 7z -aoa keeps one.
  allSources =
    map (group: builtins.head group // {files = builtins.concatMap (data: data.files) group;})
    (builtins.attrValues (builtins.groupBy
      (data: "${data.iso}\n${data.archive}\n${data.parentDir}")
      (builtins.attrValues pkgData)));
in
  fonts
  // {
    ttf-ms-win11-auto-all = import ./mkPackage.nix {
      inherit pkgs;
      inherit (builtins.fromJSON (builtins.readFile ./all.json)) outputHash;
      pkgName = "ttf-ms-win11-auto-all";
      version = builtins.concatStringsSep "+" (map (src: src.version) allSources);
      sources = allSources;
    };
  }
