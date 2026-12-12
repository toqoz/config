{ ... }:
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
}
