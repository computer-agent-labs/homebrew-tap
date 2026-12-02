cask "dew" do
  version "0.0.195,235"
  sha256 "6b68e983ca6f2ab509a282c0b7667547290cb814a634940b24ad8a37a5cbefde"

  url "https://updates.dewbrowser.com/releases/Dew-#{version.csv.first}-#{version.csv.second}.zip"
  name "Dew"
  desc "Calm browser where agents take care of your work"
  homepage "https://dewbrowser.com/"

  livecheck do
    url "https://updates.dewbrowser.com/stable/appcast.xml"
    strategy :sparkle
  end

  auto_updates true
  conflicts_with cask: "dew@nightly"
  depends_on arch: :arm64
  depends_on macos: :sequoia

  app "Dew.app"

  # Coming from dew@nightly: refuse a stable build older than the Nightly build that last had Dew's data (dew@nightly
  # notes it when it's uninstalled), since an older Dew can't safely open data a newer one wrote.
  preflight_steps do
    run "/bin/sh",
        args:           ["-c", <<~SH, "sh", "{{version}}"],
          nightly=$(/usr/bin/defaults read com.dewbrowser.macos DewHomebrewNightlyBuild 2>/dev/null) || exit 0
          build=${1#*,}
          [ "$nightly" -gt "$build" ] 2>/dev/null || exit 0
          cat >&2 <<EOF

          Dew's data on this Mac was last opened by Dew Nightly build $nightly, newer than this stable build $build.
          An older Dew can't safely open data a newer one wrote, so dew isn't installed.

          To keep your data, put Nightly back and move it to stable from inside Dew:
            brew install --cask computer-agent-labs/tap/dew@nightly
          then turn off Settings > General > Nightly updates. Dew stays on build $nightly and updates to stable
          once stable passes it. Or install dew again after a stable release past build $nightly.

          EOF
          exit 1
        SH
        print_stderr:   false,
        writable_paths: ["Library/Preferences/com.dewbrowser.macos.plist"],
        writable_base:  :home
  end

  # Coming from dew@nightly: Nightly updates off, so Dew keeps to stable releases from here.
  postflight_steps do
    run "/bin/sh",
        args:           ["-c", <<~SH],
          d=com.dewbrowser.macos
          if [ "$(/usr/bin/defaults read $d DewHomebrewCask 2>/dev/null)" = dew@nightly ]; then
            /usr/bin/defaults write $d DewNightlyUpdates -bool false
            /usr/bin/defaults write $d DewNightlyUpdatesChosen -bool true
            /usr/bin/defaults delete $d DewHomebrewCask
          fi
          /usr/bin/defaults delete $d DewHomebrewNightlyBuild 2>/dev/null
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
