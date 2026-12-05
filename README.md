# hfxbse's collections of NixOS related stuff :)

Monorepo NixOS flake with all sorts of stuff, meaning shell scripts, NixOS
configurations, patched application, and the like.

Keeping the `README` to describe all of it would get out of sync pretty quick, so
I instead recommend running
```sh
nix flake show
```
inside the repository to get an overview up-to-date overview on what is available.

This can be also done without manually cloning this repository like shown:
```sh
nix flake show github:hfxbse/nixos-config
```

## Host configurations

Probably the most important part of this whole `README`, or at least the one I
actually refer back to myself the most ;)

> *How to actually install the host configurations and get secure boot working?*

### Bootstrapping desktops and laptops

1. Disable secure boot in the BIOS of your computer and set it into setup mode.
2. Format the disk from the installer via [disko](https://github.com/nix-community/disko):
   ```sh
   sudo nix --experimental-features "nix-command flakes" \
       run github:nix-community/disko/latest -- \
       --mode destroy,format,mount \
       disk-config.nix
   ```
3. Install NixOS from the configuration flake:
   ```sh
   sudo nixos-install --flake .
   ```
   ⚠️ Secure boot needs to be disabled in the configuration at this point ⚠️
4. Enter the installation via `nixos-enter` and set the password of the normal
   users.
5. Boot into the new NixOS installation
6. Generate secure boot platform keys and enroll them:
   ```sh
   nix run nixpkgs#sbctl -- create-keys
   nix run nixpkgs#sbctl -- enroll-keys
   ```
   ⚠️ Omitting Microsoft's platform keys might brick your system ⚠️
   This has not been an issue on a _Lenovo ThinkPad X12 gen 1._
7. Enabled secure boot within the BIOS of your computer.
8. Setup automatic unlocking of the LUKS's encryption via TPM:
   ```sh
   sudo systemd-cryptenroll --tpm2-device auto --tpm2-pcrs=0+2+7+12 --wipe-slot=tpm2 /dev/X
   ```

### Bootstrapping the server

1. Create a file on your local machine at `/tmp/disk.key` containing the
   LUKS password.
2. Populate the `host/<server-name>/setup-keys` directory with the
   `authorized_keys` files.
   You need this to access the server after the installation as no initial
   password is set.
3. Disable secure boot in the server configuration.
   Secure boot can only be configuration after the initial installation.
   See the guide for desktop machines and laptops for more information.
4. Run [nixos-anywhere](https://github.com/nix-community/nixos-anywhere) to
   install the NixOS configuration
   ```sh
    nix run github:nix-community/nixos-anywhere -- \
        --flake .#<server-name> \
        --no-substitute-on-destination \
        --target-host <user>@<host> \
        --disk-encryption-keys /tmp/disk.key /tmp/disk.key \
        --extra-files hosts/<server-name>/setup-keys/
   ```
