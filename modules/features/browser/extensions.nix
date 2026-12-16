# Extensions as policy: uBlock Origin, [zen]'s and axon.browser's are installed, every other is blocked.
{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  axon.schema.browser = {
    options.zen.extensions = mkOption {
      type = types.attrsOf (
        types.either types.str (
          types.submodule {
            options = {
              id = mkOption {
                type = types.str;
                description = "Its name on addons.mozilla.org.";
              };
              pinned = mkOption {
                type = types.bool;
                default = false;
                description = "Shown in the toolbar.";
              };
              private = mkOption {
                type = types.bool;
                default = false;
                description = "Also runs in private windows.";
              };
            };
          }
        )
      );
      default = { };
      example = {
        "deArrow@ajay.app" = "dearrow";
        "gdpr@cavi.au.dk" = {
          id = "consent-o-matic";
          private = true;
        };
      };
      description = "More extensions to install, by extension id: its name on addons.mozilla.org, or { id, pinned, private }.";
    };
  };

  flake.modules.homeManager.browser =
    { osConfig, ... }:
    let
      mkExtensionEntry =
        {
          id,
          pinned ? false,
          private ? false,
        }:
        let
          base = {
            install_url = "https://addons.mozilla.org/firefox/downloads/latest/${id}/latest.xpi";
            installation_mode = "force_installed";
            # policy-installed extensions have no private-window toggle; this decides it
            private_browsing = private;
          };
        in
        if pinned then base // { default_area = "navbar"; } else base // { default_area = "menupanel"; };

      mkExtensionSettings = lib.mapAttrs (
        _: entry: if lib.isString entry then mkExtensionEntry { id = entry; } else mkExtensionEntry entry
      );

      extensions = {
        "uBlock0@raymondhill.net" = {
          id = "ublock-origin";
          pinned = true;
          private = true;
        };
      }
      // osConfig.axon.zen.extensions
      // osConfig.axon.browser.extensions;
    in
    {
      programs.zen-browser.policies.ExtensionSettings = mkExtensionSettings extensions // {
        "*" = {
          blocked_install_message = "Add extensions in the axon config";
          install_sources = [ "https://addons.mozilla.org/*" ];
          installation_mode = "blocked";
        };
      };
    };
}
