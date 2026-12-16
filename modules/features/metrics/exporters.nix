# Exporters for Prometheus, on the overlay only: the system with its services and timers, the
# disks' SMART health, and Postgres where the host keeps axon.databases.
{ lib, ... }:
{
  flake.modules.nixos.metrics =
    { config, pkgs, ... }:
    let
      inherit (config.axon)
        databases
        disk
        spacePath
        spaces
        ;
      inherit (config.axon.registry.metrics) metrics;
      dir = "/run/prometheus-node-exporter-text";
      exporters = config.services.prometheus.exporters;

      # one mountpoint per data disk; other spaces remount its filesystem or bind the boot disk's
      firsts = lib.mapAttrsToList (_: fs: spacePath (lib.head (lib.attrNames fs.spaces))) (
        lib.filterAttrs (label: fs: label != "boot" && fs.spaces != { }) disk
      );
      repeated = lib.subtractLists firsts (
        lib.mapAttrsToList (_: space: space.path) (
          lib.filterAttrs (_: space: space.disk != null || space.fallback) spaces
        )
      );
      nested = map (path: "${lib.escapeRegex path}/.+") firsts;
      excluded = lib.concatStringsSep "|" (
        [ "/(dev|proc|run|sys|etc|root|var|nix|home|persist)" ] ++ map lib.escapeRegex repeated ++ nested
      );
    in
    {
      # ── service ────────
      services.prometheus.exporters = {
        node = {
          enable = true;
          inherit (metrics.node) port;
          # services for UnitFailed, timers for the dumps' last run; other units only add series
          enabledCollectors = [ "systemd" ];
          extraFlags = [
            "--collector.filesystem.mount-points-exclude=^(${excluded})($|/)"
            "--collector.textfile.directory=${dir}"
            "--collector.systemd.unit-include=.+[.](service|timer)"
          ];
        };
        smartctl = {
          enable = true;
          inherit (metrics.smartctl) port;
          # at info it logs every disk it finds on each rescan, every few minutes
          extraFlags = [ "--log.level=warn" ];
        };
        # its default connection: the postgres role over the local socket
        postgres = lib.mkIf (databases != [ ]) {
          enable = true;
          runAsLocalSuperUser = true;
        };
      };

      # ── units ────────
      systemd.tmpfiles.rules = [ "d ${dir} 0755 root root -" ];

      # ── system ────────
      # RAPL's energy counters are root-only (CVE-2020-8694), and the rapl collector exports nothing while one zone
      # is unreadable; sysfs takes no ACL, so its group reads them
      services.udev.extraRules = ''
        ACTION=="add", SUBSYSTEM=="powercap", TEST=="energy_uj", RUN+="${pkgs.coreutils}/bin/chgrp ${exporters.node.group} /sys%p/energy_uj", RUN+="${pkgs.coreutils}/bin/chmod 0440 /sys%p/energy_uj"
      '';

      # ── contracts ────────
      axon.overlay.tcpPorts = [
        exporters.node.port
        exporters.smartctl.port
      ]
      ++ lib.optional (databases != [ ]) exporters.postgres.port;

    };
}
