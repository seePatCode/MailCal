# MailCal verification loop

For performance or lifecycle work, follow [the scorecard](verification/README.md).
Use these roles as successive passes. A single coding agent can run the loop.

1. **Planner** inspects the dirty diff and identifies one user-visible outcome,
   baseline, proposed target and regression risk. Preserve unrelated local edits.
2. **Test author** adds a deterministic failing case to `verification/Views.swift`.
   Exercise the production path with a synthetic page, small fake clock or local
   response. Record expected and observed results before editing the app.
3. **Implementer** makes the smallest change that addresses the failure.
   Leave the acceptance thresholds intact. Keep profile data and fixtures separate.
4. **Verifier** runs `./verification/run.sh`. Read the first failure, reduce it
   to a case and return to step 2 or 3. Treat timeouts and missing tools as failures.
   A later successful trial cannot erase a failed trial in the same run.
5. **Reviewer** inspects the diff for unintended account access, lost work,
   late callbacks, stale badges and excess wakeups. Try to falsify the result
   with a different case. Add a regression for each discovered defect, repeat
   the loop, then record the evidence and any remaining uncertainty.

Stop when every chosen gate passes in the same run and review finds no open
regression. After two identical failures without new evidence, change the
diagnostic approach. If blocked, report the failing case and evidence needed.
Never weaken a gate to get a pass. Do not infer RAM, battery or latency
improvements from object counts. Use the temporary build in the runner for
validation because build.sh deletes and recreates the app in its own directory.

## Tests must never touch the real settings

A program sitting next to a copy of `Info.plist` counts as MailCal, so it reads and
writes your real profiles. The runner once did this and a test replaced the profile
list. Test programs now live in a folder without that file and refuse to start
otherwise. Keep both protections, and do the same in any script of your own.

## Sidebar clicks: this has broken twice

Messages and Messenger are sidebar entries of their own but belong to a profile,
so "same profile" does not mean "same view". First, Messages → the same profile's
picture stayed on Messages. Later, Mail → the same profile's Messages did nothing
unless the press landed exactly on the picture: its badge, name and card were dead.

- Every sidebar route goes through `open(_:_:)`, which sets the profile **and** the
  view. Never skip a switch because the profile is unchanged.
- Whatever lights up under the pointer must open its entry. `pressRail` handles all
  presses that miss a button, so anything drawn over an entry must let them through.
  That includes the first press while another app is in front, and presses while the
  selection card is still sliding (decoration returns nil from `hitTest`).
- After any change to the sidebar's layout, looks or badges, the `presses` cases in
  `verification/BadgeCases.swift` must pass. They send real mouse events to every part
  of every entry from every other one. Accessibility presses and `performClick` skip
  the mouse path and will not catch this.
