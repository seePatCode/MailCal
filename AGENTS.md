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
