# Copies fonts out of the packages built by mkSource.nix. The result is a
# fixed-output copy with no references to the sources, so they can be
# garbage-collected while it stays installed.
{
  pkgs,
  lib ? pkgs.lib,
  pkgName,
  version,
  # List of derivations. A file in more than one is copied from the last.
  sources,
  files,
  outputHash,
}:
pkgs.runCommand "${pkgName}-${version}" {
  pname = pkgName;
  inherit version;
  meta = with pkgs.lib; {
    description = "${pkgName}: automatically-extracted Microsoft";
    license = licenses.unfree;
    maintainers = [maintainers.kugland];
    platforms = platforms.all;
  };
  outputHashMode = "recursive";
  outputHashAlgo = "sha256";
  inherit outputHash;
  preferLocalBuild = true;
} ''
  mkdir -p $out/share/fonts/truetype
  for file in ${lib.escapeShellArgs files}; do
    found=
    for source in ${lib.escapeShellArgs sources}; do
      if [ -e "$source/share/fonts/truetype/$file" ]; then
        cp -f "$source/share/fonts/truetype/$file" $out/share/fonts/truetype/
        found=1
      fi
    done
    if [ -z "$found" ]; then
      echo "${pkgName}: $file not found in any source" >&2
      exit 1
    fi
  done
''
