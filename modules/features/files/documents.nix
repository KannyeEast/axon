# Paperless-ngx at docs.<domain>: scanned documents, OCR'd and filed.
# Reach: tailnet, its own login; axon.sso's once an account is linked to it (My Profile).
# In its UI only: tags and metadata, backed up with the documents by the nightly export.
# By hand: `sudo paperless-manage createsuperuser`.
{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  axon.schema.files = {
    options.files.ocr = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [
        "deu"
        "eng"
      ];
      description = "Tesseract languages Paperless reads documents in; a list builds Tesseract, OCRmyPDF and Paperless from source, empty reads English with the cached packages.";
    };
  };

  flake.modules.nixos.files =
    { config, ... }:
    let
      inherit (config.axon)
        files
        routed
        services
        sso
        ;
      inherit (services.docs) route;
      port = 28981;
      provider = "kanidm";
      client = sso.clients.paperless;
      data = config.axon.spaces.paperless.path;
    in
    lib.mkIf (config.axon.host.class == "server") {
      # ── service ────────
      services.paperless = {
        enable = true;
        inherit port;
        mediaDir = "${data}/media";
        consumptionDir = "${data}/consume";
        database.createLocally = true;
        # the backup; Paperless stops while it runs
        exporter = {
          enable = true;
          directory = "${data}/export";
        };
        environmentFile = lib.mkIf (sso.provider != null) config.sops.templates."paperless.env".path;
        settings = {
          PAPERLESS_FILENAME_FORMAT = "{{ correspondent }}/{{ created_year }}/{{ title }}";
        }
        // lib.optionalAttrs (files.ocr != [ ]) {
          PAPERLESS_OCR_LANGUAGE = lib.concatStringsSep "+" files.ocr;
        }
        // lib.optionalAttrs routed {
          PAPERLESS_URL = route.url;
          # with a URL it answers only that name and localhost; the start page asks by address
          PAPERLESS_ALLOWED_HOSTS = "127.0.0.1";
        }
        // lib.optionalAttrs (sso.provider != null) {
          PAPERLESS_APPS = "allauth.socialaccount.providers.openid_connect";
          # a login the provider knows but no account here is linked to ends at "sign up closed"
          PAPERLESS_SOCIALACCOUNT_ALLOW_SIGNUPS = false;
        };
      };

      # ── secrets ────────
      sops.templates."paperless.env" = lib.mkIf (sso.provider != null) {
        # in single quotes systemd and paperless-manage's shell both take the JSON verbatim
        content = ''
          PAPERLESS_SOCIALACCOUNT_PROVIDERS='${
            lib.toJSON {
              openid_connect.APPS = [
                {
                  provider_id = provider;
                  name = "Kanidm";
                  client_id = client.id;
                  secret = client.placeholder;
                  settings = {
                    server_url = client.issuer;
                    # the provider requires it; allauth leaves it off
                    oauth_pkce_enabled = true;
                  };
                }
              ];
            }
          }'
        '';
        # paperless-manage reads it as the paperless user
        owner = "paperless";
        # only the web server logs people in
        restartUnits = [ "paperless-web.service" ];
      };

      # ── login ────────
      axon.sso.clients.paperless = {
        service = "docs";
        redirects = [ "${route.url}/accounts/oidc/${provider}/login/callback/" ];
      };

      # ── data ────────
      axon.spaces.paperless = {
        user = "paperless";
        group = "paperless";
        mode = "0750";
        units = [
          "paperless-consumer"
          "paperless-exporter"
          "paperless-scheduler"
          "paperless-task-queue"
          "paperless-web"
        ];
      };

      axon.databases = [ "paperless" ];

      axon.persist.state.directories = [
        {
          directory = config.services.paperless.dataDir;
          user = "paperless";
          group = "paperless";
          mode = "0750";
        }
      ];

      # ── registration ────────
      axon.services.docs = {
        units = [
          "paperless-consumer"
          "paperless-exporter"
          "paperless-scheduler"
          "paperless-secret-key"
          "paperless-task-queue"
          "paperless-web"
          "redis-paperless"
        ];
        route = {
          inherit port;
          gate = false;
        };
        dashboard = {
          name = "Paperless";
          group = "Files";
          icon = "paperless-ngx.svg";
          key = true;
        };
        backup.paths = [ "${data}/export" ];
      };
    };
}
