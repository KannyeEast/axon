# The repository's own hardware choices that detection (facter.nix) and quirks leave open: who
# manages the power profile.
{ lib, ... }:
{
  flake.modules.nixos.core =
    { config, ... }:
    let
      inherit (config.axon) laptop;
      asusd = config.services.asusd.enable;
      ppd = config.services.power-profiles-daemon.enable;
    in
    {
      # asusd switches the platform profile itself and races ppd (asusctl MANUAL.md)
      services.power-profiles-daemon.enable = laptop && !asusd;
      # nixos-hardware's laptop profile turns TLP on once ppd is off; TLP sets the platform profile
      # on every power change and races asusd too
      services.tlp.enable = lib.mkIf asusd false;

      # ppd's chosen profile (state.ini); what asusctl sets, kept by asusd in /etc/asusd
      axon.persist.directories =
        lib.optional ppd "/var/lib/power-profiles-daemon" ++ lib.optional asusd "/etc/asusd";
    };
}
