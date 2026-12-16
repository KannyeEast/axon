# The fonts, and which one fills each default family.
{
  flake.modules.nixos.desktop =
    { pkgs, ... }:
    {
      fonts = {
        packages = [
          pkgs.adwaita-fonts
          pkgs.nerd-fonts.jetbrains-mono
          pkgs.noto-fonts
        ];
        fontconfig.defaultFonts = {
          serif = [ "Noto Serif" ];
          sansSerif = [ "Adwaita Sans" ];
          # the family name nerd-fonts.jetbrains-mono actually provides
          monospace = [ "JetBrainsMono Nerd Font" ];
        };
      };
    };
}
