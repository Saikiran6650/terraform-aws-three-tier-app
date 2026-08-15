#!/usr/bin/env python3
"""Detect Terraform modules that nothing references.

`terraform plan` never evaluates an unreferenced module, so it never complains about one.
The result is dead code that is not syntax-checked, not scanned, not covered by policy, and
indistinguishable to a reviewer from the code that is actually deployed — so a fix can land
in the copy that is never applied and appear to have no effect.

KNOWN, DEFERRED ORPHANS
------------------------
This repository currently ships four orphaned modules on purpose, not by oversight. See
ORPHANED-MODULES.md for the full analysis and the recommendation (delete them). The decision
to defer deletion was made explicitly and is dated below — this is not the check silently
tolerating rot, it is the check being told exactly what has already been reviewed.

KNOWN_ORPHANS records the module name and its line count *at the time the decision was made*.
That pairing is the enforcement mechanism:

  - A NEW orphan (not in this dict) is always a hard failure. Nothing about deferring a
    decision on four known modules should let a fifth one land unnoticed.
  - A KNOWN orphan whose line count has since changed is also a hard failure. Someone is
    editing code that is never deployed, which is worse than the code merely existing — this
    check exists so that keeps happening loudly instead of quietly.
  - A KNOWN orphan that has become referenced is reported as good news, not a failure, with a
    reminder to update ORPHANED-MODULES.md and this dict so the record stays accurate.

Decision recorded: 2026-08-09 — leave both implementations in place for now; tracked here
rather than deleted. Re-review before this repository is presented as current work.

Exit codes:
    0  no orphans, or only the known/unchanged ones recorded below
    1  a new orphan appeared, or a known orphan's line count drifted
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

KNOWN_ORPHANS = {
    "tier-security-groups": 234,
    "web-tier": 651,
    "data-tier": 466,
    "app-storage": 244,
}


def module_line_count(module_dir: Path) -> int:
    return sum(
        len(f.read_text(encoding="utf-8").splitlines())
        for f in module_dir.glob("*.tf")
    )


def main() -> int:
    root = Path(__file__).resolve().parent.parent
    modules_dir = root / "modules"
    if not modules_dir.is_dir():
        print("no modules/ directory; nothing to check")
        return 0

    modules = {p.name for p in modules_dir.iterdir() if p.is_dir()}

    # Every `source = ...` in the repository, from any .tf file.
    referenced: set[str] = set()
    for tf in root.rglob("*.tf"):
        for source in re.findall(r'source\s*=\s*"([^"]+)"', tf.read_text(encoding="utf-8")):
            if source.startswith((".", "/")):
                target = (tf.parent / source).resolve()
                # A module referencing a sibling is still "reachable" only if that
                # referencing module is itself reachable, but a single pass is enough to
                # catch the case this exists for: a module nothing mentions at all.
                if target.parent == modules_dir.resolve():
                    referenced.add(target.name)

    orphans = sorted(modules - referenced)

    print(f"modules found:      {sorted(modules)}")
    print(f"modules referenced: {sorted(referenced)}")

    if not orphans:
        if KNOWN_ORPHANS:
            print(
                f"\nno orphaned modules — {len(KNOWN_ORPHANS)} previously-known orphan(s) are "
                f"now referenced: {sorted(KNOWN_ORPHANS)}."
                "\nUpdate ORPHANED-MODULES.md and KNOWN_ORPHANS in this script to match."
            )
        else:
            print("\nno orphaned modules.")
        return 0

    failed = False
    resolved = sorted(set(KNOWN_ORPHANS) - set(orphans))
    new_orphans = sorted(set(orphans) - set(KNOWN_ORPHANS))
    drifted: list[tuple[str, int, int]] = []

    for name in orphans:
        actual = module_line_count(modules_dir / name)
        if name in KNOWN_ORPHANS:
            expected = KNOWN_ORPHANS[name]
            status = "known, deferred" if actual == expected else "DRIFTED"
            print(f"  modules/{name}  ({actual} lines, expected {expected}) — {status}")
            if actual != expected:
                drifted.append((name, expected, actual))
        else:
            print(f"  modules/{name}  ({actual} lines) — NEW, unreviewed orphan")

    if resolved:
        print(
            f"\n{len(resolved)} previously-known orphan(s) are now referenced: {resolved}. "
            "Update ORPHANED-MODULES.md and KNOWN_ORPHANS to match — this is good news, not "
            "a failure."
        )

    if new_orphans:
        failed = True
        print(
            f"\n{len(new_orphans)} NEW orphaned module(s) not covered by the recorded "
            f"decision: {new_orphans}. See ORPHANED-MODULES.md — every orphan must be "
            "reviewed and either deleted or explicitly recorded, not left implicit."
        )

    if drifted:
        failed = True
        print(f"\n{len(drifted)} known orphan(s) changed size since the decision was recorded:")
        for name, expected, actual in drifted:
            print(f"  modules/{name}: expected {expected} lines, found {actual}")
        print(
            "  Someone is editing code that is never deployed. Update ORPHANED-MODULES.md "
            "and KNOWN_ORPHANS after confirming the edit was deliberate, or delete the module."
        )

    if not failed:
        print(
            "\nonly known, deferred orphans present — matches the recorded decision in "
            "ORPHANED-MODULES.md. Not blocking."
        )
        return 0

    return 1


if __name__ == "__main__":
    raise SystemExit(main())
