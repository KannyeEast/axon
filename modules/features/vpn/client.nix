# AirVPN: the VPN on demand, one NetworkManager WireGuard profile per country, off at boot.
# Settings: none; NetworkManager keeps the airvpn-<cc> profiles, imported by hand with autoconnect off.
{ lib, ... }:
{
  flake.modules.nixos.vpn =
    { config, pkgs, ... }:
    let
      country = pkgs.writeShellApplication {
        name = "vpn-country";
        runtimeInputs = [
          config.networking.networkmanager.package
          pkgs.coreutils
          pkgs.gawk
          pkgs.gnugrep
        ];
        text = builtins.readFile ./_vpn-country.sh;
      };
    in
    lib.mkIf (config.axon.host.class == "desktop") {
      environment.systemPackages = [ country ];
    };
}
