# MailCal

A small native macOS app that gives webmail and its calendar their own window, with
separate sign-ins per account. Links to anything else open in Chrome.

It is a thin shell around the system's WebKit: a few Swift files, no bundled browser
engine, and two programs that together take under 1.5 MB. It supports Gmail with Google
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
  taken from the page's own list of chats. Messenger can count a new message while the page left
  open behind the scenes stops updating, so when the count rises while you aren't
  looking, and after the Mac wakes, MailCal reloads it for you, unless you have
  something typed in its message box.
- **A page that has fallen behind loads again.** If the unread feed counts more than an open
  Gmail page shows, and after the Mac wakes, MailCal reloads the page: at once if you can't
  see it, otherwise when you next click it or come back to the window. It leaves alone a page
  with something typed in it, and a message you are reading.
- **Links open in Chrome.** A link you click that leads outside the mail and calendar
  sites opens in Chrome, in the Chrome profile you matched to that MailCal profile. If
  Chrome isn't installed, your default browser is used. Redirects, such as a company
  single sign-on page, stay inside the app.
- **Notifications.** Web notifications from the mail and calendar pages are forwarded
  to native macOS notifications. Turn off **MailCal → Play Notification Sound** to
  keep the banners but lose the sound. **Profiles → Show Notifications From** turns them
  on or off for each profile's Mail, Calendar, Messages and Messenger separately, as does
  right-clicking an entry in the sidebar. Unread counts carry on either way.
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

The pages are what cost memory, not the app: Gmail takes around 550 MB. Every page is the
site's normal desktop version. **MailCal → Memory Use** chooses what happens to them.

| | Window open | Window closed |
|---|---|---|
| **Keep Every Page Ready** | Loads your views ahead, one at a time, while over 40% of memory is free, and keeps them until macOS runs short | The same |
| **Keep Recent Pages Ready** | The selected view and two recent ones | Closed after 15 minutes |
| **Shrink When the Window Closes** (default) | The selected view, others for a minute | After 30 seconds, about 14 MB |
| **Quit When the Window Closes, Still Check Mail** | The same | After 30 seconds, nothing runs |

- **Shrinking.** MailCal replaces itself with MailCalIdle, a small program without WebKit. It
  keeps the Dock icon, badge and notifications, and turns back into MailCal when you click the
  icon, a notification or an email link. Minimising or hiding the window doesn't shrink it.
- **Quitting.** macOS starts a brief check each minute through a login item, which MailCal adds
  when you pick this and removes when you pick something else. There is no Dock badge, and the
  icon stays only if you keep it in the Dock.
- **Unsaved work.** MailCal skips loading pages and checks for common draft fields and playing
  media before closing a page, and never shrinks while such a page is open. Custom editors,
  uploads and cross-origin frames can hide unsaved work. Save important changes before
  switching. Under memory pressure even recent background views may close.
- **Background checking doesn't keep pages loaded.** Once a minute MailCal asks Gmail's small
  unread feed about each Gmail profile you have opened. When the full page is open too, this
  corrects its count if Gmail is slow to notice mail read or received elsewhere. After temporary failures the
  retry delay doubles from two minutes up to 15 minutes per account. Hostinger mail, Messages
  and Messenger have no such feed, so each is opened out of sight every five minutes, or every
  15 when nobody has touched the Mac for five, and not behind a locked screen. They go one at a
  time, to read its unread count, then closed: after about 45 seconds, or once the
  count settles when shrinking is on. Memory use rises by a few hundred megabytes while that happens.
  A new message there can show several minutes late, longer with many accounts, announced by
  its count only.

Turn off **Profiles → Check All Profiles in Background** to stop background checking
altogether. Only profiles you have opened yourself are ever checked.

## Opening things quickly

- **Pictures.** A view that has to load again shows a picture of how it last looked until its
  list is really on screen. The picture can be up to three days old and ignores clicks. Turn it
  off with **MailCal → Show Last View While Loading**, which also deletes the pictures. A picture taken before the newest unread
  mail or chat arrived is not shown.
- **Resting the pointer** on a sidebar button starts loading that view. If you don't open it
  within eight seconds it is thrown away.
- **Dock menu.** Right-click the Dock icon for the latest unread mail and chats, without loading
  anything.
- **One message.** Opening a message from the Dock menu or a mail notification shows just that
  message first, then the full Gmail takes its place with the message open.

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
- **MailCal reads its own cookie file.** To ask for the unread feed without starting WebKit,
  it reads the cookies WebKit saved for that profile and sends them only to
  `https://mail.google.com`, refusing redirects. They are not copied anywhere. Turning off
  background checking stops this.
- **macOS's notification permission is for the whole app.** Choosing between profiles is done in MailCal.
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
preferences (`local.mailcal`), and sign-in data is in WebKit's per-profile stores.
`~/Library/Application Support/MailCal` holds:

- `avatars`: account photos.
- `frames`: the last picture of each view. **These show your mail, calendar and chats.** Only
  your user account can read them, and they are left out of backups.
- `unread.json`: senders and subjects of up to six unread messages per profile, for the Dock
  menu. Only your user account can read it.

Pictures and unread entries are deleted when you remove a profile. A profile's entries also go
when Gmail signs out, and its pictures when a view turns out to be showing a sign-in page.

## Verification

Run `./verification/run.sh` to build in a temporary folder and test the view
lifecycle, sidebar clicks, unread badges and feed retries with local fixtures. See the
[verification scorecard](verification/README.md) for targets and limitations, and the
[badge plan](verification/BADGES.md) for where each unread count comes from.

## Licence

MIT. See [LICENSE](LICENSE).
