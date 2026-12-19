cask "dew@nightly" do
  on_arm do
    # Feed revision 194: the beta feed revision last read (bin/bump-dew refuses an older feed)
    version "0.0.297,350"
    sha256 "5e31637f628a3dd3e4963563ec6d68b12698e1d7b2e05a87b324b66db0eab970"

    # bin/bump-dew writes this line with the feed's zip: -arm64 at the end for a release also built for Intel.
    url "https://updates.dewbrowser.com/releases/Dew-#{version.csv.first}-#{version.csv.second}-arm64.zip"

    livecheck do
      url "https://updates.dewbrowser.com/beta/appcast.xml"
      strategy :sparkle
    end
  end
  on_intel do
    # Feed revision 21: the Intel beta feed revision last read (bin/bump-dew refuses an older feed)
    version "0.0.297,350"
    sha256 "5da12246a7a76ccabdd773c1f136dcf45f66d60b942c8d74e8aac4199fd28c08"

    url "https://updates.dewbrowser.com/releases/Dew-#{version.csv.first}-#{version.csv.second}-x86_64.zip"

    livecheck do
      url "https://updates.dewbrowser.com/x86_64/beta/appcast.xml"
      strategy :sparkle
    end
  end

  name "Dew Nightly"
  desc "Nightly builds of the calm browser where agents take care of your work"
  homepage "https://dewbrowser.com/"

  auto_updates true
  conflicts_with cask: "dew"
  depends_on macos: :sequoia

  app "Dew.app"

  # Refuses a build older than the newest one that had Dew's data (either cask notes the installed app's build when
  # it's uninstalled, reinstalls and upgrades included): an older Dew can't safely open data a newer one wrote. A
  # reinstall or upgrade has already emptied Dew.app by then; removing the empty folder lets a plain install work.
  preflight_steps do
    run "/bin/sh",
        args:           ["-c", <<~SH, "sh", "{{version}}", "{{token}}", "{{appdir}}/Dew.app"],
          newest=$(/usr/bin/defaults read com.dewbrowser.macos DewHomebrewNewestBuild 2>/dev/null) || exit 0
          build=${1#*,}
          [ "$newest" -gt "$build" ] 2>/dev/null || exit 0
          cat >&2 <<EOF

          Dew's data on this Mac was last opened by Dew build $newest, newer than build $build in $2.
          An older Dew can't safely open data a newer one wrote, so $2 isn't installed.
          EOF
          [ -d "$3" ] && rmdir "$3" 2>/dev/null && echo "The reinstall had already removed Dew.app; your data is kept." >&2
          cat >&2 <<EOF

          Run brew update, then brew install --cask computer-agent-labs/tap/$2 once it's past build $newest.
          EOF
          [ "$2" = dew@nightly ] || cat >&2 <<EOF
          Or install Nightly, which is usually ahead:
            brew install --cask computer-agent-labs/tap/dew@nightly
          To move to stable from there, turn off Settings > General > Nightly updates: Dew updates to stable once
          stable passes the build it has.
          EOF
          exit 1
        SH
        print_stderr:   false,
        writable_paths: ["Library/Preferences/com.dewbrowser.macos.plist"],
        writable_base:  :home
  end

  # Nightly updates on when this cask is newly chosen. Its upgrades and reinstalls leave them alone, so turning them
  # off in Settings sticks: DewHomebrewCask says this cask has already set them. The preflight let this build in, so
  # it's at least the noted one: the note is done with.
  postflight_steps do
    run "/bin/sh",
        args:           ["-c", <<~SH, "sh", "{{token}}"],
          d=com.dewbrowser.macos
          /usr/bin/defaults delete $d DewHomebrewNewestBuild 2>/dev/null
          [ "$(/usr/bin/defaults read $d DewHomebrewCask 2>/dev/null)" = "$1" ] && exit 0
          /usr/bin/defaults write $d DewNightlyUpdates -bool true
          /usr/bin/defaults write $d DewNightlyUpdatesChosen -bool true
          /usr/bin/defaults write $d DewHomebrewCask -string "$1"
        SH
        writable_paths: ["Library/Preferences/com.dewbrowser.macos.plist"],
        writable_base:  :home
  end

  # Notes the installed app's build (Dew may have updated itself past this cask's version), so neither cask puts an
  # older build over its data.
  uninstall_preflight_steps do
    run "/bin/sh",
        args:           ["-c", <<~SH, "sh", "{{appdir}}/Dew.app/Contents/Info.plist"],
          d=com.dewbrowser.macos
          build=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$1" 2>/dev/null) || exit 0
          noted=$(/usr/bin/defaults read $d DewHomebrewNewestBuild 2>/dev/null) || noted=0
          [ "$build" -gt "$noted" ] 2>/dev/null && /usr/bin/defaults write $d DewHomebrewNewestBuild -int "$build"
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
