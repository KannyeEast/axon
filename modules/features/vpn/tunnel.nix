# AirVPN over WireGuard in a namespace for what axon.vpn.confined lists, which has no network
# without the tunnel. A forwarded port, where host.toml sets one, lets peers connect in.
{ inputs, lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  axon.schema.vpn = {
    options.tunnel.port = mkOption {
      type = types.nullOr types.port;
      default = null;
      description = "The port the VPN provider forwards to this host (AirVPN: Client Area > Ports); null without one.";
    };
  };

  flake.modules.nixos.vpn =
    { config, ... }:
    let
      inherit (config.axon) host tunnel vpn;
      namespace = config.vpnNamespaces.vpn;
      ports = lib.optional (tunnel.port != null) tunnel.port;
    in
    {
      imports = [ inputs.vpn-confinement.nixosModules.default ];

      config = lib.mkIf (host.class == "server") {
        # ── service ────────
        vpnNamespaces.vpn = {
          wireguardConfigFile = config.sops.secrets."vpn/wireguard".path;
          # not the bridge's own subnet: the namespace already has that route, and
          # VPN-Confinement fails adding it twice ("RTNETLINK answers: File exists")
          allowedIngress = [ "127.0.0.1/32" ];
          portMappings = lib.concatMap (
            service:
            map (port: {
              from = port;
              to = port;
            }) service.ports
          ) (lib.attrValues vpn.confined);
          vpn = {
            allowedTCPPorts = ports;
            allowedUDPPorts = ports;
          };
        };

        # ── units ────────
        systemd.services = lib.mapAttrs (_: _: {
          vpnConfinement = {
            enable = true;
            vpnNamespace = "vpn";
          };
          # glibc asks systemd-resolved first, which runs outside the tunnel (a DNS leak); an empty
          # folder over its socket makes it look absent, so lookups go to the tunnel's own DNS
          serviceConfig.TemporaryFileSystem = [ "/run/systemd/resolve:ro" ];
        }) vpn.confined;

        # ── system ────────
        # VPN-Confinement DNATs each mapped port on every interface (no option to limit it); this host
        # reaches the namespace directly, so nothing new may be forwarded into it
        networking.firewall =
          let
            drop =
              action:
              lib.concatMapStrings (t: ''
                ${t.cmd} -w ${action} FORWARD -d ${t.address} -m conntrack --ctstate NEW -j DROP${
                  lib.optionalString (action == "-D") " 2>/dev/null || true"
                }
              '') tables;
            tables = [
              {
                cmd = "iptables";
                address = namespace.namespaceAddress;
              }
            ]
            ++ lib.optional config.networking.enableIPv6 {
              cmd = "ip6tables";
              address = namespace.namespaceAddressIPv6;
            };
          in
          {
            extraCommands = drop "-D" + drop "-I";
            extraStopCommands = drop "-D";
          };

        # ── secrets ────────
        # a wg-quick file from AirVPN's config generator; a new one (another server) takes effect at
        # once, and the services inside come back up (BindsTo only stops them)
        sops.secrets."vpn/wireguard".restartUnits = [
          "vpn.service"
        ]
        ++ map (name: "${name}.service") (lib.attrNames vpn.confined);

        # ── contracts ────────
        axon.vpn.network = {
          address = namespace.namespaceAddress;
          subnet = "${namespace.bridgeAddress}/24";
          inherit (tunnel) port;
        };

        axon.links.AirVPN.url = "https://airvpn.org/client/";
      };
    };
}
