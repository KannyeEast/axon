# Nextcloud at cloud.<domain>: file storage.
# Reach: tailnet, its own login and axon.sso's where there is one; share links (only their paths) also public.
# In its UI only: users, groups and shares, in its database and app state, backed up.
# By hand: `nextcloud-occ group:adduser admin <admin>` for axon.sso's admin-work person after its first login.
{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  axon.schema.files = {
    options.files.phoneRegion = mkOption {
      type = types.str;
      default = "";
      example = "DE";
      description = "Country code Nextcloud assumes for phone numbers without one; empty leaves it unset.";
    };
  };

  flake.modules.nixos.files =
    { config, pkgs, ... }:
    let
      inherit (config.axon)
        domain
        dotfiles
        files
        hasSecret
        home
        mail
        routed
        services
        sso
        ;
      inherit (services.cloud) route;
      port = 8090;
      client = sso.clients.nextcloud;
      data = config.axon.spaces.nextcloud.path;
      # serverinfo's token, which the start page's card sends
      key = services.cloud.apiKey;
      settings = "/run/nextcloud-settings";
    in
    lib.mkIf (config.axon.host.class == "server") {
      # ── service ────────
      services.nextcloud = lib.mkMerge [
        {
          enable = true;
          # major versions upgrade one at a time: bump by one, switch, repeat
          package = pkgs.nextcloud35;
          hostName = route.name;
          https = routed;
          datadir = data;
          database.createLocally = true;
          maxUploadSize = "16G";
          config.dbtype = "pgsql";
          settings = {
            # the gateway and the tunnel deliver plain http on localhost; links must still say https
            trusted_proxies = [
              "127.0.0.1"
              "::1"
            ];
            overwriteprotocol = lib.mkIf routed "https";
            # what background jobs put in links; they have no request to read the address from
            "overwrite.cli.url" = route.origin;
            default_phone_region = files.phoneRegion;
            serverid = 1; # unique per PHP server; there is one, but Nextcloud warns without it
            maintenance_window_start = 1; # 01:00 UTC
          };
          phpOptions = {
            "opcache.interned_strings_buffer" = "16";
            # the module ties this to maxUploadSize, but uploads stream
            memory_limit = lib.mkForce "1G";
          };
        }
        (lib.mkIf (sso.provider != null) {
          # this also closes the app store, which file storage alone doesn't need
          extraApps = { inherit (config.services.nextcloud.package.packages.apps) user_oidc; };
          # the provider answers on 127.0.0.1, a local address Nextcloud refuses without it
          settings.allow_local_remote_servers = true;
        })
        # without an account Nextcloud runs the same, but invites and password resets fail
        (lib.mkIf (mail != null) {
          settings = {
            mail_smtphost = mail.host;
            mail_smtpport = mail.port;
            mail_smtpauth = true;
            mail_from_address = "cloud";
            mail_domain = domain;
          };
          secretFile = config.sops.templates."nextcloud.json".path;
        })
      ];

      # nextcloud's nginx only on localhost; caddy owns 80/443
      services.nginx.virtualHosts.${route.name}.listen = [
        {
          addr = "127.0.0.1";
          inherit port;
        }
      ];

      # ── units ────────
      systemd.services.nextcloud-setup = lib.mkMerge [
        # --unique-uid=0: a login lands in the account of its short name; Nextcloud's own 2FA guards only its password form
        (lib.mkIf (sso.provider != null) {
          script = lib.mkAfter ''
            nextcloud-occ user_oidc:provider Kanidm \
              --clientid=${client.id} \
              --clientsecret-file=${client.secret} \
              --discoveryuri=${client.issuer}/.well-known/openid-configuration \
              --mapping-uid=preferred_username \
              --unique-uid=0
          '';
        })
        (lib.mkIf (hasSecret key) {
          serviceConfig.LoadCredential = [ "token:${config.sops.secrets.${key}.path}" ];
          script = lib.mkAfter ''
            nextcloud-occ config:app:set serverinfo token --value="$(cat "$CREDENTIALS_DIRECTORY/token")"
          '';
        })
        # the owner's choices from .config/nextcloud: apps (+name on, -name off) and config.json (occ config:import)
        {
          # nextcloud can't read the 0700 home, so the manager mounts the checkout's folder in as root
          serviceConfig.BindReadOnlyPaths = [ "-${lib.head dotfiles}/.config/nextcloud:${settings}" ];
          script = lib.mkAfter ''
            if [ -f ${settings}/apps ]; then
              while read -r line; do
                line=''${line%%#*}
                line=''${line//[[:space:]]/}
                case $line in
                  "") ;;
                  +*) nextcloud-occ app:enable "''${line#+}" ;;
                  -*) nextcloud-occ app:disable "''${line#-}" ;;
                  *) echo "<4>.config/nextcloud/apps: $line: start it with + or -" ;;
                esac || echo "<4>.config/nextcloud/apps: $line: occ failed"
              done < ${settings}/apps
            fi
            if [ -f ${settings}/config.json ]; then
              nextcloud-occ config:import ${settings}/config.json || echo "<4>.config/nextcloud/config.json: import failed"
            fi
          '';
        }
      ];
      # the setup applies a changed apps or config.json
      systemd.paths.nextcloud-setup = {
        wantedBy = [ "paths.target" ];
        pathConfig.PathChanged = [
          "${home}/.config/nextcloud/apps"
          "${home}/.config/nextcloud/config.json"
        ];
      };

      # ── secrets ────────
      sops.secrets.${key} = lib.mkIf (hasSecret key) { };

      sops.templates."nextcloud.json" = lib.mkIf (mail != null) {
        owner = "nextcloud";
        content = lib.toJSON {
          mail_smtpname = mail.login;
          mail_smtppassword = mail.token;
        };
      };

      # ── login ────────
      axon.sso.clients.nextcloud = {
        service = "cloud";
        redirects = [ "${route.url}/apps/user_oidc/code" ];
      };

      # ── data ────────
      axon.spaces.nextcloud = {
        user = "nextcloud";
        group = "nextcloud";
        mode = "0750";
        units = [
          "nextcloud-cron"
          "nextcloud-setup"
          "nextcloud-update-db"
          "phpfpm-nextcloud"
        ];
      };

      axon.databases = [ "nextcloud" ];

      axon.persist.state.directories = [
        {
          directory = "/var/lib/nextcloud";
          user = "nextcloud";
          group = "nextcloud";
          mode = "0750";
        }
      ];

      # ── contracts ────────
      axon.contained.cloud = {
        user = "nextcloud";
        # its login provider, through the gateway, which then serves it every route as a tailnet client
        ports = lib.optional (sso.provider != null) 443;
      };

      # ── registration ────────
      axon.services.cloud = {
        # nginx is the module's front for PHP; nothing else here runs one
        units = [
          "nextcloud-cron"
          "nextcloud-setup"
          "nextcloud-update-db"
          "nginx"
          "phpfpm-nextcloud"
          "redis-nextcloud"
        ];
        route = {
          inherit port;
          # share links work without Tailscale; paths from a recorded share session, to redo at each major
          public = true;
          publicPaths = [
            "/s/"
            "/public.php/dav/files/"
            "/apps/files_sharing/publicpreview/"
            "/apps/text/public/"
            "/avatar/guest/"
            "/apps/theming/theme/"
            "/apps/theming/css/"
            "/apps/theming/icon"
            "/apps/theming/favicon"
            "/apps/theming/image/"
            "/dist/"
            "/core/js/"
            "/core/css/"
            "/core/img/"
            "/core/fonts/"
            "/core/l10n/"
            "/apps/*/js/"
            "/apps/*/css/"
            "/apps/*/img/"
            "/apps/*/l10n/"
          ];
          # / redirects to https on this plain http port
          health = "/status.php";
        };
        dashboard = {
          name = "Nextcloud";
          group = "Files";
          icon = "nextcloud.svg";
          key = true;
        };
        backup = {
          paths = [
            data
            "/var/lib/nextcloud"
          ];
          # rebuilt from the files
          exclude = [ "${data}/data/appdata_*/preview" ];
        };
      };
    };
}
