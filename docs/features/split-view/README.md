# Split View

Ody implementation notes. The [UI architecture](../../architecture/ui/README.md)
describes the broader intended responsibilities.

A split shows two to four tabs side by side or stacked in the page's place, as
Arc's does. It is one entry of the sidebar whose children are its tabs in pane
order, and each pane is an ordinary tab with its own page.

- **Making one.** A row's menu ▸ Open in Split View puts that tab on the right
  of the selected one, or adds it as the last pane of the selected split. ⌥Return
  in the ⌘T bar opens the address in a new tab on the right of the current one.
  The new pane takes the focus. A split holds four panes at most, Arc's limit.
- **From a link.** The page menu's Open Link in Split View opens the link in a
  pane on the right of its page, focused. A Peek's third control does the same
  with the Peek's page. So does an ⌥-click on a link, also on an image link or a
  `download` one: Blink makes it a save, which every page hands to the browser
  at once (patch 0019), Core passes it on as a background page, and the window
  puts a background page in a split while ⌥ alone is held, as Arc's does. Any
  open of a page in a new foreground tab while the click had ⌥, as a
  `target=_blank` link or a `window.open`, is a split too, by ADK's rule. An
  ⌥-click inside a frame is a download, as in Arc.
- **Dropping a tab on the page.** A sidebar tab dragged over the page turns
  into Arc's card over about 0.27 s, staying solid: black at 0.9 with 20 pt
  corners, its favicon and its title, 249 pt tall and as wide as the pane one
  more pane would make at that scale, so it narrows as the split grows. The
  pointer keeps its place on it. On a lone page an edge makes a split with it:
  the outer 40 % at the sides, 50 pt at the top and 40 pt at the bottom, and the
  top and bottom make a stacked one. In a split a pane's outer 80 pt on either
  side, a third of the pane where that is less, and 50 pt at the ends of a
  stacked one, insert the tab there while there is room. The panes take the
  places they would have after the drop, over 0.21 s easing out, moved and not
  resized, around a slot with no fill and a 2 pt light border; the first slot
  slides open the same way. The rest of a pane outlines it: the tab replaces
  that pane's tab, which is a plain tab again right after the split; on a lone
  page the drop only selects the tab. The dropped tab takes the focus, and the
  panes are laid out at once. While the tab is over the page the window shows
  what it showed before the press.
- **The slot.** Over a shown slot Arc's slot classifier decides. A split's slot
  holds anywhere over it. A lone page's slot holds too, but a tenth of it, up to
  100 pt, at either end across its axis moves it there: the top and bottom of a
  side slot make it a top or bottom one, and the sides of a top or bottom slot
  make it a side one. Within 100 pt more of the slot's own outer edge it holds.
- **Dragging the tab the window shows.** A lone tab dragged over its own page
  gets the same edges and no middle. The drop is Add Split View there: the tab
  is in the slot it was dropped on and the empty pane, with the command bar, is
  where the tab was, stacked for a top or bottom drop. A pinned tab does the
  same and stays pinned until the pane is filled. A Favorite shows the slot and
  its drop does nothing, as Arc's.
- **Dragging across Spaces.** A dragged item held still, within 3 pt, at an
  edge of the sidebar pages the window to the Space on that side: the 20 pt
  inside the sidebar's left edge and 80 pt before it for the Space before, the
  20 pt inside its right edge and 30 pt past it for the next. The first page
  comes 0.45 s after the pointer stops and the next ones 1.06 s apart, and it
  stops at the first and the last Space. The Space left shows what it showed
  before the press. On the strips outside the sidebar there is no line and no
  drop. A drop in the list of the Space paged to moves the item there, and the
  window stays on that Space. Within a profile the item isn't selected, and
  that Space keeps its own selection; in a Space of another profile it is, the
  last tab of several, loading again there. Over its page the edges and
  the middle work on that Space's selected tab, and the tab leaves its own
  Space for the split; with nothing selected there the whole card is outlined.
  A drop on that card, or on the middle of a lone page there, moves the tab to
  the top of that Space's list and selects it. A drop on the Favorites lands in
  the grid shown, that Space's profile's. A Space of another profile asks
  "Move tab to…?" first.
- **The Space switcher.** An item held within 2 pt on a Space's icon for 0.1 s
  switches to that Space, and a drop on an icon puts the item at the top of
  that Space's list, selected only when the Space is of another profile. A
  release before the switch takes the window there with the drop, and the
  Space left shows what it showed before the press.
- **Add Split View.** View ▸ Add Split View ⌃⇧=, New Split in the dock's "+", Add
  Split View in the selected row's menu and Add Tab… in a split's open an empty
  pane at the end with the command bar. Return opens the row in a new tab in
  that pane, Switch to Tab moves that tab into it, and Escape or the pane's ✕
  takes the pane away. Nothing is stored until the pane is filled, and no pane is
  outlined meanwhile. The binding is Arc's `addSplitView`, which a page sees
  first; it can be changed in [Settings ▸ Shortcuts](../key-bindings/README.md).
- **The toolbar's Split View menu.** With View ▸ Show Toolbar, the button after
  Site Controls opens a menu at the pointer: Add Right Split, which is Add Split
  View, Add Left Split, then Add Top Split and Add Bottom Split, which stack the
  page with the empty pane and store the split stacked once it is filled. It is
  off while no tab is selected, and a split has no toolbar.
- **The pane's menu.** The focused pane's bar has Arc's Split View menu before
  its ✕: Move Left and Move Right, Add Right Split and Add Left Split, which
  open the empty pane beside this one, Separate Tab from Split, and Convert to
  Vertical Split View. In a stacked split they read Up, Down, Top, Bottom and
  Horizontal. A pane at an end can't move past it, and a full split takes no
  pane.
- **Stacked splits.** Convert turns every pane and keeps the factors. A stacked
  pane's bar shows the whole address after its scheme.
- **Resizing.** The gap between two panes is the handle, with a 2 × 24 pt grip
  in its middle, white 0.2 and 0.49 while the pointer is anywhere on the gap,
  and the resize cursor. A drag moves the edge with the pointer, with no
  snapping, and neither pane beside it goes under 220 pt. A double click gives
  the two panes equal parts over about 0.19 s. The window keeps its own sizes
  for the split it shows, and the split's stored factors take them when the
  resize ends, so another window and a later selection start from those.
- **Panes.** They share the page's area by the split's factors, equal until a
  pane is resized or one is added, 10 pt apart and none under 220 pt, so panes
  that don't fit run past the window's edge. Each has a 32 pt bar in its page's
  colour: back and forward, copy link while it is wide enough, Arc's "Site is
  not secure" mark on a page that isn't, the host, and a ✕ that closes its tab.
  The focused pane also has reload and Site Controls while it is wide enough,
  and the Split View menu. A split has no window toolbar, and Show Toolbar is
  off while one is shown. In a split the sidebar's address field has Share
  Split View… in Site Controls' place, and shows the search prompt while an
  empty pane waits.
- **Focus.** The focused pane is the window's selected tab. It has a 2 pt
  outline inside its edge and a glow into the gaps beside it, over its
  neighbours' edges. Beside other panes the gap is the window's own, only a
  little darker at their edges. A click on a
  pane's page reaches the page and focuses the pane: the engine reports which
  page has the keyboard, as ArcCore's `hasFocus`, and the window follows it. A
  click on a pane's bar focuses it too.
- **Sidebar cell.** One card for the split with a small card for each tab. A
  press selects the split with the pane the window focused in it last, and on
  the selected split the tab pressed. Under the pointer the selected split
  shows a ✕ for each tab, with its title while there is room, and lights no
  tab; one that isn't selected shows a single ✕, its tabs making room for it,
  that archives all its tabs. A tab's tooltip is its title; Edit ▸ Undo, "Undo Archive Tabs", brings the split back whole,
  with its ID, where it was. Its menu has Share Split View…, Separate All Tabs,
  Add Tab…, Convert, and for each tab Separate from Split View and Archive Item.
- **Dragging a split.** A press anywhere on its cell, selected or not, drags
  the whole split, which stays selected. The copy is the cell as it looks
  selected and under the pointer, at 0.9. The list, the pinned section and the
  Favorites grid take the split whole; over the grid the copy turns into its
  tile, and a Favorite split's tile dragged out turns back into the cell. A
  split is never dropped on the page: the one under the drag is itself.
- **Dropping on a row.** A tab held on the middle half of another row for
  0.2 s from entering it turns that row into the split it would make: the row's
  tab keeps its card and a lit empty one takes the held tab's place, before it
  from the row's left half and after it from its right half, with the held copy
  still over it. The drop makes it there, in that order, a pinned row's in the
  pinned section, and the held tab takes the focus. Held on a split's cell, the
  cell lights up and the tab joins it first, or last from the cell's right half;
  a full split lights up and takes nothing. On a row's edges the line comes back.
  A split's cell and the Favorites never combine.
- **Change Icon….** The cell's and the tile's Change Icon… open the icon picker
  below the cell; a pick applies at once and the picker stays. A split with an
  icon is drawn as a row: the icon where a row's favicon is, then its title or
  "N Tabs"; a titled one's icon takes the count badge's place, and a Favorite
  split's tile shows only the icon. Reset Name and Icon, in the menu once
  either is set, clears both and brings the tabs back. Stored as the split's
  `customInfo` icon.
- **Duplicate.** The cell's and the tile's Duplicate put a copy right after the
  split, with new tabs at the same addresses and its title, layout and sizes.
  The copy isn't selected, and its pages load at once in the background.
- **Move to.** The cell's and the tile's Move to ▸ list every Space in the
  dock's order, then New Space…. The split goes whole, with its pages, to the
  top of that Space's list, a pinned one to its pinned list; a selected split
  takes the window to that Space, one that isn't leaves the window where it is.
  New Space… opens Create a Space and moves the split into the Space once it is
  made. A Space of another profile first asks "Move tabs to ‹Space›?", with
  Don't ask again, Cancel and Move it; the split's pages then close and load
  again in that profile from their saved addresses, at once if the window
  follows and on selection otherwise, without the old profile's cookies,
  storage or history.
- **Dropping a link.** A link dragged from a page onto the list opens a tab at
  the line, loaded in the background; onto a split's cell it joins the split,
  loaded in the background, and the split isn't selected.
- **Pinned splits.** Pin Tab on a split's tab pins the whole split, Unpin Tab
  puts it back at the top of the list, children and sizes kept. A pinned split's
  tabs keep their pinned address, and its panes show no "/". On the selected
  pinned split the cell has one "—" under the pointer, and it and ⌘W unload all
  its pages and leave nothing selected, the split staying pinned; a pane's ✕
  archives that pane's tab and the other stays as a plain pinned tab. The ✕ of
  a pinned split that isn't selected archives its tabs.
- **Favorite splits.** Favorite Tab on a split's tab files the whole split under
  the profile's Favorites, as one tile in the grid: a 12 pt favicon on each
  pane's part, two parts side by side and three or four in a 2 × 2 grid filled
  by column, so a third pane takes the whole right column; selected, one card
  with the panes' favicons' tint and ring, the ring also between the parts; not
  selected, the tile's card cut into its parts 2 pt apart, which light together
  under the pointer.
  A click selects the split with the pane focused last, ⌘W leaves nothing
  selected with its pages kept, and the tile's menu has Archive Item, which
  archives its tabs, and no Remove Favorite or Rename….
- **A pinned tab or a Favorite in a split.** Every way of making a split with
  one, as either tab, takes the tab's own item and page into a new split at the
  top of the list, and a copy keeps its place, its page loaded at once in the
  background at the address the page was at. Open Link in Split View from a
  pinned tab does the same, with no Peek.
- **A split's title.** Rename… in the cell's menu edits it in place, starting
  with "2 Tabs" selected. A titled split shows a 16 pt badge with its count
  where a row's favicon is and the title where a row's is, in place of its tabs.
- **Shortcuts.** As Arc's, and bindable in Settings ▸ Shortcuts: ⌃⇧1 to ⌃⇧4 focus
  a pane, ⌃⇧] and ⌃⇧[ the next and previous with wraparound, ⌃⇧- (View ▸ Close
  this Split Pane) closes the focused pane's tab, and View ▸ Separate Page from
  Split View has no key. The numbered ones are hidden menu items, as Arc's are.
- **Elsewhere.** The ⌃⇥ switcher shows a split as one card, its panes' pictures
  side by side in a white frame with a favicon under each, as Arc's. The command
  bar lists a split once, as Switch to Split View.
- **Closing and separating.** ⌘W and a pane's ✕ close that pane's tab, and the
  next pane takes the focus. A split left with one tab is that tab again, where
  the split was. A separated tab is selected, alone, right after the split.
- **Windows.** A split's pages are in the window that showed it last, all of
  them. Another window on the same split keeps its panes and its own focused
  pane, with each page's last picture, and takes the pages when it becomes key.
- **Storage.** The entry is saved as `splitView` with Arc's
  `SidebarSplitViewData` fields: `itemWidthFactors` as Arc's flat list of an ID
  and its factor, and `layoutOrientation`.

Ody's own:

- A tab dropped on the page of a Space it isn't in, with nothing or one tab
  shown there, moves to that Space and is selected, as the card over the page
  says; a pinned one arrives unpinned, as by a drop in the list. Arc's drop
  with nothing selected there moves nothing and takes the window back to the
  tab's own Space; on a lone page there Arc's wasn't tried. A Favorite is
  only selected, as before.
- After a split is selected again, the outline and the keyboard are both on the
  pane the window focused last. Arc draws the outline there and sends typing to
  the last pane.
- Favorite Tab files a split under Favorites as well as a drag onto the grid,
  Arc's way. Unfavorite Tab puts it back at the top of the list. A tab dropped on the page of a pinned tab or a
  Favorite follows the copy rule, LIKELY as Arc's other ways in; Arc's wasn't
  tried.
- A titled split's badge is in the focus outline's colour, LIKELY Arc's (#2932E5
  and #2229DD measured on the default theme), and its corner radius is a guess.
  Clearing the title brings the tabs back; Arc's wasn't seen. With a title, a
  click selects the split, and the selected one has no ✕ under the pointer.
- The panes are equal while one is empty; Arc's sizes with an empty pane beside
  resized ones weren't seen. The menu's icons are near Arc's, not its own.
- Reload leaves a pane's bar under 300 pt. Arc's had none at 278 pt and one at
  421 pt.
- The focus outline is the theme palette's shaded entry in dark and its darkest
  in light, which gives Arc's blues on the default theme; other themes weren't
  measured.
- ⇧⌘T after a split's ✕ brings its tabs back one at a time, as plain tabs;
  only Edit ▸ Undo rebuilds the split. A pane's tab closed by its ✕ or ⌘W comes
  back into its split while the split is there, else as a plain tab. Arc's
  result for both wasn't seen.
- Share Split View… is there but off: Ody has no sharing.
- Change Icon… uses Ody's Space icon picker, SF Symbols and a short emoji list,
  where Arc's has its Ionicons and every emoji with a search; the icon is kept
  as a Space's is, a symbol's name or the emoji, not Arc's `iconType` shape.
  The icon's grey is the theme's secondary glyph, near Arc's measured #94939C,
  and a Favorite split's tile with an icon, selected, is a plain selected tile.
- Where New Space… puts the Space, after the window's, wasn't seen in Arc. When
  its profile differs, Ody asks and reloads as for any other profile's Space;
  Arc moves the split there without asking and keeps its pages in the old
  profile, which looks like a bug. Where Arc keeps Don't ask again wasn't
  found; Ody keeps it under Arc's setting name. A pinned split moved within a
  profile stays pinned, as Arc's does across profiles. The sheet's mascot is a
  symbol, as on Ody's other dialogs.
- A link held on a plain row opens at the line. Arc's goes into that tab's
  item, out of sight, which looks like a bug. A link dropped on a pane isn't
  handled by the app; Arc's opens as a tab after the split.
- A split's row in the command bar takes its focused pane's title; Arc's row
  title wasn't recorded. Picking it from an empty pane switches to the split;
  Arc's rule there wasn't made out.
- A stacked split's drop ends are 50 pt, and its card keeps the side by side
  card's scale; Arc's weren't measured. The slot's border in light is black at
  0.25; Arc's light wasn't measured. The lit card of a row's combine preview is
  the selected card's fill; Arc's lay under the held copy in every capture. Only
  a tab that can be in a split can be dropped.
- Paging Spaces under a drag uses the times measured on Arc, whose 0.35 s timer
  is restarted by AppKit's drag updates, and reads the pointer where Arc puts
  two panels beside the sidebar. A link dragged from a page pages nothing, and
  a folder has no drop on a Space's icon; Arc's weren't tried. A pinned tab
  dropped on the page of another Space follows the copy rule. Over the middle
  of its own page a tab keeps the card, LIKELY as Arc's. The part of the page
  a floating sidebar covers takes no drop, LIKELY as Arc's; it wasn't tried.

A permission prompt shows once its pane is the focused one, as Arc's waits for
that. Arc's then closes by itself, unanswered; Ody's stays until it is answered.
