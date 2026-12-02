cask "dew@nightly" do
  version "0.0.198,238"
  sha256 "f973462141f1dd361fb0024eaf01d3521ece82e97a06fe217494a98798c148e1"

  url "https://updates.dewbrowser.com/releases/Dew-#{version.csv.first}-#{version.csv.second}.zip"
  name "Dew Nightly"
  desc "Nightly builds of the calm browser where agents take care of your work"
  homepage "https://dewbrowser.com/"

  livecheck do
    url "https://updates.dewbrowser.com/beta/appcast.xml"
    strategy :sparkle
  end

  auto_updates true
  conflicts_with cask: "dew"
  depends_on arch: :arm64
  depends_on macos: :sequoia

  app "Dew.app"

  # Nightly updates on when this cask is newly chosen. Its upgrades and reinstalls leave them alone, so turning them
  # off in Settings sticks: DewHomebrewCask says this cask has already set them.
  postflight_steps do
    run "/bin/sh",
        args:           ["-c", <<~SH, "sh", "{{token}}"],
          d=com.dewbrowser.macos
          [ "$(/usr/bin/defaults read $d DewHomebrewCask 2>/dev/null)" = "$1" ] && exit 0
          /usr/bin/defaults write $d DewNightlyUpdates -bool true
          /usr/bin/defaults write $d DewNightlyUpdatesChosen -bool true
          /usr/bin/defaults write $d DewHomebrewCask -string "$1"
        SH
        writable_paths: ["Library/Preferences/com.dewbrowser.macos.plist"],
        writable_base:  :home
  end

  # Notes the newest build that had Dew's data (Dew may have updated itself past this cask's version), so the dew
  # cask can refuse to put an older stable build over it.
  uninstall_preflight_steps do
    run "/bin/sh",
        args:           ["-c", <<~SH, "sh", "{{appdir}}/Dew.app/Contents/Info.plist"],
          d=com.dewbrowser.macos
          build=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$1" 2>/dev/null) || exit 0
          noted=$(/usr/bin/defaults read $d DewHomebrewNightlyBuild 2>/dev/null) || noted=0
          [ "$build" -gt "$noted" ] 2>/dev/null && /usr/bin/defaults write $d DewHomebrewNightlyBuild -int "$build"
          exit 0
        SH
        writable_paths: ["Library/Preferences/com.dewbrowser.macos.plist"],
        writable_base:  :home
  end

  zap trash: [
    "~/Library/Application Support/Dew",
    "~/Library/Caches/com.dewbrowser.macos",
    "~/Library/Caches/Dew",
    "~/Library/HTTPStorages/com.dewbrowser.macos",
    "~/Library/HTTPStorages/com.dewbrowser.macos.binarycookies",
    "~/Library/Preferences/com.dewbrowser.macos.plist",
    "~/Library/Preferences/com.dewbrowser.macos.profile.*.plist",
    "~/Library/Saved Application State/com.dewbrowser.macos.savedState",
    "~/Library/WebKit/com.dewbrowser.macos",
  ]
end
