# Unreferenced modules — deliberately deferred, tracked, not deleted

**Status (2026-08-09): both implementations remain in place.** The recommendation below
(delete the four unreferenced modules) still stands, but the decision has been made to defer
acting on it rather than delete ~1,600 lines automatically. This is not an oversight — it is
enforced: `scripts/check_orphan_modules.py` hardcodes the four module names and their line
counts at the time of this decision (`KNOWN_ORPHANS`), runs as a **blocking** CI job on every
pull request, and fails if either a *new* orphan appears or one of these four changes size.
Silence from that check means the repository still matches exactly what is described here —
not that nobody looked.

`modules/` currently contains **two competing implementations** of the same three-tier
architecture. One is wired up; the other is referenced by nothing.

| Module | Lines | Referenced by |
|---|---|---|
| `modules/three-tier` | ~460 | `environments/dev`, `environments/prod` |
| `modules/tier-security-groups` | 234 | **nothing** |
| `modules/web-tier` | 651 | **nothing** |
| `modules/data-tier` | 466 | **nothing** |
| `modules/app-storage` | 244 | **nothing** |

Verified by grepping every `.tf` file in the repository for `../tier-security-groups`,
`../web-tier`, `../data-tier` and `../app-storage`. No match.

## Why this matters more than it looks

`terraform plan` will not complain. Unreferenced modules are simply never evaluated, so
nothing in the normal workflow surfaces this. But:

- **A reviewer cannot tell which one is real.** Someone fixing a security group rule has a
  50% chance of editing the copy that is never deployed, and their change will appear to
  have no effect for reasons nobody can explain.
- **It reads badly.** A hiring manager opening this repository sees two implementations of
  the same thing and has to wonder which represents the author's actual judgement.
- **The unused copy is not covered by anything.** CI validates directories listed in the
  workflow; these are not in that list, so they are not even syntax-checked. They will rot.

## Options

**A — delete the unreferenced modules.** The composition in `modules/three-tier` calls the
library modules from `terraform-modules-library` directly, which is the pattern the rest of
the portfolio uses and the one the README documents. Simplest, and consistent.

**B — switch to the decomposed layout** and delete `modules/three-tier`. This adds a local
wrapper layer per tier. That layer earns its place when a tier has enough internal
complexity to be worth naming, or when several stacks in the same repository reuse it —
neither applies here today, since each wrapper is used exactly once.

**C — keep both.** Not viable. Two implementations of one architecture in one repository is
the defect, not the layout.

## Recommendation

**Option A.** The wrappers add a layer without adding reuse: each would be instantiated
once, by one caller, so the indirection costs a hop of indirection and buys nothing. The
library modules already provide the reuse boundary, and `modules/three-tier` reads as an
architecture document — which is the property worth protecting.

This has **not been actioned automatically** because deleting ~1,600 lines is destructive
and the decomposition may have been deliberate. `scripts/check_orphan_modules.py` detects
the condition and is wired into CI (`.github/workflows/terraform.yml`, job `orphan-check`)
as a **blocking** check — not against the existence of these four modules, which is the
recorded decision, but against anything changing without the decision being revisited:

- a fifth orphaned module appearing is a hard failure
- any of these four modules changing line count is a hard failure — someone edited code
  that is never deployed, and that should never happen quietly
- one of these four modules becoming referenced (i.e. this decision finally being actioned)
  is reported as a pass with a reminder to update this file and `KNOWN_ORPHANS`

Re-review before this repository is presented as current, active work.
