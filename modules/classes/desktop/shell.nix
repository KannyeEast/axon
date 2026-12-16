# Myelin: the desktop shell: bar, wallpaper, launcher, clipboard, notifications, lock and idle.
# Settings: ~/.config/myelin/settings.json, defaults without it.
# Windows: none. Key: Mod+Space launcher, Mod+V clipboard history, Super+Alt+L lock.
{ inputs, ... }:
{
  flake.modules.nixos.desktop = {
    imports = [ inputs.myelin.nixosModules.default ];

    programs.myelin.enable = true;
  };
}
