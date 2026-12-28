# MailCal

A small native macOS app that gives webmail and its calendar their own window, with
separate sign-ins per account. Links to anything else open in Chrome.

It is a thin shell around the system's WebKit: a few Swift files, no bundled browser
engine, and two programs of under a megabyte each. It supports Gmail with Google
Calendar, and Hostinger mail with Hostinger calendar.

![MailCal showing a Gmail inbox, with profiles, Messages and Messenger in the sidebar](screenshot.png)

MailCal is a personal project. It is not affiliated with or endorsed by Google or
Hostinger.

## Features

- **Profiles.** Each profile has its own isolated cookies and sign-in, so several
  accounts stay signed in side by side.
- **Sidebar.** Every profile shows its account photo, an unread count, and buttons for
  Mail and Calendar. Turn off **Show Unread Count** for an inbox you'd rather not be
  counted, from the **Profiles** menu or by right-clicking the profile; it then adds
  nothing to the sidebar, the menu or the Dock badge.
- **Text messages, if you want them.** Turn on **Profiles → Show Messages** for a
  Google profile and the sidebar gains a Messages entry for Google Messages
  (`messages.google.com`), with its own unread count, which you pair with your
  Android phone. It is checked every few minutes while closed (see Memory).
- **Facebook Messenger, likewise.** **Profiles → Show Messenger** adds an entry for
  `messenger.com`, signed in separately inside that profile, with the unread count
  taken from the page's title. Messenger can count a new message while the page left
  open behind the scenes stops updating, so when the count rises while you aren't
  looking, and after the Mac wakes, MailCal reloads it for you, unless you have
  something typed in its message box.
- **Links open in Chrome.** A link you click that leads outside the mail and calendar
  sites opens in Chrome, in the Chrome profile you matched to that MailCal profile. If
  Chrome isn't installed, your default browser is used. Redirects, such as a company
  single sign-on page, stay inside the app.
- **Notifications.** Web notifications from the mail and calendar pages are forwarded
  to native macOS notifications. Turn off **MailCal → Play Notification Sound** to
  keep the banners but lose the sound.
- **Default mail app.** MailCal can register for `mailto:` links. For a Gmail profile
  it opens a filled-in compose window; for a Hostinger profile it only brings the
  mailbox forward, because Hostinger has no address that starts a message.
- **Downloads ask first.** Every download shows a save panel naming where it came
  from, and replaces an existing file only if you agreed to and only once it has
  finished. Only the view you are looking at can offer one.
- **The usual comforts.** Zoom, find on page, back and forward, a loading bar, and
  light and dark mode.

## Build

You need macOS 14 or later and the Xcode command line tools.

```sh
./build.sh
open MailCal.app
```

`icon/make-icon.sh` rebuilds the app icon from `icon/icon-source.png`.

## Using it

On first launch MailCal reads the names of your Chrome profiles from Chrome's
`Local State` file and creates a matching profile for each, so links land in the right
one. Nothing is loaded for a profile until you open it. Add, rename, remove and
switch profiles from the **Profiles** menu, which is also where you choose Gmail or
Hostinger for the selected profile. Right-clicking a profile in the sidebar renames or
removes that one without opening it, and dragging a profile up or down reorders them.

For notifications, allow them when macOS asks, then turn on desktop notifications in
the mail site's own settings.

## Memory

The pages are what cost memory, not the app: Gmail's full page takes around 550 MB.
**MailCal → Memory Use** chooses how hard to work at that. A change applies to pages
opened from then on.

| | Gmail | Calendar | Views kept ready | Window closed |
|---|---|---|---|---|
| **Standard** | Full page | Full page | The selected one and two recent | Pages close after 15 minutes |
| **Low** (default) | Google's tablet page | Full page | The selected one, others for a minute | Shrinks after 30 seconds |
| **Lowest** | Google's phone page, in a narrow column | Full page, icons shown as words | The selected one only | Shrinks after 30 seconds |

- **Shrinking.** In Low and Lowest, 30 seconds after you close the window MailCal replaces
  itself with MailCalIdle, a small program without WebKit. It keeps the Dock icon, badge and
  notifications, and turns back into MailCal when you click the icon, a notification or an
  email link. Your page loads afresh then. Minimising or hiding the window doesn't shrink it.
- **Tablet and phone Gmail are simpler.** They lack some of the full page's features, and the
  tablet page opens the top message by itself, which may mark it read. Their mail is counted
  and announced by the once-a-minute check. An email link still opens the full page. Google
  could withdraw either page; choose Standard if they stop working.
- **Unsaved work.** MailCal skips loading pages and checks for common draft fields and playing
  media before closing a page, and never shrinks while such a page is open. Custom editors,
  uploads and cross-origin frames can hide unsaved work. Save important changes before
  switching. Under memory pressure even recent background views may close.
- **Background checking doesn't keep pages loaded.** Once a minute MailCal asks Gmail's small
  unread feed about each Gmail profile that has no full page open. After temporary failures the
  retry delay doubles from two minutes up to 15 minutes per account. Hostinger mail, Messages
  and Messenger have no such feed, so each is opened out of sight every five minutes, one at a
  time, to read its unread count, then closed: after about 45 seconds in Standard, or once the
  count settles in the others. Memory use rises by a few hundred megabytes while that happens.
  A new message there can show several minutes late, longer with many accounts, announced by
  its count only.

Turn off **Profiles → Check All Profiles in Background** to stop background checking
altogether. Only profiles you have opened yourself are ever checked.

## Things to know before you rely on it

- **Sign-in is password plus 2-step verification, not passkeys.** Passkeys do not work
  in an embedded web view, so on Google's sign-in page MailCal reports them as
  unavailable and the page falls back to a password. That is a weaker sign-in than a
  passkey.
- **It identifies itself as Safari.** Google discourages signing in from embedded web
  views. This may stop working without notice.
- **It is not sandboxed, and the build is ad-hoc signed and not notarised.** Build it
  yourself from source you have read.
- **It injects a script into every page and frame it loads.** On Google's sign-in page
  the script hides passkey support. On Google pages it dismisses the "Choose Chrome"
  prompt by pressing its "Don't switch" button. On the mail and calendar pages it forwards notifications and reports the
  account photo's address. Only the mail and calendar pages themselves can send
  messages to the app.
- **Account photos are fetched by the app.** A Google photo is requested only from
  Google's photo hosts, with that profile's cookies for that host; a Hostinger photo
  is requested from Gravatar with no cookies. Redirects are refused.
- **A page can leave the mail site inside the app.** Redirects are followed so company
  sign-in pages work, which means a view can end up on another site. When it does, the
  window title shows that site's name. Check it before typing a password.
- **Use one Google account per profile.** Background checking asks about the first
  signed-in Google account in a profile, so adding a second account inside one profile
  gives the wrong unread count. Make a separate profile instead.
- **In Low and Lowest, MailCal reads its own cookie file.** To ask for the unread feed without
  starting WebKit, it reads the cookies WebKit saved for that profile and sends them only to
  `https://mail.google.com`, refusing redirects. They are not copied anywhere. In Standard,
  WebKit sends them itself.
- **It names itself as an iPad or iPhone to Gmail** in Low and Lowest, which is how Google
  chooses the lighter page. Sign-in pages see the usual name.
- **Notification permission is for the whole app**, not per profile.
- **Starting an email from a link reloads Gmail**, so an unsaved change in that inbox
  view is lost.
- **If Gmail's unread feed isn't available for an account**, MailCal falls back to
  opening that inbox briefly every few minutes instead.
- **Some features read the page's English wording and current layout**: the unread
  count, the account photo, and the prompt dismissal. They can break when the sites
  change.

## Where your data lives

MailCal has no server and no analytics. Beyond what the mail and calendar pages do
themselves, the app makes two kinds of request of its own: the account photo, and the
Gmail unread feed described above.

Profiles, settings, unread counts and the IDs of mail already announced are in the app's
preferences (`local.mailcal`), sign-in data is
in WebKit's per-profile stores, and cached account photos are in
`~/Library/Application Support/MailCal/avatars`.

## Verification

Run `./verification/run.sh` to build in a temporary folder and test the view
lifecycle, Gmail counters and feed retries with local fixtures. See the
[verification scorecard](verification/README.md) for targets and limitations.

## Licence

MIT. See [LICENSE](LICENSE).
