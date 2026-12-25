---
paths:
  - "design/**"
  - "lib/src/view/**/*.dart"
  - "lib/src/widgets/**/*.dart"
---

# Keeping the design doc's status up to date

`design/knightly-minimal-mono.html` marks each section's status in its heading:
`<h2 class="doc">Title<span class="ddir">Clickable prototype · not built</span></h2>`. These tags
drifted: an audit on 2026-12-25 found most "not built" sections built or mostly built. Keep them
true as part of building a screen, in the same change.

## When a screen from the design is finished (or a build stops part way)

1. **Update the section's tag** in its `<span class="ddir">`, keeping the kind ("Clickable
   prototype" / "Design direction") and replacing the status with one of:
   - `built`: everything in the section works in the app;
   - `mostly built`: the main flow works, smaller pieces are missing;
   - `partly built`: some screens work, whole parts are missing;
   - `not built`: nothing yet (an older, different version doesn't count).
2. **Add or refresh the section's "As built" note**, the existing callout style:
   `<div class="callout"><b>As built.</b> …</div>`, at the end of the section. Say what shipped,
   what's left (a list, for mostly or partly built), and where the app differs from the design
   (another flow, wording, an addition). Remove items once they're built.
3. **A rework that shipped**: when the app follows a newer section (e.g. "Weekly review,
   reworked"), mark the older section's screens as replaced, not as the current build.
4. **Say it in the report** to the user: which section's tag changed, from what to what.

Don't mark a section `built` when a part is missing: `mostly built` plus the list is the honest tag.
Only touch the sections the change built; don't re-tag others without checking their code.
