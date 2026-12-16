# The desktop class: niri behind GDM, plus the plumbing apps expect.
# Which keybinds run is taste: each host's hosts/<name>/home/.config/niri.
{
  flake.modules.nixos.desktop =
    { pkgs, ... }:
    {
      programs.niri = {
        enable = true;
        # Nautilus as the portal's file picker crashes under niri, so every Open or Save dialog
        # does nothing; off, the GTK portal's picker takes over
        useNautilus = false;
      };
      services.displayManager.gdm.enable = true;

      services.speechd.enable = false;

      environment.sessionVariables = {
        NIXOS_OZONE_WL = "1";
        TERMINAL = "alacritty";
      };

      environment.systemPackages = [
        pkgs.alacritty
        pkgs.kanshi
        pkgs.xwayland-satellite # niri starts it on demand when it's on PATH
        pkgs.wl-clipboard
        pkgs.playerctl
        pkgs.pavucontrol
        pkgs.bibata-cursors
      ];

      # apps marked Terminal=true (nvim, …) open in alacritty from the file manager
      xdg.terminal-exec = {
        enable = true;
        settings.default = [ "Alacritty.desktop" ];
      };

      # the password prompt for anything that asks polkit (mounting, virt-manager, …)
      security.soteria.enable = true;

      # the account picture on the login screen
      axon.persist.directories = [ "/var/lib/AccountsService" ];
    };
}
