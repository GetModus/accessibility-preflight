---
name: apple-accessibility-preflight
description: Preflight accessibility scanner workflow for Apple-native apps. Use when reviewing iOS or macOS SwiftUI, UIKit, or AppKit projects for VoiceOver, Voice Control, Dynamic Type, keyboard navigation, contrast, reduced motion, reduced transparency, or release-blocking accessibility issues. Treat iOS simulator verification as the primary path unless the user is clearly working on a macOS app.
---

# Apple Accessibility Preflight

Run the shared CLI, triage findings, and rerun until blockers are cleared.

## Workflow

1. Run `accessibility-preflight preflight .`
2. Triage findings in severity order: `CRITICAL`, then `WARN`, then `INFO`
3. If actionables remain, review the generated remediation bundle under `.accessibility-preflight/remediation/<project-slug>/`
4. Apply a generated patch only on a dedicated review branch after approval:
   `accessibility-preflight apply-artifact --artifact <artifact-dir> --branch codex/accessibility-review`
5. Make any remaining targeted fixes that the artifact could not synthesize
6. Rerun the preflight after each meaningful fix set
7. Call out any assisted-verification items explicitly after the final rerun

## Safety Rule

- Treat the CLI as proposal-first, not auto-remediating.
- Do not present generated patch drafts as already merged changes.
- If semantic integration is missing, review the standalone artifact under `.accessibility-preflight/semantic-integration/<app-slug>/` instead of editing app code silently.
- Be explicit that review and merge happen after human approval.

## iOS First

- Default to the iOS simulator audit path when the project is an iOS app.
- Highlight the strongest proven iOS checks first: clean-install launch, relaunch, and Dynamic Type accessibility-size launch.
- Call out screenshot/OCR heuristic findings separately from proven runtime findings: duplicated visible command names, likely truncation, and crowded text regions are useful signals, not hard proof.
- Do not overstate Dynamic Type coverage: if the simulator cannot automate content-size changes, say so plainly and keep the follow-up manual.
- Treat macOS as a second lane with deeper platform-specific inspection, not as the default product framing.

## What To Emphasize

- The CLI is the source of truth, so do not duplicate scanner logic in the skill.
- Treat `CRITICAL` findings as blockers.
- Treat `WARN` findings as high-priority follow-up work.
- Treat `INFO` findings as improvements that should still be reported clearly.
- If a rerun still leaves assisted-verification items, name them directly in the summary instead of folding them into "passed".

## Helpful Rerun Loop

```bash
accessibility-preflight preflight .
```

Fix, rerun, and keep the report honest about what was proven automatically versus what still needs human verification.
