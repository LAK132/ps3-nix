# NixOS for the PlayStation 3

A flake that cross-compiles a minimal NixOS for the PS3 (Cell PPU,
big-endian ppc64, ELFv1 ABI) and packages it as a disk image that
petitboot can boot. It uses mainline Linux 7.3.6 from kernel.org. PS3
support is still in-tree.

## Layout

| Path                         | What                                                        |
| ---------------------------- | ----------------------------------------------------------- |
| `flake.nix`                  | Inputs, kernel version, outputs                             |
| `configuration.nix`          | **Your** system config: hostname, users, SSH, packages      |
| `modules/ps3.nix`            | Hardware support: kernel, swap on VRAM + zram, small defaults |
| `modules/petitboot.nix`      | `boot.loader.petitboot`: writes `/boot/kboot.conf`          |
| `modules/disk-image.nix`     | `system.build.ps3Image` + first-boot resize                 |
| `pkgs/linux-ps3.nix`         | Kernel: `ps3_defconfig` + what NixOS/systemd need           |

## Building

```sh
nix build            # the disk image (= .#packages.x86_64-linux.image)
nix build .#kernel   # just the kernel
```

Build it on an x86_64-linux or aarch64-linux machine. The cross
toolchain, glibc and Nix come from cache.nixos.org. About 400 other
derivations are built from source, including systemd, the kernel and a
musl toolchain for the setuid wrappers. That takes a few hours on a
desktop.

## Installing

You need a PS3 that runs petitboot as its OtherOS bootloader: a CFW
with OtherOS++ support and petitboot installed to flash.

```sh
zstd -d result/*.img.zst -o nixos-ps3.img
sudo dd if=nixos-ps3.img of=/dev/sdX bs=4M conv=fsync status=progress
```

Plug the USB drive into the PS3 and boot into OtherOS. Petitboot finds
`kboot.conf` on the first partition and offers a "nixos" entry. On first
boot, the root partition grows to fill the drive and the Nix database is
initialised.

The image has two partitions:

1. `PS3BOOT`, ext2, 256 MiB, mounted at `/boot`. It holds
   `kboot.conf` plus copies of the kernels and initrds. It is ext2
   because older petitboot builds can't read modern ext4.
2. `NIXOS_ROOT`, ext4, the rest of the drive.

To install to the internal disk instead, boot from USB first. The
OtherOS region of the internal HDD shows up as `/dev/ps3da`; `dd` the
image there.

The default login is `root` / `ps3`. Change it, and add your SSH key in
`configuration.nix`.

## Updating the PS3

The PS3 has 256 MiB of RAM, so it never evaluates or builds anything
itself. Build on your PC and push the result:

```sh
nixos-rebuild switch --flake .#ps3 --target-host root@ps3
```

`nixosConfigurations.ps3` assumes an x86_64 build machine. From
aarch64, use `self.lib.mkPs3System { buildSystem = "aarch64-linux"; }`.

## Updating the kernel

Edit the `kernel-src` URL **and** `kernelVersion` in `flake.nix`, then
run `nix flake update kernel-src`. The kernel config build fails if any
option in `pkgs/linux-ps3.nix` doesn't make it into the final `.config`,
so Kconfig changes between versions show up at build time, not on the
PS3. If a new stable release regresses, the 6.18 LTS line is the
fallback (the URL is in a comment in `flake.nix`).

## Hardware notes

- **ABI:** since 6.5, the kernel defaults to ELFv2 for big-endian.
  This flake pins ELFv1 (`PPC64_BIG_ENDIAN_ELF_ABI_V2 = no`), which is
  what the PS3 platform code has historically run with and what the
  userspace toolchain uses.
- **Memory:** 256 MiB XDR RAM, plus zram swap and 256 MiB of video RAM
  used as swap (`/dev/ps3vram`, priority 10). Turn the VRAM swap off with
  `hardware.ps3.vramSwap.enable = false`.
- **Network:** wired gigabit (gelic) is `eth0`, using DHCP. The gelic
  Wi-Fi only speaks the legacy wireless-extensions API, which current
  wpa_supplicant/iwd don't support.
- **Video:** ps3fb framebuffer console. To force a mode, add
  `boot.kernelParams = [ "video=ps3fb:mode:N" ];`.
- **Controllers:** `hid_sony` is built (DualShock 3 over USB).
- **SPUs:** spufs is in the kernel but nothing in this minimal system
  uses it.
