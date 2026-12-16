# Wheel debounce: drops the lone reverse ticks a worn mouse wheel slips in while scrolling.
# Settings: .config/wheel-debounce/config (device name = window in ms); without it nothing runs.
{ lib, ... }:
{
  flake.modules.nixos.input =
    { config, pkgs, ... }:
    let
      inherit (config.axon) home user;
      runtime = "/run/wheel-debounce";
      file = "${home}/.config/wheel-debounce/config";
      wheel-debounce = pkgs.runCommandCC "wheel-debounce" { } ''
        mkdir -p $out/bin
        $CC -O2 -Wall -Wextra -Werror -o $out/bin/wheel-debounce ${./_wheel-debounce.c}
      '';
    in
    {
      # libinput, hwdb, niri, keyd, input-remapper, makima, evsieve: none drops wheel ticks by time (DECISIONS.md)
      services.interception-tools = {
        enable = true;
        plugins = [
          wheel-debounce
          pkgs.util-linux
        ];
        udevmonConfig = ''
          - JOB: "intercept -g $DEVNODE | setpriv --reuid=65534 --regid=65534 --clear-groups --inh-caps=-all wheel-debounce ${runtime}/config $DEVNODE | uinput -d $DEVNODE"
            DEVICE:
              EVENTS:
                EV_REL: [REL_WHEEL]
        '';
      };

      systemd.services = {
        interception-tools = {
          unitConfig.ConditionPathExists = file;
          # the filter runs as nobody and can't read the home; read as the user, it only gets what they can.
          # Not RuntimeDirectory: systemd chowns that back to root before ExecStart, and nobody loses access
          serviceConfig.ExecStartPre = lib.getExe (
            pkgs.writeShellApplication {
              name = "wheel-debounce-config";
              runtimeInputs = [
                pkgs.coreutils
                pkgs.util-linux
              ];
              text = ''
                install -d -m 0750 -g 65534 ${runtime}
                setpriv --reuid=${user.name} --regid=users --init-groups cat ${file} > ${runtime}/config
                chgrp 65534 ${runtime}/config
                chmod 0640 ${runtime}/config
              '';
            }
          );
        };
        interception-tools-config = {
          description = "Restart the wheel filter on a new config";
          serviceConfig = {
            Type = "oneshot";
            # also starts it when the file appears after it found none
            ExecStart = "${pkgs.systemd}/bin/systemctl restart interception-tools.service";
          };
        };
      };
      systemd.paths.interception-tools-config = {
        wantedBy = [ "paths.target" ];
        pathConfig.PathChanged = [ file ];
      };
    };
}
