# Homebrew tap for Dew

Casks for [Dew](https://dewbrowser.com), the Mac browser.

```sh
brew install computer-agent-labs/tap/dew
```

Or Dew Nightly, a new build every few hours with the newest changes first:

```sh
brew install computer-agent-labs/tap/dew@nightly
```

Dew needs macOS 15 or later.

## Updates

Dew updates itself after you install it: it downloads each new version in the background and installs it when you
restart Dew. So `brew upgrade` leaves it alone, as with any app that updates itself. To have Homebrew move it anyway:

```sh
brew upgrade --cask --greedy dew
```

When Dew has already updated itself, Homebrew sees the newer app and downloads nothing.

## Nightly

`dew@nightly` installs the newest nightly build and turns on Nightly updates (Settings > General), so Dew keeps
updating to each new one. Turn them off there and Dew moves to stable releases once stable passes the build you
have; reinstalling or upgrading `dew@nightly` won't turn them back on.

The two casks can't be installed together. To switch from stable to Nightly:

```sh
brew uninstall dew && brew install computer-agent-labs/tap/dew@nightly
```

From Nightly to stable the same way, as long as stable has caught up with the Nightly build that last opened your
data. Installing `dew` turns Nightly updates off.

Neither cask installs a build older than the one that last opened your data (an older Dew can't safely open data a
newer one wrote): switching to stable too early, or reinstalling after Dew has updated itself past the cask's version,
is refused with what to do instead.

`brew uninstall dew` removes the app and keeps your data. `brew uninstall --zap dew` also deletes Dew's data,
settings and caches. It leaves the Keychain alone (Dew's saved passwords and sign-ins stay there), and the `dew` command
and the agent setup that `dew connect` adds to your coding tools.

## How the casks stay current

Each cask points at one release's zip for each kind of Mac (its `on_arm` and `on_intel` sections), and Dew deletes old zips some time after they leave its update feeds (beta
builds 14 days after a newer one, stable releases 90 days). So a GitHub Action (`.github/workflows/bump.yml`) runs
`bin/bump-dew`. Dew's release boss starts it a couple of minutes after each change to the beta or stable feed, once the
boss has its token for this repository; it also has an hourly schedule (40 past) as a backup, which GitHub hasn't run
reliably, and it can be started by hand (Actions, Bump Dew, Run workflow). For each cask, the script reads the feed the cask's `livecheck` names
(stable for `dew`, beta for `dew@nightly`; Intel Macs' own `x86_64/stable` and `x86_64/beta` for each `on_intel`
section, which it added the first time Intel's feed listed a release), checks the feed's signature and then the new zip's with Dew's update key
(the same checks Dew makes before it installs an update), and commits the new version, SHA-256 and the feed's
revision (a newer revision alone too, when the feed changed without its newest build changing). When a build is pulled, its feed falls back to the build before it, and so does the cask, so Homebrew never
offers a pulled build. It stops with an error, changing nothing in that cask, for a feed of another channel or older
than the cask's revision (an old feed served again), and for a release the cask can't describe: a zip at another
address, or a newer minimum macOS than the cask's.

```sh
bin/bump-dew --dry-run                    # what it would change; needs OpenSSL 3 (brew install openssl@3)
python3 -m unittest discover tests        # its checks, against feeds signed with a throwaway key
```

`tests/install-check.zsh` installs, upgrades, opens, uninstalls and zaps `dew` for real; `tests/switch-check.zsh`
checks Dew updating itself under Homebrew, switching between the casks and the older-build refusals. They replace Dew in /Applications and delete
its data, so run them only on a throwaway Mac.
