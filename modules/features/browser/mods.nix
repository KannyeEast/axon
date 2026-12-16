# Zen mods from host.toml's [zen]; their settings are prefs in the dotfiles (user.js).
{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  axon.schema.browser = {
    options.zen.mods = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "a6335949-4465-4b71-926c-4a52d34bc9c0" ];
      description = "Zen mods to install, by their id in the Zen mods store.";
    };
  };

  flake.modules.homeManager.browser =
    { osConfig, ... }:
    {
      programs.zen-browser.profiles.default.mods = osConfig.axon.zen.mods;
    };
}
