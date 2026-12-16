# Kanidm at auth.<domain>: the one login for every service that has one (axon.sso).
# Reach: public, its own login.
# In its UI only: people and their groups, backed up through its nightly online backup.
# By hand: people with the kanidm CLI, in family; admins holds only the person kept for admin work; recovery mails: a service account in idm_message_senders, its read-write API token in auth/mail-sender, `kanidm system domain set-allow-account-recovery true`.
{ lib, ... }:
{
  flake.modules.nixos.gateway =
    { config, pkgs, ... }:
    let
      inherit (config.axon)
        domain
        hasSecret
        mail
        sso
        ;
      inherit (config.axon.services.auth.route) host url;
      inherit (config.services.kanidm.server.settings) online_backup;
      port = 8443;
      cert = "/var/lib/acme/${domain}";
      icons = pkgs.fetchFromGitHub {
        owner = "homarr-labs";
        repo = "dashboard-icons";
        rev = "f222c55843b888a82e9f2fe2697365841cbe6025";
        sparseCheckout = [ "svg" ];
        hash = "sha256-VcrGKm0smvXDKbs7hGLhoh+5doJd2gMXqTNMUivnQf4=";
      };
      # the icons named sh-<name>
      selfhst = pkgs.fetchFromGitHub {
        owner = "selfhst";
        repo = "icons";
        rev = "df3405588e6916d3393b12be0f348c21e028cc08";
        sparseCheckout = [ "svg" ];
        hash = "sha256-q0VEihB1ePDG3686KzQ5YDSTaYNQ2eS9r54975rojVQ=";
      };
      sends = mail != null && hasSecret "auth/mail-sender";
    in
    {
      # ── service ────────
      services.kanidm = {
        package = pkgs.kanidmWithSecretProvisioning_1_12;
        server = {
          enable = true;
          settings = {
            # the WebAuthn id every passkey is bound to: changing it breaks them all
            domain = host;
            origin = url;
            bindaddress = "127.0.0.1:${toString port}";
            tls_chain = "${cert}/fullchain.pem";
            tls_key = "${cert}/key.pem";
            # logs the client, not the proxy; a client can set the first address through the tunnel
            http_client_address_info.x-forward-for = [ "127.0.0.1" ];
            online_backup = {
              # beside the state, not in it: inside, the first switch creates it before the state's
              # mount, which then hides it, and kanidm's sandbox fails to start
              path = "/var/lib/kanidm-backups";
              # restic keeps the history
              versions = 1;
            };
          };
        };
        client = {
          enable = true;
          settings.uri = url;
        };
        provision = {
          enable = true;
          adminPasswordFile = config.sops.secrets."auth/admin-password".path;
          idmAdminPasswordFile = config.sops.secrets."auth/idm-admin-password".path;
          groups = lib.genAttrs [ "family" "admins" ] (_: {
            overwriteMembers = false;
          });
          systems.oauth2 = lib.mapAttrs (_: client: {
            inherit (client) displayName;
            originUrl = client.redirects;
            originLanding = client.landing;
            basicSecretFile = client.secret;
            imageFile = lib.mapNullable (
              icon:
              if lib.hasPrefix "sh-" icon then
                "${selfhst}/svg/${lib.removePrefix "sh-" icon}"
              else
                "${icons}/svg/${icon}"
            ) client.icon;
            preferShortUsername = true;
            allowInsecureClientDisablePkce = !client.pkce;
            scopeMaps.${client.group} = [
              "openid"
              "profile"
              "email"
              "groups"
            ];
          }) sso.clients;
        };
      };

      # ── units ────────
      systemd.services.kanidm = {
        # the certificate exists, a placeholder at first, once acme-<domain> ran
        wants = [ "acme-${domain}.service" ];
        after = [ "acme-${domain}.service" ];
        # the certificate files belong to Caddy's group
        serviceConfig.SupplementaryGroups = [ config.services.caddy.group ];
      };
      # Kanidm reads its certificate only when it starts
      security.acme.certs.${domain}.reloadServices = [ "kanidm.service" ];

      # the NixOS module and its provisioning run no mail sender
      systemd.services.kanidm-mail-sender = lib.mkIf sends {
        description = "Send Kanidm's queued mails";
        wantedBy = [ "multi-user.target" ];
        # it reaches Kanidm at the client config's uri (/etc/kanidm/config), through Caddy
        after = [
          "kanidm.service"
          "caddy.service"
        ];
        # at info it logs each queue check
        environment.RUST_LOG = "kanidm_client=warn,kanidm_mail_sender=warn";
        serviceConfig = {
          DynamicUser = true;
          LoadCredential = "config:${config.sops.templates."kanidm-mail-sender.toml".path}";
          ExecStart = "${lib.getExe' config.services.kanidm.package "kanidm-mail-sender"} -m %d/config";
          Restart = "on-failure";
        };
      };

      # ── secrets ────────
      sops.secrets = {
        "auth/admin-password".owner = "kanidm";
        "auth/idm-admin-password".owner = "kanidm";
      }
      // lib.mapAttrs' (
        _: client:
        lib.nameValuePair client.key {
          owner = client.user;
          group = "kanidm";
          mode = "0440";
        }
      ) sso.clients
      // lib.optionalAttrs sends { "auth/mail-sender" = { }; };
      sops.templates."kanidm-mail-sender.toml" = lib.mkIf sends {
        content = ''
          token = "${config.sops.placeholder."auth/mail-sender"}"
          # once a minute, not every 5 seconds: Kanidm logs each queue check at info
          schedule = "0 * * * * * *"
          instance_display_name = "${domain}"
          instance_url = "${url}"
          mail_from_address = "auth@${domain}"
          mail_reply_to_address = "auth@${domain}"
          mail_relay = "${if mail.tls then "smtps" else "smtp"}://${mail.host}:${toString mail.port}"
          mail_username = "${mail.login}"
          mail_password = "${mail.token}"
        '';
        restartUnits = [ "kanidm-mail-sender.service" ];
      };

      # ── data ────────
      axon.persist.state.directories =
        map
          (directory: {
            inherit directory;
            user = "kanidm";
            group = "kanidm";
            mode = "0700";
          })
          [
            "/var/lib/kanidm"
            online_backup.path
          ];

      # ── contracts ────────
      axon.contained.auth.user = "kanidm";

      axon.sso.provider = {
        authorize = "${url}/ui/oauth2";
        token = "${url}/oauth2/token";
        userinfo = client: "${url}/oauth2/openid/${client}/userinfo";
        issuer = client: "${url}/oauth2/openid/${client}";
        # Kanidm lists groups as <name>@<its domain>
        group = group: "${group}@${host}";
        # provisioning runs in Kanidm's start, so clients exist once it's up; they reach it through Caddy
        units = [
          "kanidm.service"
          "caddy.service"
        ];
      };

      axon.secretKinds = {
        "auth/admin-password".kind = "random";
        "auth/idm-admin-password".kind = "random";
      }
      // lib.mapAttrs' (_: client: lib.nameValuePair client.key { kind = "random"; }) sso.clients;

      # ── registration ────────
      axon.services.auth = {
        units = [ "kanidm" ] ++ lib.optional sends "kanidm-mail-sender";
        route = {
          inherit port;
          tls = true;
          public = true;
          # its login page logs every visit without a session as an error
          health = "/status";
        };
        dashboard = {
          name = "Kanidm";
          group = "Infrastructure";
          icon = "kanidm.svg";
        };
        backup.paths = [ online_backup.path ];
      };

      # ── checks ────────
      warnings =
        lib.optional (mail != null && !hasSecret "auth/mail-sender")
          "hosts/${config.axon.host.name}/secrets.json: no auth/mail-sender, so Kanidm sends no recovery mails; add its mail sender's API token with `just secrets ${config.axon.host.name}`";
    };
}
