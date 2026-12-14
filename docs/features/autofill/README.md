# Saved cards and addresses

Ody implementation notes. The [UI architecture](../../architecture/ui/README.md)
describes the broader intended responsibilities.

After a form is sent with a payment card or a postal address in it, Ody asks
whether to keep it, in Arc's sheets on the page's window:

| | Card | Address |
| --- | --- | --- |
| Title | **Save this card?** | **Save Address?** |
| Text | That way, it can be auto-filled next time | Saved addresses will appear in auto-fill next time you order something. |
| Buttons | Not Now, Save | No Thanks, Save |

- **Save** stores the card or the address in the profile, and Chromium's own
  popup under a field offers it on the next form. The card's number is
  encrypted with the key in the
  [`Ody Safe Storage`](https://github.com/odybrowser/ody/blob/main/CONTRIBUTING.md) keychain item.
- **Not Now**, **No Thanks**, or Escape, closes the sheet. Chromium counts the
  refusal and stops offering after a few.

The sheets name no site and show nothing of the card or the address, as Arc's:
the engine's request carries only the two answers.

The engine's side is Chromium's own autofill. Chrome would show its bubbles
under a toolbar button, which Ody doesn't have, so Core has its own handler
for Chrome's autofill bubbles, as ArcCore does. Save card and save address
become requests to the app, and the two buttons are the clicks of Chrome's
bubbles. Every other autofill bubble is dropped, as in Arc. Two patches let
Core take part where ArcCore does:
[patch 0039](https://github.com/odybrowser/ody/blob/main/chromium/patches/README.md) for the step after an
address answer, which in Chrome goes on to an iOS promo, and patch 0040 for
the way Chrome's address code finds the page's window.

The sheet belongs to the window. It stays up if its tab closes, and its
buttons then only close it. If the window closes with the sheet up, the offer
is refused, as Not Now would. That is Ody's own: Arc's behaviour there wasn't
checked.

As in Arc, there is no sheet for a changed address. When a form holds a
variant of a saved address, Chrome would offer to update it, and that offer
is dropped. Chromium then counts a bubble as open in that tab, so further
address forms sent from the tab are not offered until the tab has been
switched away from once, or closed.

Differences from Arc:

- An address form sent from a tab that is not the selected one gets its sheet
  when the tab is selected again. That is Chromium's queue for a tab in the
  background. Arc shows the sheet at once, over the other tab.
- A card form sent from a tab that is not the selected one gets no sheet.
  Chromium offers a card only while its page is visible. Arc's behaviour
  there wasn't checked.
- Save does nothing on a card offer that another answer has already ended.
  Chromium treats that click as an error, and ArcCore doesn't check.
- The icon tile's colour in light appearance is Ody's own. Arc's sheets were
  captured in dark only.

The switches for offering to save, and the lists of saved cards and
addresses, are on Chromium's settings pages, which the command bar and
Settings open.
