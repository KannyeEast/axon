# GNOME's look from the boot menu on: a dark GRUB theme, then every toolkit in libadwaita dark, with
# Adwaita Sans, JetBrains Mono and the Bibata cursor. Defaults; a setting changed in an app still wins.
{
  flake.modules.nixos.desktop =
    { pkgs, ... }:
    {
      boot.loader.grub = {
        theme = pkgs.minimal-grub-theme;
        # GRUB draws at the screen's native mode, where text on a 4K screen is tiny
        gfxmodeEfi = "1920x1080,auto";
      };

      programs.dconf.profiles.user.databases = [
        {
          settings."org/gnome/desktop/interface" = {
            color-scheme = "prefer-dark";
            # GTK3 ignores color-scheme
            gtk-theme = "Adwaita-dark";
            cursor-theme = "Bibata-Modern-Ice";
            monospace-font-name = "JetBrainsMono Nerd Font 11";
          };
        }
      ];
      # the Adwaita-dark named above: GTK3 has only the light Adwaita built in and falls back to it
      environment.systemPackages = [ pkgs.gnome-themes-extra ];

      # X11 apps and a niri config without a cursor block
      xdg.icons.fallbackCursorThemes = [ "Bibata-Modern-Ice" ];

      qt = {
        enable = true;
        platformTheme = "gnome";
        style = "adwaita-dark";
      };
    };
}
