# Builds the font packages. Each AUR repo in pkgs/*.json has one source package
# (<repo>-source), which extracts all of the repo's fonts from its ISO in a VM.
# The font packages and ttf-ms-win11-auto-all are copies from the sources.
#
# The attribute names are computed with builtins only, so listing them
# (builtins.attrNames) does not force `pkgs`. Consumers rely on this to build
# an unfree allowlist from the overlay without instantiating anything.
{pkgs}: let
  readJSON = path: builtins.fromJSON (builtins.readFile path);

  jsonFiles =
    builtins.filter
    (fileName: builtins.match ".*\\.json" fileName != null)
    (builtins.attrNames (builtins.readDir ./pkgs));

  pkgData = builtins.listToAttrs (map (jsonFileName: {
      name = builtins.head (builtins.match "(.*)\\.json" jsonFileName);
      value = readJSON ./pkgs/${jsonFileName};
    })
    jsonFiles);

  # The updater clears hashes it is about to recalculate; "" makes Nix report
  # the right one.
  sourceHashes =
    if builtins.pathExists ./sources.json
    then readJSON ./sources.json
    else {};

  # What the packages of each repo have in common, and the files of all of them.
  repos = builtins.mapAttrs (repo: group: let
    common = data: {inherit (data) version iso archive parentDir;};
    first = common (builtins.head group);
  in
    if builtins.all (data: common data == first) group
    then first // {files = pkgs.lib.unique (builtins.sort builtins.lessThan (builtins.concatMap (data: data.files) group));}
    else throw "${repo}: packages disagree on version, iso, archive or parentDir")
  (builtins.groupBy (data: data.repo) (builtins.attrValues pkgData));

  sourceName = repo: "${repo}-source";

  sources = builtins.listToAttrs (map (repo: {
    name = sourceName repo;
    value = import ./mkSource.nix {
      inherit pkgs;
      inherit (repos.${repo}) version iso archive parentDir files;
      pkgName = sourceName repo;
      outputHash = sourceHashes.${sourceName repo} or "";
    };
  }) (builtins.attrNames repos));

  fonts = builtins.mapAttrs (pkgName: data:
    import ./mkFonts.nix {
      inherit pkgs pkgName;
      inherit (data) version files;
      sources = [sources.${sourceName data.repo}];
      outputHash = data.outputHash or "";
    })
  pkgData;

  # Ordered by ISO. The order is part of ttf-ms-win11-auto-all's version, so
  # changing it changes the store path. msgothic.ttc is in both sources, with
  # identical contents.
  allRepos = builtins.sort (a: b: repos.${a}.iso < repos.${b}.iso) (builtins.attrNames repos);
in
  sources
  // fonts
  // {
    ttf-ms-win11-auto-all = import ./mkFonts.nix {
      inherit pkgs;
      pkgName = "ttf-ms-win11-auto-all";
      version = builtins.concatStringsSep "+" (map (repo: repos.${repo}.version) allRepos);
      sources = map (repo: sources.${sourceName repo}) allRepos;
      files = pkgs.lib.unique (builtins.concatMap (repo: repos.${repo}.files) allRepos);
      outputHash = (readJSON ./all.json).outputHash or "";
    };
  }
