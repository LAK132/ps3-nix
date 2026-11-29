# system.build.ps3Image: a raw, dd-able disk image for a USB drive (or
# the OtherOS region of the internal disk).
#
#   partition 1  PS3BOOT     ext2, mounted at /boot. kboot.conf + kernels.
#                            ext2 because old petitboot builds choke on
#                            modern ext4 features (metadata_csum, journal).
#   partition 2  NIXOS_ROOT  ext4, the root filesystem with the Nix store.
#                            Grown to fill the disk on first boot.
#
# Built without loop devices or a VM, so it works when cross-compiling.
{
  config,
  lib,
  pkgs,
  modulesPath,
  ...
}:

let
  cfg = config.ps3Image;

  rootfsImage = pkgs.callPackage "${modulesPath}/../lib/make-ext4-fs.nix" {
    storePaths = [ config.system.build.toplevel ];
    volumeLabel = cfg.rootLabel;
  };
in
{
  options.ps3Image = {
    baseName = lib.mkOption {
      type = lib.types.str;
      default = "nixos-ps3-${config.system.nixos.label}";
      description = "File name of the image, without extension.";
    };
    bootSize = lib.mkOption {
      type = lib.types.ints.positive;
      default = 256;
      description = "Size of the /boot partition in MiB.";
    };
    bootLabel = lib.mkOption {
      type = lib.types.str;
      default = "PS3BOOT";
    };
    rootLabel = lib.mkOption {
      type = lib.types.str;
      default = "NIXOS_ROOT";
    };
    compressImage = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Compress the image with zstd.";
    };
  };

  config = {
    fileSystems."/" = {
      device = "/dev/disk/by-label/${cfg.rootLabel}";
      fsType = "ext4";
      options = [ "noatime" ];
    };
    fileSystems."/boot" = {
      device = "/dev/disk/by-label/${cfg.bootLabel}";
      fsType = "ext2";
      options = [ "noatime" ];
    };

    # First boot: grow the root partition and filesystem to fill the disk.
    # (Not boot.growPartition: that pulls in cloud-utils -> qemu, glib, ...)
    systemd.services.expand-root-partition = {
      description = "Grow the root partition and filesystem to fill the disk";
      unitConfig = {
        DefaultDependencies = false;
        ConditionPathExists = "/nix-path-registration";
      };
      wantedBy = [ "sysinit.target" ];
      before = [
        "sysinit.target"
        "shutdown.target"
        "register-nix-paths.service"
      ];
      after = [ "local-fs.target" ];
      conflicts = [ "shutdown.target" ];
      restartIfChanged = false;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      path = [
        pkgs.util-linux
        pkgs.e2fsprogs
      ];
      script = ''
        rootPart=$(readlink -f "$(findmnt -nvo SOURCE /)")
        rootDisk=/dev/$(lsblk -no PKNAME "$rootPart")
        partNum=$(cat /sys/class/block/$(basename "$rootPart")/partition)

        echo ",+," | sfdisk -N"$partNum" --no-reread "$rootDisk"
        partx -u "$rootDisk"
        resize2fs "$rootPart"
        ${lib.optionalString (!config.nix.enable) "rm -f /nix-path-registration"}
      '';
    };

    # The store in the image isn't registered in a Nix database yet.
    systemd.services.register-nix-paths = lib.mkIf config.nix.enable {
      description = "Register the Nix store paths shipped in the disk image";
      unitConfig = {
        DefaultDependencies = false;
        ConditionPathExists = "/nix-path-registration";
        RequiresMountsFor = "/nix/store";
      };
      wantedBy = [ "sysinit.target" ];
      before = [
        "sysinit.target"
        "shutdown.target"
        "nix-daemon.socket"
      ];
      after = [ "local-fs.target" ];
      conflicts = [ "shutdown.target" ];
      restartIfChanged = false;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        ${config.nix.package.out}/bin/nix-store --load-db < /nix-path-registration
        touch /etc/NIXOS
        ${config.nix.package.out}/bin/nix-env -p /nix/var/nix/profiles/system --set /run/current-system
        rm -f /nix-path-registration
      '';
    };

    # Assembled on the build machine; nothing in here runs on the PS3.
    system.build.ps3Image = pkgs.buildPackages.callPackage (
      {
        stdenv,
        e2fsprogs,
        util-linux,
        zstd,
      }:
      stdenv.mkDerivation {
        name = "${cfg.baseName}.img${lib.optionalString cfg.compressImage ".zst"}";
        nativeBuildInputs = [
          e2fsprogs
          util-linux
        ]
        ++ lib.optional cfg.compressImage zstd;

        buildCommand = ''
          mkdir -p $out
          img=${cfg.baseName}.img

          # /boot contents: kboot.conf + the default generation's kernel/initrd.
          mkdir boot
          ${config.boot.loader.petitboot.populateCmd} -c ${config.system.build.toplevel} -d ./boot

          bootSize=${toString cfg.bootSize}
          truncate -s ''${bootSize}M boot.img
          # Fixed timestamps keep the image reproducible.
          find boot -exec touch --date=2000-01-01 {} +
          E2FSPROGS_FAKE_TIME=946684800 mkfs.ext2 -q -L ${cfg.bootLabel} -d boot boot.img

          rootBytes=$(stat -c %s ${rootfsImage})
          rootMiB=$(( (rootBytes + 1048575) / 1048576 ))

          # 1 MiB gap, boot, root.
          truncate -s $(( 1 + bootSize + rootMiB ))M $img
          sfdisk --no-reread --no-tell-kernel $img <<EOF
            label: dos
            start=1M, size=''${bootSize}M, type=83, bootable
            start=$(( 1 + bootSize ))M, type=83
          EOF

          dd conv=notrunc status=none if=boot.img of=$img bs=1M seek=1
          dd conv=notrunc status=none if=${rootfsImage} of=$img bs=1M seek=$(( 1 + bootSize ))

          ${
            if cfg.compressImage then
              "zstd -T$NIX_BUILD_CORES --no-progress $img -o $out/$img.zst"
            else
              "mv $img $out/"
          }
        '';
      }
    ) { };
  };
}
