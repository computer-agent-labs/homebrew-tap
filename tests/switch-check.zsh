#!/bin/zsh
# Checks how brew and Dew's own updates share an install, and switching between dew and dew@nightly, for real, from
# this checkout. It replaces any Dew in /Applications and deletes Dew's data and settings: run it only on a throwaway
# Mac (a fresh VM), never on one someone uses.
#
#   zsh tests/switch-check.zsh OUTDIR STABLE_OLD STABLE_OLD_SHA256 NIGHTLY_OLD NIGHTLY_OLD_SHA256
#
# The *_OLD arguments (`short,build` and the zip's SHA-256) name an older release of each cask still on the server.
#
# 1. Dew updated itself (the app replaced by the cask's current build, as Sparkle does): `brew outdated --greedy`
#    doesn't list it and `brew upgrade --greedy` downloads nothing. With the app newer than the cask, brew leaves it.
# 2. dew@nightly turns Nightly updates on when installed. Opened, the older build updates itself through Sparkle, and
#    brew then has nothing to download. After Nightly updates are turned off in Settings, its reinstall and upgrade
#    leave them off.
# 3. The two casks conflict.
# 1c/2b. Either cask over data a newer build had (Nightly reached on the stable cask, or Dew updated past its cask) is
#    refused on reinstall.
# 4. dew over data a newer Nightly build had is refused, with the way back; Nightly back on top of it keeps settings.
# 5. dew once stable has caught up: installed, Nightly updates off.
# 6. stable to Nightly: on again. Zap clears the casks' notes with Dew's settings.
set -u
out=${1:?OUTDIR}; stable_old=${2:?STABLE_OLD}; stable_old_sha=${3:?}; nightly_old=${4:?NIGHTLY_OLD}; nightly_old_sha=${5:?}
mkdir -p "$out"; out=${out:A}
here=${0:A:h:h}
exec > >(tee "$out/switch-check.log") 2>&1

export HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_ENV_HINTS=1 HOMEBREW_NO_INSTALL_CLEANUP=1
tap=computer-agent-labs/tap
app=/Applications/Dew.app
domain=com.dewbrowser.macos
data="$HOME/Library/Application Support/Dew"
fails=0
step() { print -P "\n%B== $*%b" }
ok() { print "ok: $*" }
fail() { print "FAIL: $*"; fails=$((fails + 1)) }
check() { local what=$1; shift; if "$@"; then ok "$what"; else fail "$what"; fi }
build_of() { /usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist" 2>/dev/null }
pref() { defaults read $domain $1 2>/dev/null || print unset }
prefs() { print "  DewNightlyUpdates=$(pref DewNightlyUpdates) DewNightlyUpdatesChosen=$(pref DewNightlyUpdatesChosen)" \
  "DewHomebrewCask=$(pref DewHomebrewCask) DewHomebrewNewestBuild=$(pref DewHomebrewNewestBuild)" }
cask_version() { sed -n 's/^  version "\(.*\)"$/\1/p' "$tapdir/Casks/$1.rb" }
caskroom() { ls "$(brew --caskroom)/$1" 2>/dev/null | grep -v '^\.' | tr '\n' ' ' }
# Pins a cask in the tapped checkout to an older release, as a commit `unpin` drops.
pin() {
  sed -i '' -e "s/^  version \".*\"$/  version \"$2\"/" -e "s/^  sha256 \".*\"$/  sha256 \"$3\"/" "$tapdir/Casks/$1.rb"
  git -C "$tapdir" -c user.name=t -c user.email=t@t commit -qam "pin $1 $2"
}
unpin() { git -C "$tapdir" reset -q --hard base }

step "macOS and Homebrew"
sw_vers; uname -m
brew update --quiet >/dev/null 2>&1 || print "brew update failed; carrying on"
brew --version | head -1
[[ -e $app ]] && { print "Dew is already in /Applications: refusing (throwaway Macs only)"; exit 2 }

step "tap this checkout"
work=$(mktemp -d)
git clone -q "$here" "$work/homebrew-tap"
brew tap $tap "$work/homebrew-tap" || { fail "brew tap"; exit 1 }
tapdir=$(brew --repository $tap)
git -C "$tapdir" tag base
stable=$(cask_version dew); nightly=$(cask_version dew@nightly)
print "dew $stable, dew@nightly $nightly"
check "brew style" brew style $tap

step "1. Dew updates itself: brew keeps up without downloading"
pin dew $stable_old $stable_old_sha
brew install --cask $tap/dew >/dev/null && ok "install dew $stable_old" || fail "install dew $stable_old"
unpin
print "Caskroom: $(caskroom dew)"
# What Sparkle does: the app replaced in place by the newer build.
curl -sSfL -o "$work/new.zip" "https://updates.dewbrowser.com/releases/Dew-${stable%,*}-${stable#*,}.zip"
mkdir "$work/new" && ditto -x -k "$work/new.zip" "$work/new" && rm -rf "$app" && mv "$work/new/Dew.app" "$app"
check "the app is now build ${stable#*,}" test "$(build_of)" = "${stable#*,}"
brew outdated --cask --greedy --verbose | tee "$work/outdated"
check "--greedy doesn't list dew" eval '! grep -qE "^dew( |$)" "$work/outdated"'
brew upgrade --cask --greedy $tap/dew 2>&1 | tee "$work/upgrade"
check "upgrade downloaded nothing" eval '! grep -qE "Downloading|Fetching|Moving App" "$work/upgrade"'
print "Caskroom: $(caskroom dew)"
check "Caskroom now records $stable" eval '[[ "$(caskroom dew)" == *"$stable"* ]]'
check "the app is still build ${stable#*,}" test "$(build_of)" = "${stable#*,}"
brew info --cask $tap/dew | head -1

step "1b. the app newer than the cask: brew leaves it"
pin dew $stable_old $stable_old_sha
brew outdated --cask --greedy --verbose | tee "$work/outdated"
check "--greedy doesn't list dew" eval '! grep -qE "^dew( |$)" "$work/outdated"'
brew upgrade --cask --greedy $tap/dew 2>&1 | tail -3
check "the app is still build ${stable#*,}" test "$(build_of)" = "${stable#*,}"
unpin
prefs
check "the stable cask set no Nightly setting" test "$(pref DewNightlyUpdates)" = unset

step "1c. Nightly reached on the stable cask: reinstalling dew is refused"
# What Sparkle does after Nightly updates are turned on in Settings: the app replaced by a newer nightly build.
curl -sSfL -o "$work/nightly.zip" "https://updates.dewbrowser.com/releases/Dew-${nightly%,*}-${nightly#*,}.zip"
mkdir "$work/nightly" && ditto -x -k "$work/nightly.zip" "$work/nightly" && rm -rf "$app" && cp -R "$work/nightly/Dew.app" "$app"
check "the app is now build ${nightly#*,}" test "$(build_of)" = "${nightly#*,}"
brew reinstall --cask $tap/dew 2>&1 | tee "$work/refused"
check "reinstall refused" grep -q "newer than build ${stable#*,} in dew" "$work/refused"
check "the refusal offers Nightly" grep -q "brew install --cask computer-agent-labs/tap/dew@nightly" "$work/refused"
check "the uninstall noted build ${nightly#*,}" test "$(pref DewHomebrewNewestBuild)" = "${nightly#*,}"
check "no empty Dew.app left behind" test ! -e "$app"
check "the refusal says the reinstall removed Dew.app" grep -q "already removed Dew.app" "$work/refused"
print "as if dew had passed the noted build: the note forgotten"
defaults delete $domain DewHomebrewNewestBuild
brew install --cask $tap/dew 2>&1 | tail -2
check "a plain install works after the refusal" test "$(build_of)" = "${stable#*,}"
brew uninstall --cask $tap/dew >/dev/null; defaults delete $domain DewHomebrewNewestBuild 2>/dev/null

step "2. dew@nightly turns Nightly updates on, once"
pin dew@nightly $nightly_old $nightly_old_sha
brew install --cask $tap/dew@nightly && ok "install dew@nightly $nightly_old" || fail "install dew@nightly $nightly_old"
prefs
check "Nightly updates on" test "$(pref DewNightlyUpdates)" = 1
check "marked as chosen" test "$(pref DewNightlyUpdatesChosen)" = 1
# Dew opened with them on keeps them on (no account here, so no server choice either way), and finds the newer
# nightly build: Sparkle downloads it and installs it when Dew quits.
xattr -dr com.apple.quarantine "$app"; launchctl setenv DO_NOT_TRACK 1; open -g "$app"; sleep 90
screencapture -x "$out/nightly-open.png" 2>/dev/null
osascript -e "tell application id \"$domain\" to quit" 2>/dev/null
for i in {1..30}; do pgrep -qf "$app/Contents/MacOS/Dew" || break; sleep 1; done
pkill -f "$app/Contents/MacOS/Dew" 2>/dev/null; launchctl unsetenv DO_NOT_TRACK
for i in {1..180}; do (( $(build_of) >= ${nightly#*,} )) && ! pgrep -qf Autoupdate && break; sleep 1; done
sleep 5
check "still on after Dew opened" test "$(pref DewNightlyUpdates)" = 1
check "Dew wrote its data" test -d "$data"
check "Dew updated itself on quit (Sparkle)" eval '(( $(build_of) >= ${nightly#*,} ))'
unpin
if (( $(build_of) > ${nightly#*,} )); then
  # The beta train moved during this run: Dew is past the cask, which a reinstall must refuse (as in 2b). Take the
  # cask to Dew's build, as the hourly bump would, so the rest of the run starts from where people would be.
  print "the beta feed moved on: Dew is build $(build_of), past the cask's ${nightly#*,}"
  newer=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist"),$(build_of)
  sum=$(curl -sSfL "https://updates.dewbrowser.com/releases/Dew-${newer%,*}-${newer#*,}.zip" | shasum -a 256 | cut -d' ' -f1)
  pin dew@nightly $newer $sum; git -C "$tapdir" tag -f base >/dev/null; nightly=$newer
fi
print "Caskroom: $(caskroom dew@nightly)"
brew outdated --cask --greedy --verbose | tee "$work/outdated"
check "--greedy doesn't list dew@nightly" eval '! grep -q "^dew@nightly" "$work/outdated"'
brew upgrade --cask --greedy $tap/dew@nightly 2>&1 | tee "$work/upgrade"
check "upgrade downloaded nothing" eval '! grep -qE "Downloading|Fetching|Moving App" "$work/upgrade"'
print "Caskroom: $(caskroom dew@nightly)"
check "Caskroom now records $nightly" eval '[[ "$(caskroom dew@nightly)" == *"$nightly"* ]]'
print "turning Nightly updates off, as Settings does"
defaults write $domain DewNightlyUpdates -bool false
brew reinstall --cask $tap/dew@nightly >/dev/null && ok "reinstall" || fail "reinstall"
prefs
check "still off after reinstall" test "$(pref DewNightlyUpdates)" = 0
# A real upgrade: back to the older build (Dew isn't opened on it), then up again. The uninstall notes 238 and the
# casks then refuse 237 (checked in 1c and 2b); this check forgets the note to get there.
brew uninstall --cask $tap/dew@nightly >/dev/null
defaults delete $domain DewHomebrewNewestBuild
pin dew@nightly $nightly_old $nightly_old_sha
brew install --cask $tap/dew@nightly >/dev/null && ok "install $nightly_old again" || fail "install $nightly_old again"
unpin
brew upgrade --cask --greedy $tap/dew@nightly && ok "upgrade to $nightly" || fail "upgrade dew@nightly"
check "the app is build ${nightly#*,}" test "$(build_of)" = "${nightly#*,}"
prefs
check "still off after upgrade" test "$(pref DewNightlyUpdates)" = 0

step "2b. Dew past dew@nightly's cask (Sparkle before the hourly bump): reinstalling it is refused"
pin dew@nightly $nightly_old $nightly_old_sha
brew reinstall --cask $tap/dew@nightly 2>&1 | tee "$work/refused"
check "reinstall refused" grep -q "newer than build ${nightly_old#*,} in dew@nightly" "$work/refused"
check "no Nightly suggestion to a Nightly" eval '! grep -q "install Nightly" "$work/refused"'
check "no empty Dew.app left behind" test ! -e "$app"
unpin
brew install --cask $tap/dew@nightly 2>&1 | tail -2
check "dew@nightly $nightly installs once the tap catches up" test "$(build_of)" = "${nightly#*,}"
check "the note is cleared" test "$(pref DewHomebrewNewestBuild)" = unset
prefs
check "Nightly updates still off" test "$(pref DewNightlyUpdates)" = 0

step "3. the casks conflict"
brew install --cask $tap/dew 2>&1 | tee "$work/conflict"
check "dew refused while dew@nightly is installed" grep -qi "conflict" "$work/conflict"
check "dew@nightly's app untouched" test "$(build_of)" = "${nightly#*,}"

step "4. dew over a newer Nightly's data is refused"
brew uninstall --cask $tap/dew@nightly >/dev/null && ok "uninstall dew@nightly" || fail "uninstall dew@nightly"
prefs
check "uninstall noted build ${nightly#*,}" test "$(pref DewHomebrewNewestBuild)" = "${nightly#*,}"
brew install --cask $tap/dew 2>&1 | tee "$work/refused"
check "dew refused" eval '! brew list --cask dew >/dev/null 2>&1'
check "the refusal says why and the way back" grep -q "brew install --cask computer-agent-labs/tap/dew@nightly" "$work/refused"
check "no Dew.app left half-installed" test ! -e "$app"
check "data kept" test -d "$data"
brew install --cask $tap/dew@nightly >/dev/null && ok "the way back: dew@nightly again" || fail "dew@nightly again"
prefs
check "Nightly updates still off (the setting chosen before)" test "$(pref DewNightlyUpdates)" = 0

step "5. dew once stable has caught up"
defaults write $domain DewNightlyUpdates -bool true
brew uninstall --cask $tap/dew@nightly >/dev/null
print "as if stable had reached the Nightly build: noted build set to ${stable#*,}"
defaults write $domain DewHomebrewNewestBuild -int "${stable#*,}"
brew install --cask $tap/dew && ok "install dew" || fail "install dew"
prefs
check "Nightly updates off" test "$(pref DewNightlyUpdates)" = 0
check "marked as chosen" test "$(pref DewNightlyUpdatesChosen)" = 1
check "the casks' notes cleared" eval '[[ $(pref DewHomebrewCask) == unset && $(pref DewHomebrewNewestBuild) == unset ]]'
brew upgrade --cask --greedy $tap/dew >/dev/null 2>&1; check "dew still installed after an upgrade run" brew list --cask dew

step "6. stable to Nightly, then zap"
brew uninstall --cask $tap/dew >/dev/null
brew install --cask $tap/dew@nightly >/dev/null && ok "install dew@nightly" || fail "install dew@nightly"
prefs
check "Nightly updates on again" test "$(pref DewNightlyUpdates)" = 1
brew uninstall --zap --cask $tap/dew@nightly && ok "uninstall --zap" || fail "uninstall --zap"
prefs
check "settings and notes gone" eval '[[ $(pref DewNightlyUpdates) == unset && $(pref DewHomebrewNewestBuild) == unset ]]'
check "data gone" test ! -e "$data"
check "Dew.app gone" test ! -e "$app"

step "audit and livecheck"
brew trust --cask $tap/dew; brew trust --cask $tap/dew@nightly
check "audit dew" brew audit --cask --strict --online $tap/dew
check "audit dew@nightly" brew audit --cask --strict --online $tap/dew@nightly
brew livecheck --cask $tap/dew $tap/dew@nightly

step "clean up"
brew untap $tap >/dev/null
rm -rf "$work"
print "\n$fails failed"
exit $(( fails > 0 ))
