{ config, lib, pkgs, ... }:
let
  # AGP 9.5's default NDK. AGP uses it to strip packaged native libs, and
  # cargo-ndk needs r27+ for Rust cross-builds.
  ndkVersion = "28.2.13676358";
in
{
  my.unfreePackages = [
    "android-cli"
  ];

  # Cross-builds Rust crates against the SDK's NDK (cargo comes from rustup).
  home.packages = [ pkgs.cargo-ndk ];

  # Android SDK + emulator via tadfisher/android-nixpkgs.
  # SDK is materialized at `~/.local/share/android` (the module default) and
  # exports ANDROID_HOME / ANDROID_SDK_ROOT.
  android-sdk = {
    enable = true;
    packages = sdk: with sdk; [
      cmdline-tools-latest
      platform-tools
      build-tools-35-0-0
      build-tools-36-0-0
      platforms-android-36
      platforms-android-37-1
      sdk."ndk-${lib.replaceStrings [ "." ] [ "-" ] ndkVersion}"
      emulator
      # whit's stories check boots `default`; its Japanese input check boots
      # `google_apis`, so both variants stay in the SDK. forge01 needs the
      # android-36 `default` image for the same AOSP-based checks.
      system-images-android-35-default-arm64-v8a
      system-images-android-35-google-apis-arm64-v8a
      system-images-android-36-default-arm64-v8a
      system-images-android-36-google-apis-playstore-arm64-v8a
    ];
  };

  home.sessionVariables.ANDROID_NDK_HOME = "${config.android-sdk.path}/ndk/${ndkVersion}";
}
