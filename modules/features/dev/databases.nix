# pgweb at databases.<domain>: a read-only view of every database the host keeps (axon.databases).
# Reach: tailnet, the gateway's login.
{ lib, ... }:
{
  flake.modules.nixos.dev =
    { config, pkgs, ... }:
    let
      inherit (config.axon) databases host;
      port = 8083;
      # lib/pq sorts a URL's settings: the socket wins only over a host sorting before "/" ("-");
      # without a host, switching databases in the UI puts the database's name there
      bookmarks = pkgs.writeTextDir "${host.name}.toml" ''
        url = "postgres://pgweb@-/${lib.head databases}?host=/run/postgresql"
      '';
    in
    lib.mkIf (databases != [ ]) {
      # ── service ────────
      # named like the unit's dynamic user, so peer authentication lets it in
      services.postgresql.ensureUsers = [ { name = "pgweb"; } ];

      # ── units ────────
      # ensureUsers has no role memberships; reading isn't connecting, and Nextcloud's install takes
      # that right from everyone else on its database
      systemd.services.postgresql-setup.script = lib.mkAfter ''
        psql -tAc 'GRANT pg_read_all_data TO pgweb'
        ${lib.concatMapStrings (database: ''
          psql -tAc 'GRANT CONNECT ON DATABASE "${database}" TO pgweb'
        '') config.axon.databases}
      '';

      systemd.services.pgweb = {
        description = "Read-only view of the Postgres databases";
        wantedBy = [ "multi-user.target" ];
        requires = [ "postgresql.target" ];
        after = [ "postgresql.target" ];
        serviceConfig = {
          DynamicUser = true;
          Restart = "on-failure";
          # --lock-session would stop switching databases; below error it logs every request
          ExecStart = "${lib.getExe pkgs.pgweb} --bind=127.0.0.1 --listen=${toString port} --bookmarks-dir=${bookmarks} --bookmarks-only --bookmark=${host.name} --readonly --log-level=error";
        };
      };

      # ── registration ────────
      axon.services.databases = {
        units = [ "pgweb" ];
        route = {
          inherit port;
          # it shows this host's Postgres
          perHost = true;
        };
        dashboard = {
          name = "Databases";
          group = "Infrastructure";
          icon = "postgres.svg";
        };
      };
    };
}
