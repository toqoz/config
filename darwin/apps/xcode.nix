{ ... }:
{
  # Full Xcode (not just the Command Line Tools) for iOS/macOS app builds.
  # The activation that first installs Xcode stops at its license prompt,
  # because later brew commands refuse to run. Run once by hand, then switch
  # again:
  #   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
  #   sudo xcodebuild -license accept
  #   xcodebuild -downloadPlatform iOS
  my.apps.xcode.appId = "com.apple.dt.Xcode";

  # masApps needs the mas CLI and an App Store sign-in. Declare mas so
  # `cleanup = "uninstall"` does not remove it after brew bundle installs it.
  homebrew.brews = [ "mas" ];
  homebrew.masApps.Xcode = 497799835;
}
