# Contract: axon.overlay. The private network (Tailscale) that cluster.toml's relations, cross-host
# metrics and the relays between servers with a gateway run over; a host outside them stays off
# without a key, keeps the listed ports closed and has a null network.
{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  flake.modules.nixos.core =
    { config, pkgs, ... }:
    let
      inherit (config.axon)
        cluster
        host
        hostsWith
        overlay
        routes
        ;
      lists = feature: lib.elem feature host.features;
      othersList = feature: removeAttrs (hostsWith feature) [ host.name ] != { };
      servers = lib.filterAttrs (_: data: data.host.class == "server") cluster.hosts;
      # the gateway proxies to the other servers, and servers call each other through axon.reach
      relays =
        host.class == "server" && hostsWith "gateway" != { } && lib.length (lib.attrNames servers) > 1;
      member =
        lib.elem host.name (
          lib.attrNames cluster.ssh
          ++ lib.concatLists (lib.attrValues cluster.ssh ++ lib.attrValues cluster.sync)
        )
        || (lists "metrics" && othersList "monitoring")
        || (lists "monitoring" && othersList "metrics")
        || relays;
      relayed = lib.filterAttrs (_: service: !service.route.perHost) routes;
      relay = pkgs.writeShellApplication {
        name = "overlay-relay";
        runtimeInputs = [ config.services.tailscale.package ];
        # a port dropped from the list stays served until the reset
        text = ''
          tailscale serve reset
          ${lib.concatMapStrings (service: ''
            tailscale serve --bg --tcp ${toString service.route.port} tcp://${service.route.address}:${toString service.route.port} >/dev/null
          '') (lib.attrValues relayed)}
        '';
      };
    in
    {
      # ── contract ────────
      options.axon.overlay = {
        network = mkOption {
          default = null;
          description = "The network this host is on, null on a host outside it; consumers must work with that.";
          type = types.nullOr (
            types.submodule {
              options = {
                ipv4 = mkOption {
                  type = types.str;
                  description = "Addresses of its members.";
                };
                ipv6 = mkOption {
                  type = types.str;
                  description = "Addresses of its members.";
                };
                domain = mkOption {
                  type = types.str;
                  description = "Domain its members' names end in.";
                };
                resolver = mkOption {
                  type = types.str;
                  description = "DNS server that answers for that domain.";
                };
              };
            }
          );
        };
        tcpPorts = mkOption {
          type = types.listOf types.port;
          default = [ ];
          description = "TCP ports this host serves to the other members.";
        };
        udpPorts = mkOption {
          type = types.listOf types.port;
          default = [ ];
          description = "UDP ports this host serves to the other members.";
        };
      };

      config = lib.mkIf member {
        # ── settings ────────
        services.tailscale = {
          enable = true;
          openFirewall = true;
          authKeyFile = config.sops.secrets."tailscale/authkey".path;
          # the tag the tailnet's access rules grant by; only at the first login, and the rules'
          # tagOwners must let the key's owner set it, or the login fails
          extraUpFlags = [ "--advertise-tags=tag:${host.class}" ];
        };
        services.resolved.enable = true; # MagicDNS

        networking.firewall.interfaces.${config.services.tailscale.interfaceName} = {
          allowedTCPPorts = overlay.tcpPorts;
          allowedUDPPorts = overlay.udpPorts;
        };

        # ── units ────────
        # each routed port on the host's overlay addresses, to the service on 127.0.0.1 or in the VPN
        # namespace; services.tailscale.serve (serve set-config) serves only Tailscale Services
        systemd.services.overlay-relay = lib.mkIf relays {
          description = "Relay routed services to the overlay";
          wantedBy = [ "multi-user.target" ];
          wants = [ "tailscaled-autoconnect.service" ];
          after = [ "tailscaled-autoconnect.service" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = lib.getExe relay;
            # tailscale's errors name no level
            SyslogLevel = "err";
          };
        };

        # ── secrets ────────
        sops.secrets."tailscale/authkey" = { };

        # ── data ────────
        axon.persist.directories = [
          {
            directory = "/var/lib/tailscale";
            mode = "0700";
          }
        ];

        # ── contracts ────────
        axon.overlay.network = {
          ipv4 = "100.64.0.0/10";
          ipv6 = "fd7a:115c:a1e0::/48";
          domain = "ts.net";
          resolver = "100.100.100.100";
        };

        axon.links.Tailscale.url = "https://console.tailscale.com";
      };
    };
}
