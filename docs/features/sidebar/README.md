# Sidebar state

Ody implementation notes. The [UI architecture](../../architecture/ui/README.md)
describes the broader intended responsibilities.

The current app uses an observable `SidebarStore` for shared data and a
`WindowModel` for each window, composed by `ApplicationDelegate`. `AppEngine`
selects the live or stub DevKit implementation.

## Shared model and window selection

`SidebarState` is the app's source of truth: profiles, Spaces and an item tree.
A profile owns a favorites root; a Space owns a pinned root and an unpinned
root. The engine owns the profiles' names and the list of them; see
[Profiles](../profiles/README.md). The tree contains section roots, tabs,
folders and split views. A tab entry takes its tab's ID, so pinning is a move
to the end of the other section and the entry keeps its identity. A tab's live
page has an ID of its own, a fresh one per page as Arc gives its contents, so
two pages for one entry stay two. A tab record
saves a title and a URL. A live page writes both back; a pinned tab or a
Favorite keeps its address and takes the title only while the page is at it.
While the page is elsewhere a pinned row reads "/ live title", as in Arc, and
goes back to the pinned title once the page is gone.

A row and the window's title show the title tidied, as Arc's do, by the table
Arc bundles for 52 sites: the host without its `www.` names the site, and its
first rule whose path or fragment test passes gives a fixed title or removes
patterns from the page's, so a GitHub pull request loses " by author · Pull
Request #N · repo". A name the user gave the tab wins, a blank result leaves the
title as it is, and the saved title stays the page's own.

One `SidebarStore` holds the state and the open windows. Every change goes
through `edit`, after which each window reconciles its selection and drops pages
of tabs or Spaces that are gone, and a save follows 2.8 s later. Write-backs of
title and URL change the state without scheduling a save; they ride on the next
one, and on the save at quit. SIGTERM, as from `kill` or launchd, ends the
process without that save, so changes from the last 2.8 s are lost, as Arc
loses those younger than its 3 s delay. SIGINT and SIGHUP quit as the Dock does.

A `WindowModel` holds the window's selected Space, a selected tab per Space, a
one-step previous tab, and the pages it holds. A page exists only once its tab
was shown in some window, and one live page exists per tab across windows. The
page lives in the window that last showed its tab, as in Arc: a window that
selects a tab held by another window takes the page over through DevKit's
`move(toWindow:)`, which Core implements by detaching the tab from one Browser's
strip and inserting it into the other's, without unload handlers or a closed-tab
record. Before the page leaves, the window it leaves asks for its last frame
(`snapshot()`, a copy of the compositor surface, possible only while the page
draws there) and, while its sidebar still marks the tab selected, shows that
frame frozen and dimmed to 0.57 over the window background with an empty toolbar
strip. The page also moves to a window that shows its tab when the holding
window selects another tab, when the showing window becomes key, and when the
holding window closes. Pages of Spaces not shown stay alive with their views
detached, so the engine sees them as hidden. A closing window that isn't the
last hands every page it holds, shown or hidden and with its Peek, to another
window, preferring one that shows its tab, with no prompt, as Arc does. ⌘Q and
Quit first show Arc's "Quit Ody?" with Quit, Cancel and "Quit, and don't ask
again", which turns the warning off; Settings ▸ General ▸ "Warn before quitting"
turns it back on. It is on by default, LIKELY as in Arc, and a quit from the
Dock or at logout doesn't ask. Then the last window and quit ask each page's
`beforeunload` handler without closing it, window by window in the order each
window got its pages, as Chrome's shutdown pass in Arc does; a page that asks
comes forward with "Leave site?", and a Cancel ends the pass and keeps the
window or the app running. Then the pages are dropped and the records stay.

Close Tab ⌘W reads "Archive Tab" on an unpinned tab, as in Arc: the page,
wherever it lives, closes as the user would, and once it reports closed the
record leaves the tree for the Archive with the time, its Space, how it was
closed and its index. A page whose `beforeunload` handler wants to stay asks
first with "Leave site?" and a Cancel keeps page, row and selection, as Arc
does; the row's hover ✕ on another tab brings that tab forward while it asks,
as Arc selects it first. A tab without a live page is archived at once. The
window returns to the previous tab if its page is live, else the tab above, else
below; another window that had the tab selected is left with no selection. On a
pinned tab the item reads "Close Tab", the entry stays and the page is dropped
without unload handlers, Ody's own choice. A page the engine closes on its own is
archived the same way. Pin Tab ⌘D toggles the section. Spaces have New, Rename
and Delete without shortcuts; the last Space can't be deleted. Deleting one asks
"Delete your Space?" when it has tabs, then closes all its live pages at once as
the user would, as Arc does: pages without a handler go at once,
the ones that ask come forward with "Leave site?" one after another, and every
one is asked even after a Cancel. Any Cancel keeps the Space with every row,
with the pages already closed staying closed. When every page is gone the tabs
are archived, pinned too, and the window moves to the neighbor Space. Its
Archive entries stay. Its Peeks go without asking and leave no entry, as in Arc,
which runs their handlers and unloads them; Ody drops them.

The Archive is a sidebar mode, as in Arc: Archive ▸ View Archive… replaces the
sidebar with one list across Spaces, grouped by day and newest first, each row
with the favicon, the title and the scheme-less URL, Restore and Delete on hover and in a
context menu, and the page stays live beside it. Restore puts the tab back at the
top of its Space's unpinned section, not selected, with its page made on first
selection from the saved URL and no history; a tab whose Space is gone returns to
the window's Space. Clicking the row itself shows the page in a Peek over the
list; see [Peek](../peek/README.md). Archive ▸
Clear Archive empties it after a confirmation. Each tab carries the time a
window last selected it; a sweep at launch and every 15 minutes archives
unpinned tabs idle for their profile's interval, unless a window has them
selected. Settings ▸ Profiles ▸ "Archive tabs after" offers Arc's 12 hours (the
default), 24 hours, 7 days and 30 days, and there is no setting to turn it off.
The value is kept as Arc keeps it, in the app's defaults, as an entry per
profile and one value for the profiles without one; see
[Profiles](../profiles/README.md). A due tab with a live
page is closed as the user would, so a `beforeunload` handler can keep it; a
kept tab counts as viewed now and is not asked again for another interval, Ody's
own rule, after Arc's idle unload, which never prompts.

File ▸ Restore Last Closed Tab ⇧⌘T walks the window's own closed tabs, not the
Archive, as Arc's does. Each window keeps the last ten closes the user made
from it, in memory: ⌘W, a row's ✕, Remove Favorite and a closed Peek, whichever
window held the page. The list goes with the window and at quit. A page that
closes itself and a deleted Space's tabs are not in it, as in Arc; neither are
auto-archived tabs, Ody's own choice, Arc's being unknown. Each close is also
a step of [Undo](../undo/README.md). The item is enabled
only while the window has something to bring back. A press takes the newest. A
tab that is open again, restored from the Archive or expanded from a Peek, is
selected, switching the window to its Space. One that is gone returns where it
was, selected, even after its Archive entry was deleted, and leaves the
Archive; when its Space is gone it lands at the top of the shown Space. It
comes back with its back and forward history and the page from Chromium's
cache while Chromium still keeps the closed tab. That holds whichever window
held the page, Ody's own choice: Arc keeps the session ID in the window that
held the page, so a tab closed from another window loads fresh there. Arc also
selects a pinned tab again when its ⌘W left nothing selected; Ody doesn't yet.

A page a page opens, with a `target=_blank` link, `window.open` or a ⌘-click,
keeps the page the engine made for it, so `window.opener`, session storage and a
POST's data survive: Core inserts it into the opener's Browser in the background
and DevKit reports it on the opener's page as an event carrying a ready handle,
the target URL and the disposition. The app makes a tab for it that takes the
page's ID and records the opener, and places it as Arc does: after the opener's
last descendant in the unpinned section, where a pinned opener's group sits at
the top. A foreground open, every
`window.open` and a popup that asked for a size included, selects the tab when
the opener's Space is the one shown; a ⌘-click or middle click leaves the
selection and the page loads in the background. A pinned tab's foreground opens
and a Shift-click from any tab go to a [Peek](../peek/README.md) instead. Arc hosts sized popups as plain
tabs too, so there is no popup window. A page that closes itself, as after an
OAuth sign-in, is archived like a ⌘W, and the next selection follows the opener
as in Arc: the next tab below with the same opener, else the one above, else the
opener, before the previous tab. The row shows Chromium's URL-derived title until
the page has one, and the address field the URL at once. Chromium's popup blocker
stays on with its default setting and no indicator; Arc lets no-gesture opens
through from the visible page, which isn't copied.

A page that asks to be shown, with `window.focus()` from its opener or by a
`window.open` that reuses it as a named target, is reported by DevKit as an
event on that page. The window holding the page selects its tab, switching to
the tab's Space when another is shown, and comes to the front, as Arc does: it
switches Spaces for both calls and raises the window that already shows a
reused named tab rather than showing the page twice. Arc does nothing for a
`window.focus()` on a tab already shown; the engine reports both calls the
same way, so Ody raises the window for that too. Chromium grants the request
only to a caller with a recent gesture or to the page's opener, so a page
can't pull the selection to itself from the background.

### Folders

Use **Tabs ▸ New Folder…** to name a folder in a Space’s pinned section.
The sidebar’s **+** and Space menus start an inline rename. A folder’s context
menu can rename it, change its icon or add a nested folder. Selected rows can
be grouped into a folder together.

Folders nest up to seven levels. Drop a row onto a folder to append it, or
between rows to set its position. Dropping into a collapsed folder keeps it
collapsed. If the active tab is inside, its row stays visible through its
ancestor folders. Numbered tab shortcuts follow visible rows. Command Bar
search also finds tabs inside collapsed folders.

Hover over a collapsed folder to search its tabs, including tabs in nested
folders. The preview lists them by last visit and filters by title or URL.
Click a result or use the arrow keys and Return to open it. Escape dismisses
the preview.

The sidebar file stores each folder’s title, icon and ordered children.
Each window saves its own expanded folders in `windows.json`. Deleting a
nonempty folder asks for confirmation and archives its tabs. **Edit ▸ Undo**
restores the folder tree in order.

### Google Calendar previews

Hover a pinned Google Calendar tab or Favorite and choose **Connect Calendar**. Sign in with Google in the new Ody tab. After you connect, Ody returns to your previous view. The card shows six hours of events from the primary calendars connected to this Ody profile. Click an event to open it in the pinned tab, **Join** to open its call in a new tab, or **+** to create an event. The preview refreshes automatically. Use the gear to sign out or add another account.

Turn **Google Calendar** on or off in **Settings → General → Previews Settings…**. **Google Calendar Previews** in Site Controls toggles the site preview. Connecting an account requires a build configured with a Google desktop client.

### Notion Calendar previews

Hover a pinned Notion Calendar tab or Favorite to see the same primary calendars connected to Google Calendar previews in this Ody profile. Use **Connect Calendar** or the gear to manage those accounts. Account changes apply to both previews. Click an event to open it in the source tab, **Join** to open its call in a new tab, or **+** to create an event in Notion Calendar.

Turn **Notion Calendar** on or off independently in **Settings → General → Previews Settings…**. Connecting requires the same Google desktop client as the Google Calendar preview.

### Gmail previews

Hover a pinned Gmail tab or Favorite to see unread messages for its account. The list excludes Social and Promotions. Select a message or **New Email** to open it in the same tab. A red dot on a Gmail Favorite means a message arrived after you last viewed that Favorite. Opening it clears the dot while the messages stay unread in Gmail.

Turn **Google Mail** on or off in **Settings → General → Previews Settings…**, or use **Gmail Previews** in Site Controls. If Ody cannot load the feed, the card shows an unavailable message.

### Outlook Calendar previews

Hover a pinned Outlook Calendar tab or Favorite and choose **Connect Calendar**. Sign in with Microsoft in the new Ody tab. The card shows events from the connected account’s default calendar. Click an event to open it in the source tab, **Join** to open its call in a new tab, or **+** to create an event.

Personal and work calendars connect separately in each Ody profile. Use the gear to sign out of Calendar. You can also turn the preview off in **Settings → General → Previews Settings… → Outlook Calendar**.

### Outlook Mail previews

Hover a pinned Outlook mailbox or Favorite and select **Sign In** in the preview. After you grant read access, the card shows up to 25 unread Inbox messages. Select a message or the **+** button to open it or compose in the source tab. Right-click the card and select **Disconnect Outlook** to remove its saved connection.

Each Ody profile has separate personal and work Outlook connections. A shared-mailbox pin previews the inbox of the connected account. **Settings → General → Previews Settings… → Outlook Mail** controls the preview. Sign-in requires a build configured with Ody’s Microsoft application ID.

### Recent-page previews

Hover over a pinned Linear, Notion or Figma tab or Favorite to see recent
pages from its profile. Linear shows visits from the last 30 days, including
chats, and skips pages titled exactly `Inbox` or `Linear`. Each row shows
the visit age. Issues also show their ID. Selecting a row opens it in the
hovered tab. The **+** button opens Linear’s New Issue page there.

Notion and Figma show recent documents and open the selected URL in a new
tab in the current Space. Ody shows up to five results from the newest 100
matching history entries. The stub uses visits from the current run.
Chromium uses the profile’s saved browsing history.

**Settings → General → Previews Settings…** has a switch for folders and a
shared switch for recent pages. **Site Controls** can turn an individual
site’s previews off. Ody remembers that choice when the shared switch is
turned off and back on.

## Window frame

The window has no title bar. As in Arc, the sidebar's header has window buttons
of its own (`WindowStandardButtons`), made with AppKit's factory and laid out
there, their centres 24 pt down at x 20, 43 and 66. Away from the pointer a
disc covers each and the group is at 10% over light content and 33% over dark;
under the pointer they are the system's. The window's own buttons are hidden
outside full screen. The window takes them at its creation, as Arc's does: once
the header's exist, AppKit hands those out in their place. The Library's rail
has a set too. The sidebar is 241 pt wide to start and drawn straight on the
window's surface, which also frames the page: a card flush with the sidebar and
10 pt in from the other edges, with 6 pt corners, no border and a soft shadow.
Under a page the card is opaque white, or black in a dark window, and over
that is the page's root background colour from Chromium's compositor frames,
none until the page's first frame, as Arc's engine reports it. A page that has
not painted yet is covered by Arc's placeholder, the same white or black,
until its first frame or for 3 s at most, so a new page never shows the frame
its recycled compositor last drew for another; a page that has painted is
never covered again. The card is already opaque while a selected tab's page
is being made. With no tab selected it is Arc's
`emptyWindowContentBackgroundColor`, white at 66.6% over the Space's theme, or
10% in a dark window, with the same shadow.
The header row and that frame drag the window, and a double-click there does
what System Settings asks of a title bar. Hiding, floating, resizing and
swiping the sidebar are in [Sidebar motion](../sidebar-motion/README.md).

The sidebar's toggle, back, forward and reload sit in the header beside the
window buttons, over a field that shows the page's host without a leading `www.`. A click on the field
opens the command bar, and the pointer over it shows copy link and Site
Controls, which the permission prompt hangs from. As in Arc, both stay drawn
while the prompt or Site Controls is up. View ▸ Show Toolbar (⇧⌘D) moves all of
that into a 32 pt bar along the top of the card. The setting is one for every
window and kept across launches, under Arc's key `topBarURLEnabled`. A page's
loading shows as Arc's pill, in the margin above the card; that place is Ody's
own.

The toolbar takes its page's colour by Arc's rule. The colour is one pixel of a
thumbnail of the page: its top right corner, one row down. The thumbnail is
Chrome's tab preview of the whole page view, scaled down and sent through JPEG,
so a hairline at the page's edge blends into its neighbours. Nothing else is
read: not `theme-color`, not the favicon, not the page's background.

- **When.** A page is sampled while its toolbar shows it: 250 ms after it
  starts being shown, unless its colour is under half an hour old; after a
  document loads; and a second after a navigation inside one. Scrolling and a
  page that recolours itself don't sample. The two load moments are Ody's own,
  set near the delays measured in Arc, whose triggers aren't decoded.
- **Settling.** Every sample shows at once. One that differs from the sample
  before it, and from the host's cached colour, asks for another 400 ms later,
  at most four times.
- **Cache.** A settled colour is kept by a hash of the page's host, in the
  app's defaults under Arc's key `TopBarColorCache` and in its format, the 50
  used last. It shows when a toolbar meets a page it has no sample for; with
  neither, the toolbar starts white.
- **Drawing.** The colour is drawn as sampled. A sample fades in over 0.18 s; a
  tab switch and showing the toolbar don't animate. Text and icons are white at
  0.75 or black at 0.6, whichever contrasts more with the colour by WCAG, white
  on a tie, whatever the app's appearance. With no page the empty card shows
  through, which is Ody's own.
- **Toolbar hidden.** Nothing takes the colour and no page is sampled.

| Layer | What it holds |
| --- | --- |
| UI | The toolbar's colour, its fade and its foreground |
| DevKit | `TopBarColorClient`: per-page state, the sample rule, the requests and the cache; a page's `requestThumbnail()` and `thumbnail` event |
| Core | The thumbnail request, into Chrome's own tab thumbnail, and an event for every thumbnail Chrome makes of the page |
| Chromium | `features::kTabHoverCardImages` is turned on, which gives a tab its thumbnail helper; patches 0015 and 0016 give its thumbnails ArcCore's rules ([Recent-tab switcher](../tab-switcher/README.md)) |

The prompt always hangs from wherever the address is. With the toolbar hidden
and the Library open there is no address on screen, so, as in Arc, no prompt is
drawn and the request waits. Ody shows it when the Library closes; Arc holds it
until the sidebar is next shown or hidden. With the sidebar hidden, as in Arc,
it slides in for the prompt and stays while the prompt is up.

The surface is the Space's theme, drawn as Arc draws it. At the bottom is the
window's material, which shows the blurred desktop while the window is active
and is opaque otherwise. Over it lie an underlay, the theme's colours at the
alpha its intensity gives, and its texture. A theme is a value in the shape Arc
stores (`WindowTheme`): a gradient or a single colour with its intensity,
texture and translucency style, the appearance of the chrome over it, and the
palettes the chrome's colours come from. Each Space keeps its own, and a window
shows its Space's. A Space without one shows Arc's default theme: a light and a
dark gradient, chosen by the system's appearance. A theme is made in the
[theme editor](../space-theme/README.md). The four textures are Ody's own,
generated to match Arc's.

What is drawn over the surface takes few colours from the theme, as in Arc. A
theme carries a light and a dark palette, and the appearance of its content
picks one. Row titles are the palette's title colour. A Space's icon, beside its
name and when current in the dock, is the palette's strongest colour
(`maxContrastColor`), as are the placeholder favicon and badges. Everything else
is black over light content and white over dark, at fixed alphas: the Space's
name 45%, the field's prompt 30% with its magnifier at 40%, New Tab 30% or 45%,
the header's icons 57% or 59%.

The dock's "+" opens Arc's menu above it, inside the sidebar: New Space, New
Folder, New Easel, New Boost, New Split and New Tab, with what Ody lacks greyed.
Like the command bar, it goes by the app's light or dark, not the theme's
content, and takes that side of the window's palette: the card is
`backgroundExtra`, the chosen row and the dividers `hover`, the shortcuts
`subtitle`. It is an AppKit popover with its arrow hidden, so its rim and
corners are the system's, where Arc's draws a small arrow of its own.

A stand-in, waiting for its own slice: the sidebar's field opens the centred
command bar, where Arc anchors a narrow one over the field.

## Page presentation and recovery

A new window opens with nothing selected and the command bar open, so no page
is made until a tab is picked: on the key window's Space, a step down and right
of it. With no window open, from the Dock icon or New Window, it opens on the
last focused Space, a step on from the frame the last window closed at, as
Arc's does; a link from another app opens its window the same way with the
link's tab selected and no command bar. Only the window a launch opens with
none to restore selects a tab, the first unpinned, else the first pinned,
which is Ody's own. A restored window comes back on its saved Space with
nothing selected and no page, as Arc does. A
selected tab without a page shows the window background and its saved URL in
the address field; Arc shows Chromium's blank view and `about:blank` there,
which isn't worth copying. A sidebar row looks the same whether its page exists
or not, as in Arc, and a tab with no title yet reads "Untitled". The row starts
with the favicon Chromium's favicon driver chose for the live page, wherever
the page lives, else the favicon the tab's page last showed, kept beside the
sidebar file as Arc shows it after a relaunch, else an empty tile. The page also carries Chromium's
security level for its visible URL, neutral, secure, warning or dangerous,
which nothing shows yet.

A page whose renderer has died, crashed, killed or out of memory, shows a
native crashed page with a Reload button in place of the engine's view, in the
window and in a Peek, until a reload starts a new renderer. Arc replaces
Chrome's sad tab in its engine, which reports only that the renderer is gone and
later that a new one is ready; its app keeps the crashed state and draws its own
page. Ody does the same: Core reports both events, DevKit keeps the state, and a
Chromium seam like the one for permission prompts stands in for Chrome's sad
tab, which wants a BrowserView and aborts without one. The words on the page
are Ody's own.

A page's `alert`, `confirm`, `prompt` and "Leave site?" show as Arc shows them:
one panel centred on the window over a scrim that covers sidebar, toolbar and
page alike, with Chrome's words, "host says" above the message, OK and Cancel, a
prompt field with its default text selected, and "Reload site?" for a reload.
Enter accepts and Esc cancels; Esc does nothing to an alert. The window's own
commands wait while the panel is up, other windows and quit stay usable. Chrome's
dialog managers keep their policy: an `alert` from a page that is hidden or in a
window that is not key returns at once and its panel waits until the page is
shown in a key window, a hidden `confirm` or `prompt` is cancelled at once, a
navigation or a tab switch under a dialog dismisses it, and a page that is the
Browser's active tab behind a tab with no page keeps its alert waiting, an Ody
quirk. From a page's seventh dialog on the panel offers "Don't show this again",
which answers that page's later dialogs unasked for the rest of its life, as
Arc's does. Arc replaces Chrome's two dialog views in its engine and draws the
panel in its app; Ody does the same through `SetNativeDialogFactory` for the
app-modal view and patch 0008 for the tab-modal one, both reaching the page's
observer with a reply to call once and a dismissal when the engine closes the
dialog. The panel's colours follow the system appearance, Ody's own; Arc's is dark.

The engine is built without DCHECKs, as Arc ships. A Blink assertion that is
wrong for a valid layout killed renderers on real pages, and Chromium has
thousands more like it; `chromium/args.gn` turns them off and keeps the
dangling-pointer detector on explicitly, since its default follows DCHECKs.

Related: [Peek](../peek/README.md) · [Favorites](../favorites/README.md) · [Saved state and recovery](../saved-state/README.md).

Return to the [feature inventory](../README.md).
