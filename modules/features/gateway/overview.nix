# Valet at home.<domain>: the start page, the cluster's services, numbers and units, as .config/valet/config.yaml lays them out.
# Reach: tailnet, the gateway's login and axon.sso's.
# In its UI only: pins, rules, reminders and history in its state folder, backed up.
# By hand: `home/agent-token` (24 characters or more) for its units and machine cards.
{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  axon.schema.gateway = {
    options.gateway.links = mkOption {
      type = types.attrsOf (types.attrsOf types.str);
      default = { };
      example = {
        Router = {
          url = "http://192.168.1.1";
        };
      };
      description = "More links on the start page, name to url and optionally group (Admin by default): what runs outside the cluster and no feature knows about.";
    };
  };

  flake.modules.nixos.gateway =
    { config, pkgs, ... }:
    let
      inherit (config.axon)
        clusterLinks
        clusterRoutes
        disk
        dotfiles
        gateway
        hasSecret
        host
        reach
        services
        spacePath
        sso
        ;
      inherit (config.axon.services.home) route;
      port = 7575;
      agentPort = 7576;
      state = "/var/lib/private/home";
      settings = "/run/home/config";

      # not in nixpkgs
      valet = pkgs.buildNpmPackage {
        pname = "valet";
        version = "0.9.0";
        src = pkgs.fetchFromGitHub {
          owner = "askvalet";
          repo = "valet";
          # v0.9.0
          rev = "3e6f99d916d059df47d70897ff15647e0cdcbe29";
          hash = "sha256-sOOP17V4wE9Bi2gOQx1t32gzlEu/w4iF1NzVCooM6Ro=";
        };
        npmDepsHash = "sha256-vCZpl1cfALv/FdHLzPhYplBlYjs4a9r5WsxbXdTbPHE=";
        # the server reads these relative to its working directory; the bundle holds its dependencies
        installPhase = ''
          runHook preInstall
          mkdir -p $out/share/valet/website/src/content $out/share/valet/agent
          cp -r dist docs package.json $out/share/valet/
          cp -r website/src/content/docs $out/share/valet/website/src/content/
          cp agent/valet-agent.py $out/share/valet/agent/
          runHook postInstall
        '';
      };

      # every service's key there is, as credentials named <SERVICE>_API_KEY for config.yaml; only those
      # whose card needs one (dashboard.key) count as missing
      credential = secret: lib.toUpper (lib.replaceStrings [ "/" "-" ] [ "_" "_" ] secret);
      present = lib.filter hasSecret (lib.mapAttrsToList (_: service: service.apiKey) clusterRoutes);
      missing = lib.filter (secret: !hasSecret secret) (
        lib.mapAttrsToList (_: service: service.apiKey) (
          lib.filterAttrs (_: service: service.dashboard != null && service.dashboard.key) clusterRoutes
        )
      );

      # the links to outside pages every host states (axon.links), for the cluster-links plugin
      links = pkgs.writeText "home-links.json" (builtins.toJSON clusterLinks);
      # the routed services with a dashboard entry, for the cluster-services plugin
      tiles = pkgs.writeText "home-services.json" (
        builtins.toJSON (
          lib.mapAttrsToList (name: service: {
            inherit (service.dashboard) name group order;
            # Valet's /api/icon takes a dashboard-icons name without the extension
            icon = lib.elemAt (lib.match "(sh-)?(.+)\\.[a-z]+" service.dashboard.icon) 1;
            href = service.route.url;
            check = reach.${name} + service.route.health;
            insecure = service.route.tls;
          }) (lib.filterAttrs (_: service: service.dashboard != null) clusterRoutes)
        )
      );

      agent = hasSecret "home/agent-token";
      # only what runs all the time: Valet shows an inactive unit as down, and a timer's or a oneshot's
      # is inactive between runs; UnitFailed covers those
      lasting =
        unit:
        let
          service = config.systemd.services.${unit} or null;
        in
        service != null
        && service.wantedBy != [ ]
        && !(config.systemd.timers ? ${unit})
        && !(
          service.serviceConfig.Type or null == "oneshot" && !(service.serviceConfig.RemainAfterExit or false)
        );
      units = lib.filter lasting (
        lib.unique (lib.concatMap (service: service.units) (lib.attrValues services))
      );
      # one mountpoint per data disk, as metrics/exporters.nix
      mounts = [
        "/"
      ]
      ++ lib.mapAttrsToList (_: fs: spacePath (lib.head (lib.attrNames fs.spaces))) (
        lib.filterAttrs (label: fs: label != "boot" && fs.spaces != { }) disk
      );
    in
    {
      # ── units ────────
      # Valet prints no levels and has no setting for one: its errors reach the journal as info
      systemd.services.home = {
        description = "Valet start page";
        wantedBy = [ "multi-user.target" ];
        environment = {
          VALET_CONFIG = "${settings}/config.yaml";
          VALET_DATA = "/var/lib/home";
          HOST = "127.0.0.1";
          PORT = toString port;
          TZ = config.axon.locale.timezone;
        };
        serviceConfig = {
          DynamicUser = true;
          StateDirectory = "home";
          WorkingDirectory = "${valet}/share/valet";
          BindReadOnlyPaths = [
            # its DynamicUser can't read the 0700 home, so the manager mounts the folder in as root; Valet
            # applies a changed file itself, except auth, which needs a restart
            "-${lib.head dotfiles}/.config/valet:${settings}"
            # plugins only from the repository, where Valet can't write; a change restarts it
            "${./_overview}:/var/lib/home/integrations"
            "${links}:/var/lib/home/links.json"
            "${tiles}:/var/lib/home/services.json"
          ];
          # config.yaml reads them as ${NAME} from secrets.files, the credentials folder
          LoadCredential =
            map (secret: "${credential secret}:${config.sops.secrets.${secret}.path}") present
            ++ lib.optional (sso.provider != null) "HOME_SSO:${sso.clients.home.secret}"
            ++ lib.optional agent "HOME_AGENT_TOKEN:${config.sops.secrets."home/agent-token".path}";
          ExecStart = "${lib.getExe pkgs.nodejs} dist/server.js";
          Restart = "on-failure";
        };
      };
      systemd.services.home-agent = lib.mkIf agent {
        description = "Valet's agent: this host's units, CPU, memory and disks";
        wantedBy = [ "multi-user.target" ];
        environment = {
          VALET_AGENT_BIND = "127.0.0.1:${toString agentPort}";
          VALET_AGENT_UNITS = lib.concatStringsSep "," units;
          VALET_AGENT_METRICS = "1";
          VALET_AGENT_MOUNTS = lib.concatStringsSep "," mounts;
        };
        serviceConfig = {
          DynamicUser = true;
          # the units' logs
          SupplementaryGroups = [ "systemd-journal" ];
          # it reads its token from the environment only
          EnvironmentFile = config.sops.templates."home-agent.env".path;
          ExecStart = "${lib.getExe' pkgs.python3 "python3"} ${valet}/share/valet/agent/valet-agent.py";
          Restart = "on-failure";
        };
      };

      # ── secrets ────────
      # Valet reads its credentials only at start, so a changed key restarts it
      sops.secrets =
        lib.genAttrs present (_: {
          restartUnits = [ "home.service" ];
        })
        // lib.optionalAttrs agent { "home/agent-token" = { }; };
      sops.templates."home-agent.env" = lib.mkIf agent {
        content = "VALET_AGENT_TOKEN=${config.sops.placeholder."home/agent-token"}\n";
      };

      # ── login ────────
      axon.sso.clients.home = {
        service = "home";
        displayName = "Start page";
        icon = "terminal.svg";
        group = "admins";
        redirects = [ "${route.url}/api/auth/oidc/callback" ];
        # LoadCredential reads it as root; the DynamicUser has no name to own it
        user = "root";
      };

      # ── data ────────
      axon.persist.state.directories = [ state ];

      # ── contracts ────────
      axon.links = gateway.links;

      # ── registration ────────
      axon.services.home = {
        units = [ "home" ] ++ lib.optional agent "home-agent";
        route = {
          inherit port;
          health = "/healthz";
        };
        backup = {
          paths = [ state ];
          exclude = [
            "${state}/icons"
            "${state}/uploads"
          ];
        };
      };

      # ── checks ────────
      warnings =
        lib.optional (missing != [ ])
          "hosts/${host.name}/secrets.json: no ${lib.concatStringsSep ", " missing}, so Valet gets no credential for them; add them with `just secrets ${host.name}`"
        ++
          lib.optional (!agent)
            "hosts/${host.name}/secrets.json: no home/agent-token, so Valet shows no units or machine; add it with `just secrets ${host.name}`";
    };
}
