# Contract: axon.contained. Services reached from the internet, by axon.services name: the user they
# run as and the ports on this host they may connect to, besides DNS and their own route's. The
# firewall logs and rejects their other new connections to this host and the overlay; empty: no rules.
{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  flake.modules.nixos.core =
    { config, pkgs, ... }:
    let
      inherit (config.axon) contained routes services;
      inherit (config.axon.vpn) network;
      overlay = config.axon.overlay.network;
      chain = "axon-contained";
      tools = [ "iptables" ] ++ lib.optional config.networking.enableIPv6 "ip6tables";
      # the other servers' relays reach their services as from 127.0.0.1
      others = range: "-d ${range} -m addrtype ! --dst-type LOCAL";
      destinations = {
        iptables = [
          "-m addrtype --dst-type LOCAL"
        ]
        # the VPN namespace's address is not one of the host's own
        ++ lib.optional (network != null) "-d ${network.address}"
        ++ lib.optional (overlay != null) (others overlay.ipv4);
        ip6tables = [
          "-m addrtype --dst-type LOCAL"
        ]
        ++ lib.optional (overlay != null) (others overlay.ipv6);
      };
      rules =
        tool: name: entry:
        let
          ports = lib.unique (entry.ports ++ lib.optional (routes ? ${name}) routes.${name}.route.port);
          allowed = [
            "-p udp --dport 53"
            "-p tcp --dport 53"
          ]
          ++ map (port: "-p tcp --dport ${toString port}") ports;
          match =
            destination:
            "${tool} -w -A ${chain} -m owner --uid-owner ${entry.user} -m conntrack --ctstate NEW ${destination}";
        in
        lib.concatMap (
          destination:
          map (allow: "${match destination} ${allow} -j RETURN") allowed
          ++ [
            "${match destination} -m limit --limit 10/min -j LOG --log-prefix ${lib.escapeShellArg "contained ${name}: "}"
            "${match destination} -j REJECT"
          ]
        ) destinations.${tool};
      remove = lib.concatMapStrings (tool: ''
        ${tool} -w -D OUTPUT -j ${chain} 2>/dev/null || true
        ${tool} -w -F ${chain} 2>/dev/null || true
        ${tool} -w -X ${chain} 2>/dev/null || true
      '') tools;
      stop = pkgs.writeShellApplication {
        name = "contained-stop";
        runtimeInputs = [ config.networking.firewall.package ];
        text = remove;
      };
      start = pkgs.writeShellApplication {
        name = "contained-start";
        runtimeInputs = [ config.networking.firewall.package ];
        text = ''
          ${remove}
          ${lib.concatMapStrings (tool: ''
            ${tool} -w -N ${chain}
            ${lib.concatStringsSep "\n" (lib.concatLists (lib.mapAttrsToList (rules tool) contained))}
            ${tool} -w -A OUTPUT -j ${chain}
          '') tools}
        '';
      };
    in
    {
      # ── contract ────────
      options.axon.contained = mkOption {
        default = { };
        description = "Services reached from the internet, by axon.services name, whose new connections to this host are logged and rejected unless allowed.";
        type = types.attrsOf (
          types.submodule {
            options = {
              user = mkOption {
                type = types.str;
                description = "The system user the service runs as.";
              };
              ports = mkOption {
                type = types.listOf types.port;
                default = [ ];
                description = "TCP ports on this host it may connect to, besides DNS and its own route's.";
              };
            };
          }
        );
      };

      config = lib.mkIf (contained != { }) {
        # ── units ────────
        # in networking.firewall.extraCommands a failure would take the whole firewall down; IPAddressDeny
        # filters both directions and SocketBindDeny only binding, so neither limits outgoing ports
        systemd.services.contained = {
          description = "Reject new connections of internet-facing services to this host";
          wantedBy = [
            "multi-user.target"
            # back after the firewall was stopped and started
            "firewall.service"
          ];
          after = [ "firewall.service" ];
          partOf = [ "firewall.service" ];
          before = map (unit: "${unit}.service") (
            lib.concatMap (name: services.${name}.units or [ ]) (lib.attrNames contained)
          );
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = lib.getExe start;
            ExecStop = lib.getExe stop;
            # the scripts print only iptables' own errors, which name no level
            SyslogLevel = "err";
          };
        };

        # ── checks ────────
        assertions = [
          {
            assertion = !config.networking.nftables.enable;
            message = "axon.contained: needs the iptables firewall (networking.nftables.enable is on)";
          }
        ]
        ++ lib.mapAttrsToList (name: entry: {
          assertion = config.users.users ? ${entry.user};
          message = "axon.contained.${name}.user: ${entry.user} is not a user on this host";
        }) contained
        # "contained <name>: " fills iptables' 29-character log prefix at 17
        ++ lib.mapAttrsToList (name: _: {
          assertion = lib.stringLength name <= 17;
          message = "axon.contained.${name}: name longer than 17 characters, too long for the log prefix";
        }) contained;
      };
    };
}
