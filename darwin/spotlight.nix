{ config, lib, pkgs, ... }:
let
  user = config.system.primaryUser;
  home = config.users.users.${user}.home;

  # Folders kept out of the Spotlight index (System Settings > Spotlight >
  # Search Privacy). Dot-directories such as ~/.claude are not indexed anyway.
  # Additive: entries added in System Settings are kept.
  exclusions = [
    "${home}/src"
  ];

  volumeConfig = "/System/Volumes/Data/.Spotlight-V100/VolumeConfiguration.plist";
in
{
  system.defaults.CustomUserPreferences = {
    # Use Spotlight as an app launcher only. Despite its name,
    # EnabledPreferenceRules lists the result sources Spotlight *hides*
    # (macOS 26+). Keep "System.applications" out of this list.
    # "Custom.relatedContents" is the "Show Related Content" toggle
    # (web and partner suggestions).
    "com.apple.Spotlight" = {
      EnabledPreferenceRules = [
        "Custom.relatedContents"
        "System.files"
        "System.folders"
        "System.iphoneApps"
        "System.menuItems"
        "com.apple.AddressBook"
        "com.apple.AppStore"
        "com.apple.Dictionary"
        "com.apple.MobileSMS"
        "com.apple.Music"
        "com.apple.Notes"
        "com.apple.Photos"
        "com.apple.Safari"
        "com.apple.VoiceMemos"
        "com.apple.calculator"
        "com.apple.games"
        "com.apple.helpviewer"
        "com.apple.iBooksX"
        "com.apple.iCal"
        "com.apple.mail"
        "com.apple.mobilephone"
        "com.apple.podcasts"
        "com.apple.reminders"
        "com.apple.shortcuts"
        "com.apple.systempreferences"
        "com.apple.tips"
      ];
    };

    # Spotlight "Help Apple Improve Search": 1 = on, 2 = off.
    "com.apple.assistant.support" = {
      "Search Queries Data Sharing Status" = 2;
    };
  };

  # The plist is TCC-protected: this needs Full Disk Access for the terminal
  # that runs `switch`. mds re-reads the exclusions when it restarts.
  system.activationScripts.postActivation.text = lib.mkAfter ''
    spotlight_rc=0
    ${pkgs.bash}/bin/bash ${../scripts/spotlight-exclusions.sh} \
      ${lib.escapeShellArg volumeConfig} \
      ${lib.escapeShellArgs exclusions} || spotlight_rc=$?
    case "$spotlight_rc" in
      0)
        echo "Spotlight exclusions updated; restarting mds..." >&2
        /usr/bin/killall mds || true
        ;;
      3) ;;
      *)
        echo "Warning: Spotlight exclusions were not applied (Full Disk Access for this terminal?)." >&2
        ;;
    esac
  '';
}
