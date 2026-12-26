# Extracts fonts from a Windows ISO inside a VM, streaming only the parts of
# the ISO it needs over HTTP.
{
  pkgs,
  lib ? pkgs.lib,
  pkgName,
  version,
  iso,
  archive,
  parentDir,
  files,
  outputHash,
}:
pkgs.vmTools.runInLinuxVM
(pkgs.runCommand "${pkgName}-${version}" {
    pname = pkgName;
    inherit version;
    meta = with pkgs.lib; {
      description = "${pkgName}: automatically-extracted Microsoft";
      license = licenses.unfree;
      maintainers = [maintainers.kugland];
      platforms = platforms.all;
    };
    buildInputs = with pkgs; [cacert dhcpcd busybox httpdirfs p7zip fuse3 udftools];
    outputHashMode = "recursive";
    outputHashAlgo = "sha256";
    inherit outputHash;
    QEMU_OPTS = "-nic user,model=virtio";
  } ''
    # Set up networking
    ${pkgs.kmod}/bin/modprobe virtio_net
    ip link set dev lo up
    ip link set dev eth0 up
    dhcpcd eth0

    # Mount the ISO
    ${pkgs.kmod}/bin/modprobe udf
    mkdir -p mnt/http mnt/iso
    httpdirfs --single-file-mode ${lib.escapeShellArg iso} mnt/http
    [ -e /dev/loop0 ] || mknod /dev/loop0 b 7 0
    mount -o loop mnt/http/*.iso mnt/iso

    # Extract fonts from the archive
    mkdir -p $out/share/fonts/truetype
    7z e -aoa -o"$out/share/fonts/truetype" "mnt/iso/${archive}" ${lib.escapeShellArgs (map (file: "${parentDir}${file}") files)}

    # 7z succeeds even if some of the files are not in the archive
    for file in ${lib.escapeShellArgs files}; do
      if [ ! -e "$out/share/fonts/truetype/$file" ]; then
        echo "${pkgName}: $file not found in the archive" >&2
        exit 1
      fi
    done
  '')
