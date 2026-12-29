# Badge test and audit plan

The rule: every badge equals the unread number its own page shows, and the Dock equals the
sum of the sidebar badges. Mail follows a change within about a minute. Chats and Hostinger
follow at once while open, otherwise at the next check (5 minutes in use, 15 when away,
none while the screen is locked).

## Where each number comes from

| Badge | Source of truth | Also used |
|---|---|---|
| Gmail | Inbox link, title | The feed, each minute: alone when closed, and to correct an open page that lags |
| Hostinger | `inbox-unread-count` beside Inbox | "(n) Inbox - …" title until that is read |
| Messenger | "Chats · n unread" link | "(n)" title until that is read |
| Messages | Conversations marked unread | Nothing |

## Automatic checks: `./verification/run.sh` (BadgeCases.swift, three trials)

1. Counter wins over a title that disagrees; goes to zero when read.
2. Other Hostinger folders and message subjects never change the badge.
3. Signing out clears it; a half-loaded hidden page does not.
4. Feed corrects a lagging Gmail page, also one opened out of date; a repeated old number does
   not undo that; a feed that never agreed with the page is ignored.
5. Inboxes with and without category tabs use the feed that counts the same mail.
6. A check that read nothing keeps the count and is repeated once after a minute.
7. Sidebar, Dock and closed-window totals agree, with hidden profiles and switched-off chats.
8. With checking off, no count is kept for a page that isn't open.

## Live audit: `./verification/badges.sh`

Quit MailCal first. It opens every signed-in view out of sight and prints what the page shows
beside what MailCal reads. Numbers only; nothing is clicked. Run it when a site changes its
design, which is the likeliest way for a badge to break. Then, by hand: mark one message
unread elsewhere, watch the Dock with the window open and closed, and mark it read again.

## Findings, 28 December 2026

| Found | Before | Now |
|---|---|---|
| Messenger with two unread chats | 1 (its title leaves some out) | 2 |
| Hostinger with 1 unread, in Spam / Sent | 5 / 0 | 1 / 1 |
| Gmail open, message read elsewhere | Unchanged after more than a minute | 36 and 54 s |
| Messenger or Hostinger signed out | Old count could stay | 0 |
| Three unread views after a launch | One a minute | All within 38 s |
| Hidden Gmail check still loading | Could show 0 | Keeps the last count |
| Checking turned off | Old counts stayed | Cleared |
| Closed window, message changed elsewhere | Not measured | 37 and 65 s |
