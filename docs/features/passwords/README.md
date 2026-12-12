# Saved passwords

Ody implementation notes. The [UI architecture](../../architecture/ui/README.md)
describes the broader intended responsibilities.

After a sign-in Ody asks whether to keep the password, in Arc's sheet on the
page's window: **Save password for ‹host›?** with Save, No and Never on this
site. The host is the page's, as it is when the sheet comes up. A page with no
host gets **Save this password?**.

- **Save** stores the credential in the profile's password store, encrypted
  with the key in the [`Ody Safe Storage`](https://github.com/odybrowser/ody/blob/main/CONTRIBUTING.md) keychain
  item. The next visit fills the form, and Chromium's own popup under the field
  offers the site's other accounts.
- **No**, or Escape, closes the sheet. Chromium counts the dismissal for the
  site and user name.
- **Never on this site** puts the site on the password manager's never-saved
  list, and Ody stops asking there. Remove it on the password manager page.
- **A changed password** for a saved user name gets the same sheet with Save
  and No only, as Arc's. Save replaces the stored password.

The engine's side is Chromium's own password manager. Chrome would show its
bubble under a toolbar button, which Ody doesn't have, so
[patch 0038](https://github.com/odybrowser/ody/blob/main/chromium/patches/README.md) lets Core take the request
where ArcCore does and pass it to the app. The three buttons are the three
clicks of Chrome's bubble. Chrome's saved confirmation, key icon and manage
bubble are dropped, as in Arc.

The sheet belongs to the window. It stays up if its tab closes, as Arc's does,
and its buttons then only close it. If the window closes with the sheet up,
the offer is cancelled, as No would. That is Ody's own: Arc's behaviour
there wasn't checked.

Differences from Arc:

- A sign-in that finishes in a tab that is not the selected one gets its sheet
  when the tab is selected again. That is Chromium's queue for a tab in the
  background. Arc shows the sheet at once, over the other tab.
- The icon tile's colour in light appearance is Ody's own. Arc's sheet was
  captured in dark only.

The switch for offering to save and the list of saved passwords are on the
password manager page, which the command bar and Settings open.
