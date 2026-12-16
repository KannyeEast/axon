# The SMTP relay ([smtp]) every service's mail leaves through: a home connection can't deliver mail.
# One login sends from every service's address, so the relay must accept any sender on the domain.
{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  axon.schema.mail = {
    options.smtp = {
      host = mkOption {
        type = types.str;
        example = "smtp.example.com";
        description = "SMTP relay, reached with STARTTLS, or TLS on port 465; its login goes in secrets.json at mail/login and mail/token.";
      };
      port = mkOption {
        type = types.port;
        example = 587;
        description = "SMTP relay port.";
      };
    };
  };

  flake.modules.nixos.mail =
    { config, ... }:
    let
      inherit (config.axon)
        host
        hostsWith
        smtp
        ;
      ph = config.sops.placeholder;
      monitors = hostsWith "monitoring";
    in
    {
      # ── secrets ────────
      sops.secrets = {
        "mail/login" = { };
        "mail/token" = { };
      };

      # ── contracts ────────
      axon.mail = {
        inherit (smtp) host port;
        login = ph."mail/login";
        token = ph."mail/token";
      };

      # ── checks ────────
      warnings = lib.optional (
        monitors == { }
      ) "hosts/${host.name}/host.toml: no host lists monitoring, so alerts aren't mailed";
    };
}
