# Browser policies (about:policies); profile prefs are in the dotfiles (user.js).
{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  axon.schema.browser = {
    options.zen.cookies = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "https://kagi.com" ];
      description = "More sites whose cookies outlive the session, as origins; local files and the cluster's domain always do.";
    };
  };

  flake.modules.homeManager.browser =
    { osConfig, ... }:
    let
      inherit (osConfig.axon) overlay zen;
      inherit (osConfig.axon.cluster) domain;
    in
    {
      programs.zen-browser.policies = {
        AIControls.Default.Value = "blocked";
        AutofillAddressEnabled = false;
        AutofillCreditCardEnabled = false;
        BrowserDataBackup = {
          AllowBackup = false;
          AllowRestore = false;
        };
        Cookies = {
          Allow = [
            "file:///"
          ]
          ++ zen.cookies
          ++ lib.optionals (domain != null) [
            "https://${domain}"
          ];
          Behavior = "reject-tracker-and-partition-foreign";
          BehaviorPrivateBrowsing = "reject-tracker-and-partition-foreign";
        };
        DisableAppUpdate = true;
        DisableFeedbackCommands = true;
        DisableFirefoxStudies = true;
        DisableSetDesktopBackground = true;
        DisableTelemetry = true;
        # on the tailnet lookups use its DNS, which the gateway filters
        DNSOverHTTPS = {
          Enabled = overlay.network == null;
          ProviderURL = "https://mozilla.cloudflare-dns.com/dns-query";
          Fallback = true;
        };
        DontCheckDefaultBrowser = true;
        EnableTrackingProtection = {
          Category = "strict";
          BaselineExceptions = true;
        };
        FirefoxSuggest = {
          WebSuggestions = false;
          SponsoredSuggestions = false;
          ImproveSuggest = false;
        };
        InstallAddonsPermission.Default = false;
        NetworkPrediction = false;
        NewTabPage = false;
        OverrideFirstRunPage = "";
        OverridePostUpdatePage = "";
        Permissions = {
          Location.BlockNewRequests = true;
          Notifications.BlockNewRequests = true;
          VirtualReality.BlockNewRequests = true;
          ScreenShare.BlockNewRequests = true;
        };
        PictureInPicture.Enabled = false;
        PromptForDownloadLocation = true;
        SanitizeOnShutdown = {
          Cache = true;
          Cookies = true;
          FormData = true;
          History = true;
          Sessions = false;
          SiteSettings = false;
        };
        SearchSuggestEnabled = false;
        ShowHomeButton = true;
        SkipTermsOfUse = true;
        StartDownloadsInTempDirectory = true;
        VisualSearchEnabled = false;
        UserMessaging = {
          WhatsNew = false;
          ExtensionRecommendations = false;
          FeatureRecommendations = false;
          UrlbarInterventions = false;
          SkipOnboarding = true;
          MoreFromMozilla = false;
          FirefoxLabs = false;
        };
      };
    };
}
