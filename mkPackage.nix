{
  pkgs,
  lib ? pkgs.lib,
  pkgName,
  version,
  # List of {iso, archive, parentDir, files}; each ISO is mounted once.
  sources,
  outputHash ? "",
  ...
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

    ${pkgs.kmod}/bin/modprobe udf
    mkdir -p $out/share/fonts/truetype
    ${lib.concatStrings (lib.imap0 (i: {
        iso,
        archive,
        parentDir,
        files,
        ...
      }: ''
        # Mount the ISO
        mkdir -p mnt/http${toString i} mnt/iso${toString i}
        httpdirfs --single-file-mode ${lib.escapeShellArgs [iso]} mnt/http${toString i}
        [ -e /dev/loop${toString i} ] || mknod /dev/loop${toString i} b 7 ${toString i}
        mount -o loop mnt/http${toString i}/*.iso mnt/iso${toString i}

        # Extract fonts from the archive
        7z e -aoa -o"$out/share/fonts/truetype" "mnt/iso${toString i}/${archive}" ${lib.escapeShellArgs (map (file: "${parentDir}${file}") files)}
      '')
      sources)}
  '')
