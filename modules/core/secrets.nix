# One encrypted secrets.json per host, opened with the SSH host key as age identity: no key file
# to lose. The user's private key is a secret in it too, so editing needs no extra key material.
# Modules state in axon.secretKinds how install.sh makes a missing secret; none means typed.
{ inputs, lib, ... }:
{
  flake.modules.nixos.core =
    { config, pkgs, ... }:
    let
      inherit (config.axon) home host user;
      file = host.dir + "/secrets.json";
      exists = lib.pathExists file;
    in
    {
      imports = [ inputs.sops-nix.nixosModules.sops ];

      # ── contract ────────
      options.axon.secrets = lib.mkOption {
        type = lib.types.raw;
        readOnly = true;
        default = lib.optionalAttrs exists (removeAttrs (lib.importJSON file) [ "sops" ]);
        defaultText = "the key structure of secrets.json";
        description = ''
          The key structure of secrets.json, visible to evaluation because sops encrypts values, not
          keys: read it for data (which networks, backup targets, API keys); an extra that switches on
          with its secret reads axon.hasSecret, and a hard need declares its sops.secrets, so
          evaluation lists what is missing.
        '';
      };

      options.axon.hasSecret = lib.mkOption {
        type = lib.types.functionTo lib.types.bool;
        readOnly = true;
        default = name: lib.hasAttrByPath (lib.splitString "/" name) config.axon.secrets;
        defaultText = "whether secrets.json holds the secret";
        description = "Whether secrets.json holds the secret of this name (owner/name), for extras that switch on with their secret.";
      };

      options.axon.secretKinds = lib.mkOption {
        default = { };
        description = "How install.sh makes a secret a module can't do without, by its name (owner/name).";
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              kind = lib.mkOption {
                type = lib.types.enum [
                  "entered"
                  "random"
                  "password"
                ];
                default = "entered";
                description = "Typed in (entered), generated (random), or typed and stored as a crypt hash (password).";
              };
              field = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                example = "forge.runner";
                description = "The host.toml field (table.key) made together with the secret, which install.sh asks for with it.";
              };
            };
          }
        );
      };

      config = {
        # ── settings ────────
        sops = {
          defaultSopsFile = file;
          # JSON is YAML; sops-nix's JSON reader rejects nested keys these files use
          defaultSopsFormat = "yaml";
          validateSopsFiles = false;
        };
        environment.sessionVariables.SOPS_AGE_KEY_CMD = "ssh-to-age -private-key -i ${home}/.ssh/id_ed25519";
        environment.systemPackages = [
          pkgs.sops
          pkgs.ssh-to-age
        ];

        # ── secrets ────────
        sops.secrets."user/private-key" = {
          path = "${home}/.ssh/id_ed25519";
          owner = user.name;
          mode = "0600";
        };

        # ── checks ────────
        # sops-nix finds a missing key only at boot and then installs none of the host's secrets
        # (Tailscale's among them), so evaluation, and install.sh before it wipes, fails first
        assertions =
          let
            ours = lib.filter (secret: secret.sopsFile == file && secret.key != "") (
              lib.attrValues config.sops.secrets
            );
            missing = lib.filter (secret: !config.axon.hasSecret secret.key) ours;
          in
          [
            {
              assertion = exists;
              message = "hosts/${host.name}/secrets.json: missing; run `nix run .#install` for this host";
            }
            {
              assertion = !exists || missing == [ ];
              message = "hosts/${host.name}/secrets.json: missing ${
                lib.concatMapStringsSep ", " (secret: "'${secret.key}'") missing
              }; add them with `just secrets ${host.name}` (a/b is {\"a\": {\"b\": …}})";
            }
          ];
      };
    };
}
