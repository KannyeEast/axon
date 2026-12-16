# Wallos at budget.<domain>: recurring costs, per month and per year.
# Reach: tailnet, axon.sso's login or its own password; not the gateway's.
# In its UI only: subscriptions, categories, members and settings, in its SQLite database, backed up.
# By hand: the admin-work person registers first (user 1, admin) with its Kanidm mail and adds the others; budget/api-key from its Profile.
{ lib, ... }:
{
  flake.modules.nixos.files =
    { config, pkgs, ... }:
    let
      inherit (config.axon) locale sso;
      inherit (config.axon.services.budget) route;
      port = 3010;
      uid = 403;
      gid = 403;
      state = "/var/lib/wallos";
      client = sso.clients.wallos;
      redirect = "${route.url}/index.php";
      nginx = pkgs.replaceVars ./_wallos-nginx.conf { listen = "${route.address}:${toString port}"; };
    in
    lib.mkIf (config.axon.host.class == "server") {
      # ── service ────────
      virtualisation.oci-containers.containers.wallos = {
        image = "docker.io/bellamy/wallos:6.1.1@sha256:baa4217cd07cfa10730b451a70d1b6da61e5d3f947f2db33f27ee5c578d935cc";
        # reaches Kanidm through the gateway; its own nginx and PHP-FPM config keep it on 127.0.0.1
        networks = [ "host" ];
        environment = {
          TZ = locale.timezone;
          PUID = toString uid;
          PGID = toString gid;
        }
        // lib.optionalAttrs (sso.provider != null) {
          OIDC_ENABLED = "true";
          OIDC_PROVIDER_NAME = "Kanidm";
          OIDC_CLIENT_ID = client.id;
          OIDC_ISSUER = client.issuer;
          OIDC_REDIRECT_URL = redirect;
          # a login through the provider finds only accounts made in Wallos
          OIDC_AUTO_CREATE_USER = "false";
          # Wallos refuses an OIDC endpoint on a private or tailnet address unless it is listed
          SSRF_ALLOWLIST = lib.head (lib.match "https?://([^/:]+).*" client.issuer);
        };
        environmentFiles = lib.optional (sso.provider != null) config.sops.templates."wallos.env".path;
        volumes = [
          "${state}/db:/var/www/html/db"
          "${state}/logos:/var/www/html/images/uploads/logos"
          # where the kernel has no IPv6, its start script edits this file and stops at the read-only mount
          "${nginx}:/etc/nginx/nginx.conf:ro"
          "${./_wallos-fpm.conf}:/usr/local/etc/php-fpm.d/zz-wallos.conf:ro"
        ];
        # the image's check calls port 80 of the host's network
        extraOptions = [ "--health-cmd=curl -fsS ${route.internal}${route.health}" ];
      };

      users.users.wallos = {
        isSystemUser = true;
        inherit uid;
        group = "wallos";
      };
      users.groups.wallos.gid = gid;

      # ── secrets ────────
      sops.templates."wallos.env" = lib.mkIf (sso.provider != null) {
        content = ''
          OIDC_CLIENT_SECRET=${client.placeholder}
        '';
        restartUnits = [ "docker-wallos.service" ];
      };

      # ── login ────────
      axon.sso.clients.wallos = {
        service = "budget";
        redirects = [ redirect ];
        # Wallos 5.13 sends no PKCE challenge
        pkce = false;
      };

      # ── data ────────
      # each volume its own entry, which makes the folder; its start script makes the database
      # world-readable, so the parent stays 0750
      axon.persist.state.directories = [
        {
          directory = state;
          user = "wallos";
          group = "wallos";
          mode = "0750";
        }
      ]
      ++
        map
          (name: {
            directory = "${state}/${name}";
            user = "wallos";
            group = "wallos";
          })
          [
            "db"
            "logos"
          ];

      # ── registration ────────
      axon.services.budget = {
        units = [ "docker-wallos" ];
        route = {
          inherit port;
          health = "/health.php";
          # the gateway's login admits admins only; Wallos logs the family in through the provider itself
          gate = false;
        };
        dashboard = {
          name = "Wallos";
          group = "Files";
          icon = "sh-wallos.svg";
          key = true;
        };
        backup.paths = [ state ];
      };
    };
}
