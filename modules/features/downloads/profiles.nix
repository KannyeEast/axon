# Recyclarr applies .config/recyclarr/recyclarr.yml (own formats: settings.yml, custom-formats/) to
# Radarr and Sonarr on change and nightly, as TRaSH's guides move on; keys as !env_var <APP>_API_KEY.
{ lib, ... }:
{
  flake.modules.nixos.downloads =
    { config, pkgs, ... }:
    let
      inherit (config.axon)
        dotfiles
        hasSecret
        home
        host
        services
        ;
      state = "/var/lib/recyclarr";
      dir = "${home}/.config/recyclarr";
      names = [
        "radarr"
        "sonarr"
      ];
      secret = name: services.${name}.apiKey;
      # recyclarr.yml reads both keys; one unset fails the whole file
      missing = lib.filter (name: !hasSecret (secret name)) names;
    in
    lib.mkIf (config.axon.onDisk ? media) {
      # ── units ────────
      # not services.recyclarr: it takes its config as Nix and can't read the dotfile (ProtectHome)
      systemd.services.recyclarr = lib.mkIf (missing == [ ]) {
        description = "Apply the Radarr and Sonarr profiles from the checkout";
        after = [
          "radarr.service"
          "sonarr.service"
          "network-online.target"
        ];
        wants = [ "network-online.target" ];
        unitConfig.ConditionPathExists = "${dir}/recyclarr.yml";
        serviceConfig = {
          Type = "oneshot";
          DynamicUser = true;
          StateDirectory = "recyclarr";
          EnvironmentFile = config.sops.templates."recyclarr.env".path;
          # its config folder also keeps what it made; only systemd's own mount of it is ID-mapped
          Environment = "RECYCLARR_CONFIG_DIR=${state}";
          # its DynamicUser can't read the 0700 home, so the manager mounts the files in as root;
          # the folder from the checkout, as the one in the home holds links back into it
          BindReadOnlyPaths = [
            "${dir}/recyclarr.yml:${state}/recyclarr.yml"
            "-${dir}/settings.yml:${state}/settings.yml"
            "-${lib.head dotfiles}/.config/recyclarr/custom-formats:${state}/custom-formats"
          ];
          ExecStart = "${lib.getExe pkgs.recyclarr} sync";
        };
      };
      systemd.timers.recyclarr = lib.mkIf (missing == [ ]) {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "03:00";
          Persistent = true;
        };
      };
      systemd.paths.recyclarr = lib.mkIf (missing == [ ]) {
        wantedBy = [ "paths.target" ];
        pathConfig.PathChanged = [
          "${dir}/recyclarr.yml"
          "${dir}/settings.yml"
        ];
      };

      # ── secrets ────────
      sops.secrets = lib.mkIf (missing == [ ]) (lib.genAttrs (map secret names) (_: { }));
      sops.templates."recyclarr.env" = lib.mkIf (missing == [ ]) {
        content = lib.concatMapStrings (
          name: "${lib.toUpper name}_API_KEY=${config.sops.placeholder.${secret name}}\n"
        ) names;
      };

      # ── data ────────
      # which custom formats it made, so it can remove the ones a file no longer lists
      axon.persist.state.directories = lib.mkIf (missing == [ ]) [ "/var/lib/private/recyclarr" ];

      # ── checks ────────
      warnings =
        lib.optional (missing != [ ])
          "hosts/${host.name}/secrets.json: no ${
            lib.concatMapStringsSep ", " secret missing
          }, so Recyclarr doesn't run; add them with `just secrets ${host.name}`";
    };
}
