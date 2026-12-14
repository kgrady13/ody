# Peek

Settings → Links has two independent switches, both on by default. With
Shift-click Peek off, Ody honors Chromium’s request for a new browser window.
That fallback is Ody’s choice.
Turning off automatic Peek for Favorites and Pinned tabs makes the links it
would have peeked open a new tab instead, as in Arc: the switch picks a Peek or
a tab for the page, and the pinned tab keeps its address either way. A
Shift-click still opens a Peek while its own switch is on.
Both switches apply across windows and profiles. The pane's other controls are
[Little Ody](../little-ody/README.md)'s.

A Peek shows a page over the window as part of the tab it was opened from.
By default, a pinned tab's cross-host link clicks, `target=_blank` links,
`window.open` calls and sized popups open a Peek, as in Arc. A Shift-click on a
link in any tab does too. Chromium reports it as a new-window open. Same-host
links navigate the pinned tab in place, and so do links to the host of its
saved address. Core does what ArcCore does: every page has Chromium's renderer
preference that hands every top-level navigation to the browser, so the
navigation reaches the page's `OpenURLFromTab`, which asks the app through
DevKit before a link navigates the page. It asks whatever made the request and
whatever the two addresses are, as ArcCore does, so a pinned tab on a `file:`
or internal page follows the same rules; an address the browser refused the
page, `about:blank#blocked`, goes nowhere. The app answers from the page's tab,
as Arc's `navigationAction` does, and a link it turns away becomes a new page,
reported like any opened page. A link another app opens, `mailto:` and the
like, navigates, and the engine hands it to that app; Arc's app does that
before its rules too. One no app opens goes through the rules. Hosts, not origins: Arc peeks `example.com` →
`www.example.com` and navigates an http → https change in place. A pinned tab
or Favorite that is a pane of a split view navigates freely, as an unpinned
tab does: Arc's rule stops at a split view ancestor.

A sign-in stays in the tab, as in Arc. A link to a known sign-in address
navigates in place: Arc's nine rules, `URL.isKnownAuthFlowURL`, cover a `login`
path or an account-like host label on the same registrable domain, `console.`
before the tab's host, any `oauth` host or path, and Google, Apple, Okta,
Microsoft and Atlassian addresses. When the page's address changes to such an
address on another host, by a link or by a redirect, the page is unlocked for
the sign-in and every link navigates in place, whatever its host, until the
page is back on the host it left or on its saved host. The address is the
committed one, `Page.committedURL`, as Arc's page URL is: one that a load asks
for and is redirected away from never opens the lock, and is never the host
the page left. The first address a
page leaves is its tab's saved one, where Arc's page state starts, so a page
that comes up already on a sign-in page is unlocked. The registrable domain
comes from the DomainParser package at the version Arc bundles.

An address given to the tab in the command bar is judged by the same rules, as
Arc's `navigateWindowContent` does: from a locked pinned tab or Favorite, one
on another host opens an ordinary tab at the top of the Space and leaves the
pinned tab where it is; one on the tab's host, on its saved host, a known
sign-in address, or any address while the page is unlocked loads in place.
Until the page's first commit the tab is judged from its saved address, where
Arc's page state starts. A search goes the same way, which is unverified in
Arc. The new tab opens in the
Space in front; Arc also asks its routes there.

Script navigations without a
gesture peek too, as Arc's do; a server redirect to another host follows in
place, since the decision is made once at the start. Form submissions, client
redirects such as `location.replace` and blank loads never leave the renderer:
Chromium's own check hands all of them over, and patch 0006 adds the
exclusions Arc's renderer has. The port and Arc's exclusions for meeting-join
links are untested.

The Peek is a view in the window, not a window of its own, with Arc's measured
geometry: 80% of the content area's width by the height minus 23 pt, centered 11
pt from the top, with 8 pt corners, no border and the page card's shadow, on
Arc's `Gray1` card, near-white or near-black. Over the card is the page's root
background colour, as under the window's page card, so a page that draws nothing
shows its own colour. The 31.5 pt toolbar with back, forward, reload or stop and
the scheme-less URL with the host in bold shows only with View ▸ Show Toolbar,
as Arc's does, and takes its page's colour and inks as the
[window's toolbar](../sidebar/README.md) does: in Arc it is the same view, and
the Peek's page is sampled as any page a toolbar shows.
With the toolbar hidden the page starts at the Peek's top and the sidebar stands
in for the toolbar: its URL field shows the Peek's host, its back, forward and
reload act on the Peek, and a permission prompt from the Peek hangs from the
field's Site Controls button, bringing a hidden sidebar out as a page's prompt
does. Loading shows as Arc's pill in the margin above the Peek. Under it the
opener's card fades to 30% and shrinks 9 pt at each edge, as Arc's does, and
nothing else is dimmed. ✕ and Expand sit 13 pt right of its top corner as Arc's
modal buttons: the glyph in a capsule of the Space theme's `backgroundExtra`, in
its `foregroundPrimary`, with a shadow that strengthens as the button lifts
under the pointer. The sidebar stays live under the Peek, the opener's row
carries the Peek page's favicon as Arc's badge, a 24 pt tile of black at 7%
(white at 8% in dark) with 6 pt corners, the window title reads the Space name
while a Peek shows, and keyboard focus goes to the Peek page. Selecting another
tab or Space hides the Peek and keeps its page alive; reselecting the opener
shows it again. The page's history is its own. Back, Forward, Reload and Stop
act on the Peek while it shows; ⌘W closes it and Tabs ▸ Expand Peek ⌘O expands
it, Arc's two shortcuts for it; Esc does nothing, as in Arc. ⌘L, New Tab, Pin
Tab and tab switching keep acting on the window beneath, Ody's own choice: Arc's
⌘L opens its command bar prefilled with the Peek's URL, which Ody doesn't have.

Inside a Peek, plain links navigate the Peek. `target=_blank` and `window.open`
make a selected tab after the opener's earlier children, which hides the Peek
until the opener is reselected; a ⌘-click makes a background tab there and
leaves the Peek up. A Shift-click inside a Peek makes a tab too, Ody's own
choice. Expand follows Air Traffic Control, as Arc does. Within the opener's
Space, the new tab follows the opener's earlier children. In another Space it
goes to the top, and the live page moves with its history. A link to another
site whose route goes to a Space of another profile opens no Peek, as in Arc:
it loads afresh in a new tab there, with automatic Peek on or off. Expand makes a new tab even when one is
already at that URL, as Arc's does. Tabs ▸ "Open in ‹Space›" names the shown
Space wherever the route goes, as Arc's does. ✕, a click on
the backdrop and ⌘W close the page as the user would, so a `beforeunload`
handler can keep the Peek with "Leave site?" over it, as Arc does, and archive
it under the tab's Space once it is gone, as do archiving the opener, closing
the last window and quitting; a page that closes itself leaves no entry. When
another window takes the tab's page, on selection or because its window closed,
the Peek goes with it, as Arc's does. A tab has
one Peek: a new request while one is up closes the current one as ✕ would and
archives it at once, Ody's own choice. ⇧⌘T in the window that closed a Peek
selects its tab and brings the Peek back over it with its history, removing
the entry, as Arc does; nothing shows when the tab already has a Peek, or when
the tab is gone, which also keeps the entry. A Peek that closed itself, one
replaced by a new request and one archived with its opener are not brought
back. Restore in the Archive makes the entry a tab at the top of the unpinned
section, not selected, as Arc does. A route to another Space than the shown one
decides the Space. Otherwise it goes back to the Space it came from, and to the
shown Space when that one is gone; the Default doesn't apply. A toast says "Tab restored to ‹Space›.
Click to view.", and a click on it leaves the Archive and selects the tab.
Nothing about a Peek is saved, so none survives a relaunch, as in Arc.

Clicking an Archive row shows the entry's page in a Peek over the list, made
from the saved URL with no history, centered over the whole window as Arc does
over its Library, with nothing dimmed behind it; the entry stays. Its Expand
removes the entry and puts the tab, selected, at the top of the unpinned section
of the Space the window shows, ignoring routes, as Arc does. When another window has already
brought the entry back, Expand selects that tab instead of adding a second row,
Ody's own choice after Arc's ⇧⌘T, which selects a tab that is already open.
Closing it, or leaving the Archive view, closes the page and keeps the entry;
leaving the view is Ody's own choice. A page such a Peek opens has no tab to
join, so it goes to the top of the shown Space, Ody's own choice. The third
control, Arc's Create Split View or Add to Split View, makes the Peek's page a
pane on the right of the tab it was opened from; Ody's own for now, it shows
only where that tab can take a pane, so not on a pinned tab or a Favorite.
Arc's copy-link icon doesn't exist in Ody yet.

## Air Traffic Control

In Settings → Links, choose **Air Traffic Control…**. As in Arc, **New Route**
adds a row at the bottom: **Contains** or **Is equal to**, a URL pattern, and
the Space it opens in. The **Default** menu handles links from other apps that
no route matches.
Both menus list every Space as "Space (Profile)", then **Most Recent Space**
and **Little Ody**, which takes links from other apps. Edits apply when the dialog closes with ✕ or Escape, and
blank routes are dropped then. Routes are kept in `StorableLinkRouting.json`,
in Arc's format.

As in Arc, the first matching route in the list wins. Contains looks for the
pattern anywhere in the URL, ignoring case. Is equal to compares the host and
path, ignoring case, scheme, port, query, fragment and a trailing slash; a
pattern without a scheme is a host, so `host:port` never matches. A route whose
Space was deleted stays, with a blank menu, and its links from other apps go to
Most Recent Space.

Links from other apps open in a new tab at the top of the routed Space, in the
last active window, which switches to that Space; Most Recent Space is the
Space it shows. Arc makes a new tab each time, even when one is already at that
URL, and so does Ody.

Inside the app only a matching route moves a page, as in Arc, whose lookup there
never reads the Default: a link from a pinned tab or Favorite, Peek Expand and
Archive Restore stay where they are with no route, and with a route to Most
Recent Space, to a deleted Space or to the Space they are already in. Arc asks
from the Space in front, and a page out of sight opens no tab there. Ody's own
choice is to ask from the Space of the page that opened the link, so a pinned
tab or Favorite still loading behind another profile's Space keeps its link:
the Peek waits on its tab, and a tab it opens joins its own Space.

Related: [UI architecture](../../architecture/ui/README.md) · [Sidebar state](../sidebar/README.md) · [Favorites](../favorites/README.md) · [Saved state and recovery](../saved-state/README.md).

Return to the [feature inventory](../README.md).
