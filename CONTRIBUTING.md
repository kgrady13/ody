# Contributing

The app, DevKit, Core and the Chromium build live in this repository. UI work
runs on the stub engine and needs no Chromium checkout.

## Build and run

You need an Apple silicon Mac and [Xcode 27 or newer](https://developer.apple.com/xcode/)
at `/Applications/Xcode.app`. Open Xcode once to finish its setup.

1. Clone the repository:

   ```sh
   git clone https://github.com/odybrowser/ody.git
   cd ody
   ```

2. Build:

   ```sh
   scripts/build.sh
   ```

   The first build takes about **3 hours** and downloads roughly **100 GB**.
   The exact time depends on your Mac and connection. The script downloads the
   tools and pinned Chromium source, links `core/` into the checkout as
   `src/ody`, applies `chromium/patches` on the `ody-patches` branch, then compiles.

   **Later builds are incremental:** they reuse the downloaded source and existing
   build output. Small rebuilds can take seconds; larger changes, clean builds and
   Chromium updates can take longer.

3. Run:

   ```sh
   scripts/run.sh
   ```

   This builds the Swift app, assembles `.build/native/Ody.app` around the
   Chromium build and opens it. You should see a native window with a page in it.
   Run the build command again after changing `core/` or the patches. Use
   `ODY_DATA_DIRECTORY=/tmp/ody-dev scripts/run.sh` for a separate data directory.

   Without a Chromium build, `scripts/run.sh --stub` runs the app on placeholder
   pages, which is enough for most UI work.

The checkout, build output and separate development profile live in
`.local/chromium/` inside your Ody checkout. Each project keeps its own
Chromium build, so your existing `~/chromium` setup is unaffected.

### Touch ID passkeys

Saving passkeys with Touch ID needs a signed app. Put a Mac development
provisioning profile at `.local/signing/Arcy.provisionprofile` and
`scripts/run.sh` signs with your Apple Development certificate and that profile;
without it the build is ad-hoc signed and the passkey dialog offers only phones
and security keys. The profile must cover this Mac and belong to the team in
Chromium's `BRANDING` file (`MAC_TEAM_ID`, set by a patch). These passkeys stay
on this Mac. iCloud Keychain also needs Apple to grant
`com.apple.developer.web-browser.public-key-credential`; `run.sh` adds it once
the profile carries it.

`scripts/build.sh --check` checks prerequisites without downloading or building.
The Chromium version and build flags are in `chromium/`.

## Package a build

```sh
scripts/build.sh --official
scripts/package.sh 0.1.0
```

The build handed to other people runs on an official Chromium build, as Arc's
does: optimised with Chrome's profile, stripped, and a `CHECK` that Chromium
has not yet made fatal reports instead of crashing. `scripts/build.sh
--official` builds it from `chromium/args.official.gn` into `out/Official`,
beside the development build, which stays as it is. On an 18-core M5 Pro the
first build took 84 minutes with every core busy and 22 GB of disk, and a
rebuild after a change in `core/` took 4 minutes.

The build writes `.dSYM` folders into `out/Official` and the next build
replaces them. A crash report from a stripped build can't be read without
them, so copy `Chromium Framework.dSYM` aside for a build you hand out.

`scripts/package.sh` builds the Swift app for release, assembles it around that
build and writes `.build/dist/Ody-0.1.0.dmg` for Apple silicon Macs on macOS 14
or newer. `CHROMIUM_OUT=out/Release scripts/package.sh 0.1.0` packages the
development build instead. The image is ad-hoc signed and not notarized, so
macOS blocks its first launch on another Mac. After trying to open Ody once,
choose **Open Anyway** under System Settings ▸ Privacy & Security.

Ody keeps the key for cookies and saved passwords in the login keychain as
`Ody Safe Storage`. An ad-hoc signed build is new to that item each time, so
the first launch of each build asks for your login keychain password, an
update included. Builds
before this one used a fixed key and no keychain item. Their cookies and saved
passwords can't be read, so sites sign you out once.

### Updates

A packaged build updates itself through [Sparkle](https://sparkle-project.org),
as Arc does. It checks `https://odybrowser.com/updates.xml` at launch and every
eight hours, downloads a newer build in the background and then shows the new
version banner. **Restart and Update** installs it and relaunches; quitting
installs it too. **Check for Updates…** in the Ody menu checks at once and
shows what it finds in a window. A `scripts/run.sh` build has no updater, and
its menu item is dimmed.

Updates are verified with an EdDSA key. Its public half is the default of
`ODY_UPDATE_PUBLIC_KEY` in `scripts/package.sh`; the private half is in the
login keychain of the Mac that packages releases and never goes into the
repository. `package.sh` also writes the update that brings other builds to
this one: `.build/dist/Ody-0.2.0-<build>.zip` and its feed,
`.build/dist/updates.xml`, which expects the archive on the GitHub release
`v0.2.0`. The archive is signed with the private key from the login keychain,
which asks before it is used, or from the file named by `ODY_UPDATE_KEY_FILE`.
The script stops when the public key does not verify that signature.
A build is newer when its build number is higher: the commit count, or the
script's second argument.

On a Mac without the private half, package without the updater:

```sh
ODY_UPDATE_PUBLIC_KEY= scripts/package.sh 0.2.0
```

To try updates with a key of your own, Sparkle's `generate_keys`, in
`.build/swift/artifacts/sparkle/Sparkle/bin` after a build, creates one, keeps
its private half in the login keychain and prints the public one to pass as
`ODY_UPDATE_PUBLIC_KEY`.

Sparkle installs an update when the running build's key verifies the archive,
so ad-hoc signed builds update each other. To try it, package two builds with
`ODY_UPDATE_FEED_URL` set to a local server's address, change the archive's
address in the newer build's `updates.xml` to that server and serve both files.

The build an update relaunches opens your own profile unless its own
`Info.plist` says otherwise; nothing carries over from the copy it replaced. So
give both builds another bundle identifier and an `ODY_DATA_DIRECTORY` under
`LSEnvironment`: the older one in a copy, signed again, and the newer one
inside its archive. Unpack the archive, change and sign the bundle, pack it
with `ditto -c -k --sequesterRsrc --keepParent`, and put what `sign_update`
prints for the new archive into `updates.xml`. The newer build still asks for
your own `Ody Safe Storage` keychain item, whatever its identifier: answer
Deny. A `scripts/run.sh --stub` bundle with a higher build number, served as
the newer build, has no engine and asks nothing.

## Upgrading from Oa

Quit Oa before opening Ody with the same data directory. A fresh install uses
`~/Library/Application Support/Ody`. If only the former `Oa` directory exists,
Ody continues using it in place, including sidebar backups, preview credentials
and Chromium profiles. If both exist, Ody uses `Ody`. Set `ODY_DATA_DIRECTORY`
to select a different directory. Existing `Oa-<UUID>` Chromium profiles retain
their paths and IDs. New profiles use `Ody-<UUID>`.

On its first launch, Ody imports missing preferences from the corresponding
live or stub Oa bundle ID, including window frame settings. The first launch
can recover standard windows from `windows.json`. macOS associates its own
saved window state, default browser registration and privacy grants with the
app's identity. You may need to select Ody as your default browser and allow
camera, microphone or location access again.

The former `OA_DATA_DIRECTORY`, `OA_ENGINE`, `OA_ASSEMBLE_ONLY` and
`OA_OUTLOOK_CLIENT_ID` variables are accepted when their `ODY_` equivalents
are unset. An existing Chromium checkout keeps its old marker, revision file
and build lock. The new patch branches start from the pinned revisions. Your
old `oa-patches` branches and `refs/oa/base` remain available in Chromium and
DevTools. Port any local commits from those branches to `ody-patches` before
exporting them. Use a separate Chromium checkout for each worktree.

## Configure Outlook previews

`scripts/run.sh` includes Ody’s public Microsoft application ID. To use your own
registration, set `ODY_OUTLOOK_CLIENT_ID` to the public application ID of a Microsoft
Entra desktop app that supports organizational and personal Microsoft accounts.
Register the mobile and desktop redirect URI `https://login.microsoftonline.com/common/oauth2/nativeclient` and
delegated Microsoft Graph permissions `Mail.Read` for Mail and `Calendars.Read` for Calendar.
Each preview requests its permission when connected. Ody uses PKCE and requests
`offline_access` to refresh the connection. Outlook preview tokens are stored as
unencrypted, owner-readable JSON under `OutlookPreviews/` in the Ody data directory.
Exclude this folder when sharing a development profile.

## Connect Google Calendar in a development build

Enable the Google Calendar API in your Google Cloud project, create a Desktop app
OAuth client and download its JSON. Save it as `GoogleCalendarClient.json` in
`ODY_DATA_DIRECTORY` or, for the default profile directory, in
`~/Library/Application Support/Ody/`. Restart Ody, hover a pinned Google Calendar
tab and choose **Connect Calendar**. For a distributed build, the app can read
the same file from its bundle resources. [Google desktop authorization guide](https://developers.google.com/identity/protocols/oauth2/native-app)

Google Calendar preview tokens are stored as unencrypted, owner-readable JSON under
`GoogleCalendarPreviews/` in the Ody data directory. Exclude this folder when sharing a development profile.

## Change Chromium

Code goes in `core/` (`//ody`) whenever it can. A change to Chromium itself is a
commit on the `ody-patches` branch in `.local/chromium/src`, exported with
`scripts/patches.sh export` into `chromium/patches/`, which you commit here.
`scripts/patches.sh status` shows whether the checkout matches the series. After
a Chromium update, rerun `scripts/generate_forwarding_delegate.py`.

Swift is formatted with `swift format --in-place --recursive ui devkit`; C++ in
`core/` follows Chromium style (`git cl format` in the checkout).

## Update Chromium

Every six hours a workflow compares `chromium/VERSION` with Chrome Stable for Apple silicon Macs. For a newer version
at full rollout it applies the patches to that version on a hosted runner, without a Chromium checkout, and opens a
draft pull request from the `chromium-upgrade` branch. The pull request lists the patches that apply directly, those
that merged and those that need review. Once main is on Stable, a version in early rollout gets the same.

The check only applies patches. Nothing is compiled, so the rest is done on a Mac:

1. Check out `chromium-upgrade` and run `scripts/build.sh`. It downloads the new version and stops at the first
   patch that needs review. Resolve it in the checkout and run `git am --continue` until the series is through. If
   every patch applied, the branch already holds the new series.
2. Run `scripts/patches.sh export`. It saves the Chromium series, then stops if DevTools or FFmpeg is still on the
   old revision, since a conflict in Chromium ends the apply before it reaches them. Run `scripts/patches.sh apply`
   to move them, resolve there the same way and export again.
3. Run `python3 scripts/generate_forwarding_delegate.py`, bring `core/` up to the new version, then build and verify.
4. Push to the branch. From your first commit there the workflow stops pushing to it and only keeps its report in the
   pull request current. Delete the branch after merging.

`scripts/upgrade.sh check <version>` runs the same check on your Mac, and **Run workflow** on the Chromium upgrade
action reports on any version. The workflow can open the pull request only if the repository lets GitHub Actions
create pull requests, under Settings ▸ Actions ▸ General. Without that it pushes the branch and its run summary
links to the draft.

## Edit the documentation

With [Node.js 24](https://nodejs.org/en/download) and
[Bun 1.4.4](https://bun.com/docs/installation#installing-a-specific-version)
installed, run from your Ody checkout:

```sh
cd docs/docusaurus
bun install --frozen-lockfile
bun run start
```

Open <http://localhost:3000/ody/>. Edit pages in `docs/architecture/` or
`docs/features/`; the preview refreshes automatically. Press `Ctrl+C` to stop it.
Run `bun run build` from the same directory before opening a pull request.
Keep each pull request focused and briefly explain what changed and why.
