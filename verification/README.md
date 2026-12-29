# MailCal performance scorecard

Run `./verification/run.sh` from a macOS desktop with the Xcode command line tools.
The [agent loop](../AGENTS.md) controls diagnosis and repair. The shell script
grades the current change and exits nonzero on failure. It runs no external AI
service. It builds an isolated copy, checks the signature and plist, compiles
the app with a test entry point and runs three fresh processes. Fixtures use
WebKit HTML strings, synthetic profiles and simulated feed responses.

## Acceptance criteria

The starting point was local main at 495d419 with local Messenger changes. The release checks also run against the synchronized upstream code without those local edits.
Each target is a tradeoff chosen for the fixture, not a universal optimum.

| Outcome | Starting behavior | Required result |
|---|---|---|
| Ten clean pages, nine inactive for 91–99 seconds | 10 retained | Selected and two most recent retained |
| Pressure handler | No pressure response | Only selected clean page remains, even after switching during inspection |
| Expired editors | Both initial draft fixtures lost | Preserve rich text, textarea, edited input, changed select and a same-origin frame draft |
| Hidden window | Timed closure | Reopening cancels pending closure, a still-hidden clean selection expires |
| One account offline for a simulated hour | 60 scheduled attempts at one-minute intervals | 7 attempts with immediate failures, delays capped at 15 minutes, last count preserved |
| Healthy feed after failure | Regular polling | Reset delay on success, retain unsupported-feed fallback and sign-out handling |
| Stable Gmail inbox link | 30 document searches in 30 ticks | 1 search, same sequence of 3, 1234, 6 and 0 including sidebar replacement |
| Gmail history state | Internal navigation input kept clean inboxes alive | Expire the clean inbox and preserve all six editor and lookalike cases |
| Equal feed totals | Rebuilt the sidebar every time | Process new feed entries, redraw only when the count changes |
| Opening a profile | Generic spinner and loading bar | Show the selected profile until reveal, respect Reduce Motion, stop on error, and skip the loader on warm switches |
| Low memory mode | Not present | Keep only the selection, drafts and views left in the last minute; Gmail is always the full page |
| Closed window in that mode | WebKit stayed loaded | Ready to shrink after 30 seconds with no page left; never with a draft, an open window or in Standard mode |
| Idle checks | Each feed used a WebKit page | Announce new mail once, keep counts through outages, schedule fallbacks; damaged cookie files never crash and cookies match only Google over HTTPS |
| Last picture of a view | Loading ring until the page draws | Shown at once at the same size only; removed when the list is on screen, on failure, on sign-in pages and with its profile; private file |
| Resting on a button | Loads on click | Loads once, for opened profiles only, never when memory is short; dropped after 8 seconds unopened |
| Dock menu | None | Up to five entries per profile, hidden profiles left out, each opening its own message |
| Every page ready | Closed by age | Kept at any age, closed under memory pressure |
| Chat checks | Every 5 minutes | Every 5 minutes in use, 15 when away, none while locked |
| Badges | Titles and a lagging page could give wrong counts | Every case in the [badge plan](BADGES.md) matches, in all three trials |
| Look | Badges covered photos, icons and errors were plain | Badges cut clear of pictures; long names set narrower; pointer lights one entry; a badge moves only when its count rises, and nothing under Reduce Motion; a short sidebar fades; errors say what to do |
| Sidebar clicks | Only the picture of a chat opened it | A real press on the picture, count, name or edge of any entry opens it from every other entry, at once, with another app in front |
| Build | Local optimized binary compiled | Clean temporary build, valid ad hoc signature, warnings treated as errors in test build, all three trials pass |

## Iterations and evidence

- The original lifecycle failed the clean-page budget and discarded the first two draft fixtures. Added recency, pressure and editor checks. Exercised reselection and reopening during asynchronous inspection.
- Added per-profile retry delays and tested simulated outages, recovery and duplicate timeout callbacks. Timing uses a virtual clock. A real timer can fire later.
- The initial Gmail fixture reported 30 searches and correct counts. Caching a connected link reduced the searches to one. Replacing the node still updated the count.
- Review found asynchronous closure could skip the initial Gmail feed snapshot for one tick. The close callback now runs the same eligibility checks as the timer.

## Measured on one Mac, 28 December 2026

Physical footprint of one signed-in inbox's page process, and of the whole app. One account,
one machine and few samples, so treat these as a guide rather than a gate.

| | Kept running | Shrinking |
|---|---|---|
| Gmail page | 551–622 MB | the same while open |
| Calendar page | 336 MB | the same while open |
| Window closed, five minutes: median / mean / peak | 71 / 127 / 621 MB (old build) | 12.6–14.5 / 41 / 462 MB |

The old build's closed-window figure starts after its pages have expired, using a copy that
expired them after 30 seconds. The real one holds them for 15 minutes first.

Time from clicking until something usable, same Mac and accounts, all views signed in. "Before"
is commit ced68ca (two runs), "after" is later builds on this branch (one to six runs each). The page itself loads no faster; its last picture stands in for it.

| | Before | After: picture | After: page usable |
|---|---|---|---|
| Open MailCal on Gmail | 1.45–1.64 s | 0.33–0.54 s | 1.5–2.1 s |
| Gmail not loaded | 1.24 s | 0.06–0.08 s | 1.0–1.7 s |
| Calendar not loaded | 0.74–0.88 s | 0.03–0.07 s | 0.45–0.86 s |
| Messenger not loaded | 2.3–2.6 s | 0.06 s | 2.9–3.3 s |
| Any view already loaded | 0.01–0.03 s | not needed | 0.01–0.04 s |
| One message, Gmail not loaded | not possible | 0.54–0.58 s (the message) | 2.7–3.9 s |

"Keep Every Page Ready" loaded seven views and settled near 3.8 GB with 70% of memory still
free. "Quit When the Window Closes" left no process 40 seconds after closing.

Tried and dropped: drawing hidden pages at normal instead of Retina resolution. macOS already
returned about 320 MB when the window was hidden; this added about 30 MB. Google's tablet page (138–223 MB) and phone page (58–78 MB) save the most
memory of anything, but are much less usable than the full page. Lockdown Mode saved about
210 MB on full Gmail but turns off web fonts, left Messages blank and Messenger unfinished.
Blocking Gmail's side-panel hosts and turning off single JIT tiers saved nothing measurable.

## Measuring the running app

On macOS, run `python3 verification/measure.py 120` while exactly one MailCal
instance is running. The optional argument is the number of seconds. The
sampler reads one snapshot per second and prints aggregate results. It does
not read browser data, change the app or write logs.

- Physical footprint includes MailCal and its WebKit helpers. A cached process
  may outlive its tab. Use a settled sample after a cleanup.
- CPU is average processor time per wall second. One busy core is 100%.
- The energy counter reports average attributed power over the interval.
  Screen, radio, other apps and battery condition affect actual battery life.
  Use the same power source, window visibility and background settings in a
  comparison. Interrupt wakeups help track background activity.

This developer tool uses the private [XNU resource coalition](https://github.com/apple-oss-distributions/xnu/blob/main/doc/observability/coalitions.md)
interface. Counter layouts can change across macOS releases. The sampler
checks for the expected layout and stops on missing or incompatible data.
The app has no dependency on this tool.

## Field comparison

The tests invoke the pressure handler directly and count entries in the live tab
dictionary. They do not measure WebKit process reclamation, system pressure
delivery, network traffic or signed-in providers. For a field comparison, use
the same test accounts, Mac, power state and ten-view sequence on both builds.
Record aggregate memory of MailCal and its WebKit processes after two and
sixteen minutes, idle CPU, and time to first usable content on each return.
Run three times and compare medians. Check notification delay and draft survival
before tightening the budget. Avoid logging subjects, account IDs or cookies.

For a faster diagnostic, advance only the background tabs' last-active times
in a temporary build, run the production cleanup, and let WebKit settle before
sampling. Label these results as accelerated. Keep new page loads separate from
switches to pages already in memory. Measure the time to an interactive control,
since navigation completion alone can precede inbox rendering.

## Research behind the loop

[OpenAI’s evaluation guide](https://developers.openai.com/api/docs/guides/evaluation-best-practices)
informed the explicit targets and regression cases.
[Anthropic’s agent evaluation guidance](https://www.anthropic.com/research/demystifying-evals-for-ai-agents)
informed outcome checks and repeated trials.
[OpenAI’s harness engineering report](https://openai.com/index/harness-engineering/)
informed the diagnostic, repair and review passes.
