# The installer as every cluster repo's package: `nix run .#install` runs install.sh in that repo,
# with its tools, locales and keyboard layouts from this flake's nixpkgs.
{
  perSystem =
    { pkgs, ... }:
    let
      locales = "${pkgs.glibcLocales}/lib/locale/locale-archive";
    in
    {
      packages.install = pkgs.writeShellApplication {
        # not `install`, which would hide coreutils' in a PATH that holds it
        name = "axon-install";
        runtimeInputs = [
          pkgs.gum
          pkgs.git
          pkgs.jq
          pkgs.yq-go
          pkgs.gawk
          pkgs.mkpasswd
          pkgs.openssh
          pkgs.age
          pkgs.sops
          pkgs.ssh-to-age
          pkgs.syncthing
        ];
        # locale -a and the layout list read these instead of the host's
        runtimeEnv = {
          LOCALE_ARCHIVE = locales;
          # NixOS's glibc reads the versioned name first, and the host sets it to its own few locales
          LOCALE_ARCHIVE_2_27 = locales;
          XKB_RULES = "${pkgs.xkeyboard_config}/share/X11/xkb/rules/base.lst";
        };
        text = builtins.readFile ../../install.sh;
      };
    };
}
