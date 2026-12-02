#!/bin/zsh
# Installs, upgrades, opens, uninstalls and zaps the dew cask for real, from this checkout. It replaces any Dew in
# /Applications and deletes Dew's data: run it only on a throwaway Mac (a fresh VM), never on one someone uses.
#
#   zsh tests/install-check.zsh OUTDIR [OLD_VERSION OLD_SHA256]
#
# OLD_VERSION / OLD_SHA256 (`short,build` and the zip's SHA-256) name an older release still on the server: the cask
# is installed at it first, then upgraded to the checkout's version. Without them the upgrade step is skipped.
# The tap is added from this checkout (as computer-agent-labs/tap) for the run and removed at the end.
set -u
out=${1:?OUTDIR}; old=${2:-}; old_sha=${3:-}
mkdir -p "$out"; out=${out:A}
here=${0:A:h:h}
exec > >(tee "$out/install-check.log") 2>&1

export HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_ENV_HINTS=1 HOMEBREW_NO_INSTALL_CLEANUP=1
cask=computer-agent-labs/tap/dew
app=/Applications/Dew.app
fails=0
step() { print -P "\n%B== $*%b" }
ok() { print "ok: $*" }
fail() { print "FAIL: $*"; fails=$((fails + 1)) }
build_of() { /usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist" 2>/dev/null }
# Every path the cask's zap lists, expanded (globs included), one per line.
zap_paths() {
  awk '/zap trash: \[/ { on = 1; next } on && /\]/ { on = 0 } on' "$tapdir/Casks/dew.rb" |
    sed -n 's/^ *"\(.*\)",$/\1/p' | while read -r p; do
    p=${p/#\~/$HOME}
    for f in ${~p}(N); do print -r -- "$f"; done
  done
}

step "macOS and Homebrew"
sw_vers; uname -m
brew update --quiet >/dev/null 2>&1 || print "brew update failed; carrying on with $(brew --version | head -1)"
brew --version | head -1
[[ -e $app ]] && { print "Dew is already in /Applications: refusing (throwaway Macs only)"; exit 2 }

step "tap this checkout"
work=$(mktemp -d)
git clone -q "$here" "$work/homebrew-tap"
brew tap computer-agent-labs/tap "$work/homebrew-tap" || { fail "brew tap"; exit 1 }
tapdir=$(brew --repository computer-agent-labs/tap)
cur_version=$(sed -n 's/^  version "\(.*\)"$/\1/p' "$tapdir/Casks/dew.rb")
print "cask version: $cur_version"

step "brew style"
brew style computer-agent-labs/tap && ok "style" || fail "brew style"

if [[ -n $old ]]; then
  step "install the older release ($old)"
  git -C "$tapdir" -c user.name=t -c user.email=t@t commit -q --allow-empty -m base
  sed -i '' -e "s/^  version \".*\"$/  version \"$old\"/" -e "s/^  sha256 \".*\"$/  sha256 \"$old_sha\"/" "$tapdir/Casks/dew.rb"
  git -C "$tapdir" -c user.name=t -c user.email=t@t commit -qam "pin $old"
  # Fully qualified, as people type it: Homebrew trusts the cask from the name.
  brew install --cask $cask && ok "install $old" || fail "install $old"
  [[ $(build_of) == ${old#*,} ]] && ok "Dew.app is build ${old#*,}" || fail "Dew.app is build $(build_of), not ${old#*,}"
  git -C "$tapdir" reset -q --hard HEAD~1

  step "upgrade to $cur_version"
  brew outdated --cask; print "(plain outdated: auto_updates casks are left to the app)"
  brew outdated --cask --greedy | tee "$work/outdated"
  grep -q "dew" "$work/outdated" && ok "--greedy lists dew" || fail "--greedy doesn't list dew"
  brew upgrade --cask --greedy $cask && ok "upgrade" || fail "brew upgrade"
  [[ $(build_of) == ${cur_version#*,} ]] && ok "Dew.app is build ${cur_version#*,}" || fail "Dew.app is build $(build_of)"
else
  step "install $cur_version"
  brew install --cask $cask && ok "install" || fail "install"
fi

step "the installed app"
brew info --cask $cask | head -8
codesign --verify --deep --strict "$app" && ok "codesign" || fail "codesign"
spctl -a -vv -t exec "$app" 2>&1; spctl -a -t exec "$app" 2>/dev/null && ok "Gatekeeper accepts it" || fail "spctl"
xattr -p com.apple.quarantine "$app" >/dev/null 2>&1 && ok "quarantined, as a download should be" || print "no quarantine attribute"
xcrun stapler validate "$app" 2>&1 | tail -1

step "open Dew (analytics off), so it writes its data"
# The first-open prompt has nobody to answer it here; the check above already covered Gatekeeper.
xattr -dr com.apple.quarantine "$app"
# A --user-data-dir launch's settings file, which the zap's glob must catch.
defaults write com.dewbrowser.macos.profile.0123456789abcdef01234567 installCheck -bool true
launchctl setenv DO_NOT_TRACK 1
open -g "$app"
sleep 40
screencapture -x "$out/dew-open.png" 2>/dev/null
osascript -e 'tell application id "com.dewbrowser.macos" to quit' 2>/dev/null
for i in {1..20}; do pgrep -qf "$app/Contents/MacOS/Dew" || break; sleep 1; done
pkill -f "$app/Contents/MacOS/Dew" 2>/dev/null
launchctl unsetenv DO_NOT_TRACK
sleep 2
print "zap paths present after a launch:"; zap_paths | tee "$work/present"
[[ -d "$HOME/Library/Application Support/Dew" ]] && ok "data folder written" || fail "no ~/Library/Application Support/Dew"
print "\nDew-named items in ~/Library not in the zap list:"
find ~/Library -maxdepth 3 \( -iname '*dewbrowser*' -o -iname 'Dew' -o -iname 'Dew.*' \) 2>/dev/null | grep -vxFf "$work/present" | grep -v '/Dew/' || print "(none)"

step "uninstall keeps the data"
brew uninstall --cask $cask && ok "uninstall" || fail "uninstall"
[[ ! -e $app ]] && ok "Dew.app gone" || fail "Dew.app still there"
[[ -d "$HOME/Library/Application Support/Dew" ]] && ok "data kept" || fail "data gone after a plain uninstall"

step "install again, then uninstall --zap"
brew install --cask $cask >/dev/null && ok "reinstall" || fail "reinstall"
brew uninstall --zap --cask $cask && ok "uninstall --zap" || fail "uninstall --zap"
[[ ! -e $app ]] && ok "Dew.app gone" || fail "Dew.app still there"
left=$(zap_paths)
[[ -z $left ]] && ok "every zap path gone" || { fail "left after zap:"; print -r -- "$left" }

step "audit and livecheck"
# Installing trusts the cask; zapping it took that away again.
brew trust --cask $cask
brew audit --cask --strict --online $cask && ok "audit" || fail "brew audit"
brew livecheck --cask $cask

step "clean up"
brew untap computer-agent-labs/tap >/dev/null
rm -rf "$work"
print "\n$fails failed"
exit $(( fails > 0 ))
