# GameVault at games.<domain>: the game library; its Windows client installs and launches the games.
# Reach: tailnet, axon.sso's login, its own only where there is none; not the gateway's.
# In its UI only: users, metadata edits and play progress, in its database; save files, backed up.
# By hand: the admin-work person logs in first (the first user becomes admin); the client from github.com/Phalcode/gamevault-frontend.
{ lib, ... }:
{
  flake.modules.nixos.games =
    { config, ... }:
    let
      inherit (config.axon)
        hasSecret
        host
        hostsWith
        spaces
        sso
        ;
      inherit (config.axon.services.games) route;
      port = 8070;
      uid = 401;
      gid = 401;
      state = "/var/lib/gamevault";
      library = "${spaces.games.path}/library";
      client = sso.clients.gamevault;
      redirect = "${route.url}/api/auth/oauth2/login";
      twitch = [
        "twitch/client-id"
        "twitch/client-secret"
      ];
      igdb = lib.all hasSecret twitch;
      ph = config.sops.placeholder;
      fetchers = lib.attrNames (hostsWith "downloads");
    in
    {
      # ── service ────────
      virtualisation.oci-containers.containers.gamevault = {
        image = "docker.io/phalcode/gamevault-backend:17.2.0@sha256:a2d4fe2cb4bc6cc0cd6badb57162692b108a25a4dd7ac839ddeadfd3454ecf48";
        # reaches Kanidm through the gateway on this host; it has no bind address, the firewall keeps it local
        networks = [ "host" ];
        # as root its entrypoint chowns and chmods 775 every volume, the library too, on each start
        user = "${toString uid}:${toString gid}";
        environment = {
          SERVER_PORT = toString port;
          DB_HOST = "/run/postgresql";
          DB_USERNAME = "gamevault";
          # on by default: sends usage to Phalcode's analytics
          ANALYTICS_ENABLED = "false";
          # on by default: a second copy of the journal's lines, in a folder of the container
          SERVER_LOG_FILES_ENABLED = "false";
          SAVEFILES_ENABLED = "true";
          # off by default: the start page's cards read with a user's key
          AUTH_API_KEY_ENABLED = "true";
        }
        // lib.optionalAttrs (sso.provider != null) {
          AUTH_OAUTH2_ENABLED = "true";
          AUTH_OAUTH2_AUTH_URL = sso.provider.authorize;
          AUTH_OAUTH2_TOKEN_URL = sso.provider.token;
          AUTH_OAUTH2_USERINFO_URL = sso.provider.userinfo client.id;
          AUTH_OAUTH2_ISSUER_URL = client.issuer;
          AUTH_OAUTH2_VERIFY_ID_TOKEN = "true";
          AUTH_OAUTH2_CLIENT_ID = client.id;
          AUTH_OAUTH2_CALLBACK_URL = redirect;
          AUTH_BASIC_AUTH_ENABLED = "false";
          SERVER_REGISTRATION_DISABLED = "true";
          # the provider's group already decides who gets in
          SERVER_ACCOUNT_ACTIVATION_DISABLED = "true";
        };
        environmentFiles = [ config.sops.templates."gamevault.env".path ];
        volumes = [
          "/run/postgresql:/run/postgresql"
          "${state}/config:/config"
          "${state}/media:/media"
          "${state}/savefiles:/savefiles"
          "${library}:/files"
        ];
      };

      users.users.gamevault = {
        isSystemUser = true;
        inherit uid;
        group = "games";
      };
      users.groups.games.gid = gid;

      # ── units ────────
      systemd.services.docker-gamevault = {
        requires = [ "postgresql-setup.service" ];
        after = [ "postgresql-setup.service" ];
      };

      # ── secrets ────────
      sops.secrets = lib.genAttrs twitch (_: lib.mkIf igdb { });
      # its session tokens are signed with a key from the first of these; with neither, each start logs everyone out
      sops.templates."gamevault.env" = {
        content =
          lib.optionalString (sso.provider != null) ''
            AUTH_OAUTH2_CLIENT_SECRET=${client.placeholder}
          ''
          + lib.optionalString igdb ''
            METADATA_IGDB_CLIENT_ID=${ph."twitch/client-id"}
            METADATA_IGDB_CLIENT_SECRET=${ph."twitch/client-secret"}
          '';
        restartUnits = [ "docker-gamevault.service" ];
      };

      # ── login ────────
      axon.sso.clients.gamevault = {
        service = "games";
        redirects = [ redirect ];
        # GameVault 17.2 sends no PKCE challenge
        pkce = false;
        # dashboard-icons has GameVault only as png; the provider's app list takes an svg
        icon = null;
      };

      # ── data ────────
      services.postgresql = {
        ensureDatabases = [ "gamevault" ];
        ensureUsers = [
          {
            name = "gamevault";
            ensureDBOwnership = true;
          }
        ];
      };

      axon.databases = [ "gamevault" ];

      # each volume its own entry, so impermanence makes it with its owner; docker would make a
      # missing one as root
      axon.persist.state.directories = [
        {
          directory = state;
          user = "gamevault";
          group = "games";
          mode = "0750";
        }
      ]
      ++
        map
          (name: {
            directory = "${state}/${name}";
            user = "gamevault";
            group = "games";
          })
          [
            "config"
            "media"
            "savefiles"
          ];

      axon.spaces.games = {
        user = "gamevault";
        group = "games";
        mode = "2770";
        units = [ "docker-gamevault" ];
      };

      axon.folders.${library} = {
        user = "gamevault";
        group = "games";
        mode = "2770";
        units = [ "docker-gamevault" ];
      };

      # ── registration ────────
      axon.services.games = {
        units = [ "docker-gamevault" ];
        # an entry's details follow on lines that start with ┃ or ┗ after the level
        logStart = "^[a-z]+: +[^┃┗ ]";
        route = {
          inherit port;
          health = "/api/status";
          # its Windows client can't follow the gateway's browser login
          gate = false;
        };
        dashboard = {
          name = "GameVault";
          group = "Games";
          order = 1;
          icon = "gamevault.png";
          key = true;
        };
        backup = {
          paths = [ state ];
          # covers and screenshots, and the web UI it downloads; both fetched again
          exclude = [
            "${state}/media"
            "${state}/config/frontend"
          ];
        };
      };

      # ── checks ────────
      warnings =
        lib.optional (!igdb)
          "hosts/${host.name}/secrets.json: no twitch/client-id and twitch/client-secret, so GameVault finds no covers or game details; add them with `just secrets ${host.name}`"
        # Questarr (games/requests.nix) needs qBittorrent and the media space on its host
        ++
          lib.optional (!lib.elem "downloads" host.features && fetchers != [ ])
            "hosts/${host.name}/host.toml: no Questarr, as downloads is on ${lib.concatStringsSep ", " fetchers}; list games there to request games";
    };
}
