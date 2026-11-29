# boot.loader.petitboot: generate a petitboot (kboot.conf) boot menu.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.boot.loader.petitboot;

  mkBuilder =
    p:
    p.writeShellScript "petitboot-builder" ''
      export PATH=${
        lib.makeBinPath [
          p.coreutils
          p.gnused
        ]
      }
      ${builtins.readFile ./petitboot-builder.sh}
    '';

  # If /boot is a partition of its own, petitboot sees its contents at "/".
  prefix = if config.fileSystems ? "/boot" then "" else "/boot";

  # Shared by activation and image building. Only activation lists older
  # generations: at image build time /nix/var/nix/profiles would be the
  # *build machine's*.
  args = lib.concatStringsSep " " ([ "-p '${prefix}'" ] ++ lib.optional cfg.syslinux "-s");
in
{
  options.boot.loader.petitboot = {
    enable = lib.mkEnableOption "petitboot (kboot.conf) boot menu generation, as used by the PS3's OtherOS loader";

    configurationLimit = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 5;
      description = ''
        Maximum number of older generations to list. Each one costs a kernel
        plus an initrd on /boot.
      '';
    };

    syslinux = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Also write syslinux/syslinux.cfg. Only newer petitboot builds read it,
        and builds that read both formats will show every entry twice.
      '';
    };

    populateCmd = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      description = ''
        The builder with its arguments, built for the build platform, for
        writing /boot into a directory while building an image. Pass
        `-c <toplevel> -d <dir>`.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    boot.loader.grub.enable = false;
    system.boot.loader.id = "petitboot";
    system.build.installBootLoader = pkgs.writeShellScript "install-petitboot" ''
      exec ${mkBuilder pkgs} ${args} -g ${toString cfg.configurationLimit} -c "$@"
    '';
    boot.loader.petitboot.populateCmd = "${mkBuilder pkgs.buildPackages} ${args}";
  };
}
