# Profiles

Ody implementation notes. The [UI architecture](../../architecture/ui/README.md)
describes the broader intended responsibilities.

A profile is a Chromium profile: its own cookies, history, logins, extensions
and settings. Each Space uses one profile, and a profile's Favorites show in
every Space that uses it. Profiles are made, renamed and deleted in Settings ▸
Profiles, as in Arc.

## Who owns what

The engine owns the list of profiles and their names, as Arc's does. DevKit's
`allProfiles()` reads Chromium's profile storage, loaded or not, in Chromium's
own order, and `userVisibleName(of:)` reads a name from it each time. The app
stores no name. The pane lists the profiles in that order, not by name; Arc's
list is not sorted either. `sidebar.json` keeps only what the sidebar needs for
a profile: its ID and its Favorites root.

An older `sidebar.json` carries profile names. At the first launch the engine
takes them over once, and they leave the file; a new install's one profile is
named "Personal" the same way. An older build can't read the file after that.

A profile's ID is an app UUID. New Chromium directories use `Ody-<UUID>`; existing `Oa-<UUID>` profiles keep their directories. Arc
names its directories `Profile N`; nothing in creating, renaming or deleting a
profile depends on that. The profile every install starts with has a fixed ID
and can't be deleted.

## The strip under the list

`+`, `−` and edit, at Arc's sizes and with Arc's symbols. `+` and edit are
always on. `−` is off for the default profile and for a profile that a Space
uses. Its two explanations ("The Default Profile cannot be deleted." and "Only
Profiles not assigned to any Spaces can be deleted.") are set as help on the
disabled button, where macOS never draws them; they reach accessibility only,
as in Arc. Arc's fourth button, "Delete unused Profiles", sits behind a remote
flag that is off, and Ody doesn't have it.

## Creating a profile

Three sheets on a browser window, as in Arc:

1. **Create a new Profile.** The name is cut at 500 characters as it is typed
   and newlines become spaces. Next stays off for an empty name, for another
   profile's name ("A Profile with that name already exists."; the check trims
   and is case-sensitive) and for one of Chromium's reserved names ("Invalid
   Profile name."). No character is refused.
2. **Which Spaces should use this Profile?** A card per Space; Create Profile
   stays off until one is ticked. Back keeps the name.
3. **Switch to your ‹name› Profile?** The profile exists by now, with an empty
   Favorites root, and is selected in Settings. "Switch it up" moves the ticked
   Spaces to it; Cancel leaves it unused. Ticked Spaces without a tab move at
   once, with no third sheet.

The sheet opens from Settings ▸ Profiles ▸ `+` on the last key browser window,
with nothing ticked; from File ▸ New Profile with the window's Space ticked;
and from a Space's menu ▸ Set Profile ▸ New Profile… and Spaces ▸ Change
Profile ▸ New Profile, each with that Space ticked. With no browser window
open, `+` does nothing. Arc also opens it from the command bar
([#99](https://github.com/odybrowser/ody/issues/99)), and has a one-step form in
its Create a Space panel
([#100](https://github.com/odybrowser/ody/issues/100)); Ody has neither yet.

An open Settings window comes back in front when the create sheet ends with no
third sheet after it: on Cancel, and on Create Profile for Spaces without tabs.
That holds for every entry point, not only `+`. After the third sheet, Settings
stays behind the browser window, and a closed Settings is never opened. This is
what Arc does; nothing in Arc's code makes the call, so the call is Ody's own.

The sheets use Arc's wording, sizes and colours as measured in light
appearance. The dark colours are Ody's own, and so are the symbols in place of
Arc's mascot art. Each Space card shows its Space's theme.

## Import from Chrome, Brave, Edge or Dia

Choose **Ody ▸ Import from Another Browser…**. The sheets follow Arc's:
their steps, sizes, wording and, in dark appearance, colours. The light
colours are Ody's own.

**Pick the browser.** As in Arc, Ody lists a browser when its app is
installed on this Mac. Picking one opens its profiles under it with the
first one ticked. Tick another to import that one instead: an import
takes one profile. A browser with one profile opens no list, as in Arc,
and its card is the choice. Arc is always listed and has
[its own steps](#import-from-arc).

**Pick the destination.** Choose an existing Ody profile or **Create a
New Profile** and name it. A new profile gets a new Space, and the window
moves to it when the import starts. Ody imports the profile's browsing
history and bookmarks and leaves the other browser unchanged. It can stay
open.

**History** comes over as described under [Import from Arc](#import-from-arc):
every visit from the last 90 days that ended a navigation. Arc's engine
also keeps older visits when the other browser still has them. Importing
the same profile again adds its visits a second time. If history fails,
the first sheet offers **Retry unfinished history…** the next time.

**Pick the bookmarks.** Nothing is ticked at first. Tick the ones to
bring along, or a folder to take everything in it. **Select All** takes
them all and **Maybe Later** takes none. A folder's name opens and closes
it; Arc's list ends at the second level, where a folder is one closed
row. As in Arc, your choice becomes a pinned folder named **Imported From
Chrome** (or Brave, or Edge) at the top of the Space, with the icons the
import brought. From Dia the folder is named just **Imported**, as Arc
names it.

What is ticked is what gets pinned, as in Arc. A ticked folder comes
whole and keeps its level, "Bookmarks Bar" and "Other Bookmarks"
included, so **Select All** pins those two as folders. Bookmarks ticked
inside a folder that isn't ticked come without it, after the ticked rows
of the level above. Ticking every row of a folder one by one leaves the
folder itself unticked. Unticking a row under a ticked folder unticks the
folder too; Arc wasn't observed there, so that part is Ody's own.

Folders nested deeper than the sidebar allows give way to the bookmarks
inside them. Bookmarklets and other addresses that aren't web pages are
left out. With an existing profile, the folder goes to the Space the
window shows. If that Space is on another profile, it goes to the
destination's first Space. Arc wasn't observed there, so that part is
Ody's own.

The sheet then closes. As in Arc, there is no result screen when
everything came over. If something failed, Ody says so first, and **Try
Again** brings only what didn't come over, so history that did isn't
added twice.

As Arc does, the engine keeps the imported bookmarks in the profile's
bookmark store, in a folder with the same name, and empties that
store before the next import. Ody has no other use for the store.

Passwords, cookies, extensions, saved cards and open tabs stay in the
other browser.

Two things Arc does here that Ody doesn't. Arc shows the bookmark list at
once, empty, and fills it when the import ends; Ody waits under "Now
importing… Sit tight!" and shows no list when no bookmark came. And by
its code, Arc's engine also reads the bookmarks Chrome keeps for a
signed-in account, in `AccountBookmarks`; Ody reads the `Bookmarks` file
alone.

## Import from Safari

Choose **Ody ▸ Import from Another Browser…** and pick Safari. The
sheets and steps are Arc's, as for
[Chrome](#import-from-chrome-brave-edge-or-dia). Safari's card lists no
profiles: as in Arc, only Safari's default profile is read. Ody brings
its browsing history and bookmarks, and then its passwords from a file
you export.

**Quit Safari.** While Safari is open, the sheet says "Quit Safari to
continue importing" and **Next** stays off. Quit Safari and the line
goes. As in Arc, Ody looks only on this step.

**Give Full Disk Access.** macOS keeps Safari's files from other apps.
If Ody can't read them, **Next** opens "Import from Safari" and System
Settings ▸ Privacy & Security ▸ Full Disk Access. Click **+** there,
pick Ody from Applications and leave its switch on. When the import is
done you can switch Ody off in the same list, or select it and click
**−**. If Ody already has access, this sheet is skipped.

The sheet checks for access every second. Once Ody has it, **Restart
Ody** comes on: Ody quits and opens again, and you start the import
again from the menu. **Continue without restarting** goes on at once,
with or without access. macOS may offer its own **Quit & Reopen** when
you switch Ody on; that reopens Ody without the import too.

Without access the import brings nothing and, as in Arc, says nothing:
the bookmark list comes up empty. The history is kept for later. Give
access, then choose **Retry unfinished history…** on the first sheet.

**Pick the destination and the bookmarks** as for Chrome. The list
shows Safari's Favorites as "Bookmarks Bar", the Bookmarks Menu's own
bookmarks and folders beside it, and the Reading List as a plain folder
named `com.apple.ReadingList`, as Arc shows it. Your choice becomes a
pinned folder named **Imported From Safari**. Safari's bookmarks come
without icons, as in Arc.

**History** is every visit from the last 90 days, one entry per visit.
A page without a title gets its address as the title. Ody copies
Safari's history file and reads the copy, so Safari's own files stay as
they are.

**Passwords.** After the bookmarks, on **Next** and on **Maybe Later**
alike, Arc's "Stay logged in" sheet comes up. It comes straight after the
import when Safari has no bookmarks to list. macOS doesn't let another
app read Safari's passwords, so you export them to a file:

1. Open **Safari ▸ Settings**.
2. Click **Passwords**, click the **⋯** button and choose **Export All
   Passwords**. Safari writes `Passwords.csv`. On macOS 15 and later the
   passwords are in the Passwords app, where **File ▸ Export All Passwords
   to File…** writes the same file.
3. Drag the file onto the dashed box, or click the box and choose it.

**How do I find this?** shows the first two steps on a picture; ✕ there
goes back to the sheet.

Ody imports the file at once, through Chromium's own passwords importer,
as Arc does. The passwords go into the destination profile's password
store, encrypted with the key in the
[`Ody Safe Storage`](https://github.com/odybrowser/ody/blob/main/CONTRIBUTING.md)
keychain item, the same place [a password you save](../passwords/README.md)
goes. The box turns green and says "Success!". A website's note comes
along; a one-time code setup doesn't. The importer takes a CSV of up to
1000 KB and 3000 rows.

The file holds your passwords as plain text. Ody leaves it where it is,
as Arc does, so delete it yourself once the box is green.

**Done** and **Maybe Later** both close the sheet, with a file or with
none. As in Arc, a "Success! We imported all of your stuff" toast then
shows at the top right of the window for about two and a half seconds.
Imports from the other browsers end with no toast, as in Arc.

Ody's own here: Arc reads Safari's history file in place. Arc brought
visits older than 90 days too; Ody's engine keeps 90 days, as Chromium
does. What Arc's **Restart Arc** does wasn't observed, so the relaunch
is Ody's. The drawing of System Settings stands in for Arc's screenshot,
and so does the drawing of Safari under **How do I find this?**. The
one-second check is Ody's interval; Arc's isn't known. Arc has no retry
for history. And as on the other import sheets, the light colours are
Ody's.

Ody's own with the passwords file:

- **A password you already have stays.** When the file has another
  password for a site and user name that Ody has saved, Ody keeps the
  saved one and brings the file's other rows. By its code, Arc's engine
  stops at such a file and brings none of it; that wasn't tried there.
- **A file that brings nothing says so.** The box turns red with the
  reason: the file isn't a passwords CSV, couldn't be read, is over the
  size or row limit, or brings no password because no row is valid or
  each has another password saved for its site and user name. Drop or
  choose another file to try again. Arc gets no answer from its engine;
  what it shows then wasn't observed.
- **The box goes by what Chromium's importer says.** A password the
  profile failed to save still counts as imported, as in Arc and in
  Chrome's own import. So does a row for a password you already have,
  so a file of only those turns the box green.
- **A green box is done.** It takes no second file. Start the import
  again to bring another.
- **The toast means everything came.** There is none when history or
  bookmarks failed or macOS kept them from Ody, when the box is red, and
  when you close the sheet with ✕. While a file is importing, **Done**
  and **Maybe Later** wait for it. Arc's toast came up after an import
  that brought nothing too, but what it said then wasn't read; the other
  cases weren't observed in Arc.
- The toast is Ody's own window toast, tinted by the Space like the
  others. Arc's was seen in one Space only.

## Import from Firefox

Choose **Ody ▸ Import from Another Browser…** and pick Firefox. The
sheets and steps are Arc's, as for
[Chrome](#import-from-chrome-brave-edge-or-dia). Ody brings a Firefox
profile's browsing history, its bookmarks and what you typed into forms.

**Quit Firefox.** While Firefox is open, the sheet says "Quit Firefox to
continue importing" and **Next** stays off. Quit Firefox and the line
goes. As in Arc, Ody looks only on this step.

**Pick the profile.** Ody lists the profiles in Firefox's `profiles.ini`
that Firefox 48 or later has used and that hold history, bookmarks or
form entries. As in Arc, a row reads "Profile (default release)":
Firefox's name for the profile with its dashes as spaces. A new Firefox
keeps its data in `default-release` and leaves a second, empty profile
named `default`, which isn't listed. With one profile to list there is
no list, as in Arc.

**Pick the destination and the bookmarks** as for Chrome. As in Arc, the
list shows Firefox's toolbar as "Bookmarks Bar", the Bookmarks Menu's own
bookmarks and folders beside it, and the unfiled ones as "Other
Bookmarks". Your choice becomes a pinned folder named **Imported From
Firefox**, with the icons Firefox had for the bookmarks. Mobile
bookmarks, tags and separators aren't read.

**History** is every visit from the last 90 days that came from a link,
from typing or from a bookmark, one entry per visit. Redirects and
downloads are left out, and so are Firefox's own pages such as
`about:config`. By its code, Arc's engine reads Firefox's database file
alone, and so does Ody's: after Firefox crashed, what it wrote last can
be missing.

**What you typed into forms** comes back as the suggestions under a form
field of the same name, as Chromium's autocomplete. Firefox's search bar
history isn't brought.

**Keywords.** As in Arc, a bookmark with a keyword stored on the
bookmark itself also becomes a
[Site Search](../command-bar/README.md#site-search) under that keyword.
Firefox now keeps a keyword, and what it posts, with the page, where
Chromium's importer and Arc's engine don't look. So from a profile
Firefox itself made no site search comes, and a bookmark whose keyword
posts a form comes as a plain bookmark. That is read from the engine's
code; Arc wasn't tried on such a profile.

The sheet then closes. As in Arc, no passwords sheet and no toast
follow. Passwords, cookies, extensions, open tabs and the home page stay
in Firefox.

**If Firefox is opened after the first sheet**, it holds its profile and
the import can't read it. As in Arc, the import then brings nothing and
says nothing: the bookmark list comes up empty. The history is kept for
later. Quit Firefox, then choose **Retry unfinished history…** on the
first sheet. That brings the history only. To get the bookmarks and form
entries too, import from Firefox again into the same Ody profile instead:
that import takes the place of the history kept for later.

A site search and a bookmark's icon are written a few seconds after the
import. If you quit Ody right after it, they can be lost.

Ody's own here:

- **The retry link.** Arc keeps nothing of an import that Firefox's lock
  stopped.
- **History ends at 90 days.** Arc brought older visits too.
- **A profile with nothing to bring isn't listed.** Arc lists every
  profile that Firefox 48 or later has used.
- **No bookmark starts ticked.** Arc ticked the one bookmark that the
  imported history had visits for. Its rule isn't known, so Ody ticks
  none, as for the other browsers.
- **The card.** It shows Firefox's app icon on Arc's pink, where Arc
  draws the logo alone. Arc's cards were seen in the order Chrome,
  Firefox, Safari, Dia. Where Edge and Brave go among them is Ody's
  guess: after Safari.
- As on the other import sheets, the light colours are Ody's.

## Import from Arc

Choose **Ody ▸ Import from Another Browser…** and pick Arc. On a fresh
installation, Ody opens the import when it finds a local Arc sidebar.
Continue to read the sidebar or choose a saved `StorableSidebar.json` or
dated copy. Ody reads the file locally and leaves Arc unchanged.

Expand a Space to preview its tabs. Pick the Spaces to bring over and
whether to include Favorites and unpinned tabs. Each Arc profile gets a
new Ody profile by default. You can name it or choose an existing profile.
Spaces that shared a profile still share one set of Favorites. Different
source profiles need separate destinations.

Ody appends Spaces in their original order. It keeps web links, custom
titles, nested folders, supported icons, themes and Split Views. Live
Folders become ordinary folders. Previously imported Spaces start
unchecked. Selecting them again adds copies.

If you only have [Arc's Markdown export](https://resources.arc.net/hc/en-us/articles/25583851606039-How-Do-I-Export-My-Data-from-Arc),
choose `Arc Data Export.md`. Ody reads links under Space headings and
flattens folders. The file doesn't identify shared profiles, so each
Space starts with a separate destination. Review the preview before importing.

**Browsing history** is on by default when Ody can match a selected
profile to its history on this Mac. Uncheck it in **Choose your Spaces**
to skip history. History belongs to the whole profile, including Spaces
you leave unchecked. Saved copies and Markdown exports only import the sidebar.

Ody imports history the way Arc imports from a Chromium browser. The
engine reads the profile in a separate importer process and adds every
visit from the last 90 days that ended a navigation, first the last 30
days and then the older ones. A page keeps its title, visit count and
typed count. Embedded frames, redirect hops and generated search visits are
left out. Nothing is merged: importing the same profile’s history again
adds its visits a second time. Restoring the sidebar leaves imported
history in place.

If history fails or Ody quits during import, reopen **Ody ▸ Import from
Another Browser…** and choose **Retry History**. Ody shows the original
profile destinations and retries only the parts that did not finish. It
leaves Spaces and Favorites alone. **Remove from List** forgets those
retries and keeps everything already imported.

The importer works on a private copy of Arc’s history file and removes it
when it finishes. As Arc’s importer does, it copies that file alone,
without the journal beside it. A copy taken at the moment Arc writes can
come up short or empty, and Ody, as Arc, reports no error for that and
offers no retry, so quitting Arc first is safest.

As Arc’s importer, it reads the last 30 days first and then what is older,
each in the order the file holds the visits, which is usually oldest first.
Every visit keeps its time, but a page new to Ody takes its last-visited
time from the first of its visits read.

Passwords, extensions, cookies and active sign-ins stay in Arc.
Sign in again in new profiles.

If the import stops before the sidebar is saved, Ody removes the new
profiles it started creating. If Ody quits unexpectedly, it checks the
saved sidebar at the next launch and keeps profiles from a completed import.
Profiles you chose from the existing list are always kept.

Ody saves a backup immediately before the import. **Help ▸ Restore Data…**
can bring back the earlier sidebar. Restoring also rolls back later
sidebar edits and leaves newly created browser profiles on disk.
If you import again, choose one of those profiles as the destination
to reuse it and keep its settings.

## Moving a Space to another profile

A Space's menu ▸ Set Profile lists the profiles by name with a tick on the
current one; the pane and the Change Profile picker keep the engine's order, as
in Arc. Spaces ▸ Change Profile opens "Change ‹Space›’s Profile" on the window:
a picker with the profiles, unticked, and "New Profile". Change Profile is
always on. With the Space's own profile it closes the sheet and nothing more;
with "New Profile" the create sheet takes its place and doesn't give it back on
Cancel.

Choosing another profile either way asks with the same "Switch to your ‹name›
Profile?" sheet, whose button reads "Switch them up" for several Spaces. A
Space without tabs moves without the question, and one already on the profile
stays as it is.

A page can't change profile, so a move keeps nothing of the Space's pages, as
in Arc: every live page of the Space is dropped without asking, and its Peeks
with it. The window showing the Space then selects its bottom-most unpinned tab
and loads it in the new profile. Every other tab loads when it is next
selected, a pinned tab at its pinned address and an unpinned one at its last
address, with no history. The Favorites row shows the new profile's Favorites;
the old profile keeps its own. A command bar open over the Space closes, since
it searches the old profile; that part is Ody's own.

Arc leaves the pages a second window holds alive in the old profile, where they
show blank. In Ody a tab has one page, and it is dropped whichever window holds
it.

## A profile the engine no longer has

At launch, before any window opens, every Space whose profile the engine
doesn't list goes to the default profile, as in Arc. A second after the windows
are back, an alert names those Spaces: "Missing Profile!". Only the Space's
profile changes. The sidebar keeps the lost profile's Favorites, as Arc keeps
their container, and nothing shows them.

Two profiles are never missing. The default one, because a new install's engine
lists it only once it has loaded it. And one whose name an older `sidebar.json`
still carries, because the engine loads it during that same launch.

The stub engine never runs the check. It lists only the profiles made through
it and shares its data directory with Chromium by default, so a profile made on
the live engine would look lost to it.

The Library's downloads and their filter read the profiles the engine lists, not
the sidebar's records. Asking the engine for a lost profile's downloads would
make Chromium create it again, empty and unnamed.

## Renaming

Edit opens "Rename your Profile" on the Settings window with the name selected.
This is Arc's other name dialog, with other rules: the name isn't cut, and over
256 characters Save goes off with "Almost there, name must be 256 characters or
less." Another profile's name, or a reserved one, gets "A Profile with that
name already exists."; the profile's own name in any case is fine. With a
single profile Arc skips both checks, and so does Ody. Save writes Chromium's
profile name; the Spaces keep theirs.

## Deleting

`−` opens "Delete this Profile" on the Settings window. Delete stays off until
the profile's name is typed; the match ignores case and doesn't trim. Every
window then lets go of the profile (its Favorites' pages, its browser and its
omnibox) and DevKit drops its context, before Core releases its own hold and
hands the profile to Chromium's `DeleteProfileHelper`. With nothing left
holding it, Chromium unloads the profile and removes its directory at once.

The profile's Favorites go with it and are not archived. Its entry for the
archive interval stays, as in Arc. Archive entries record a Space, not a
profile, so they stay too; one whose Space is gone returns to the window's
Space. The pane then selects the profile of the frontmost browser window's
Space.

While an import is writing history into the profile, Delete leaves the
sheet open and says "Ody is importing into this Profile. Delete it once
the import is done." That is Ody's own; Arc wasn't tried there.

## Archive tabs after

Changing the interval always writes the profile's own entry first. When there
are several profiles and their stored entries now differ, a sheet on Settings
asks "Ody will now archive your tabs after ‹value›": "Only this Profile"
(Escape) writes nothing more, and "All Profiles" (Return) writes an entry for
every profile and the value for all. With no question, the value for all is
written as well, so every profile without an entry of its own follows the
change. That is Arc's rule, taken as it is.
