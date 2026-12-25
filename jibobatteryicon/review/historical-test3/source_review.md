# Battery icon source review

## Verdict and scope

**NO SOURCE-IDENTIFIED BLOCKER.** No unconditional crash, null-original-IMP call, self-recursion, or ownership failure was identified under normal UIKit main-thread execution. There are two P2 behavior/restoration defects, one appearance limitation, and one conditional installation race below. This is not runtime or arm64e/PAC certification.

Reviewed only `src/JBTweak.m`, `src/JBIconCore.h`, and `src/JBIconCore.c`. No other source/build inspection, compilation, web research, installation, injection, or runtime testing was performed. Priorities: P1 = blocker; P2 = correctness fix; P3 = conditional hardening/appearance limitation.

## Source SHA256

```text
04dd5bccac45068cfb34fced75636ba76ece76c913b3cd5a73cc5ed63b246803  src/JBTweak.m
b301b0cf189cea7955b834bae4d0d8edb8089944bb1c707b29255e7d28198daa  src/JBIconCore.h
eccff924d2468e3d77ac1309ba2eb8b98f2fa23d51cd6e8fe0142cbb40f179a5  src/JBIconCore.c
```

## Findings

### 1. P2 — Restoration can replay obsolete native visibility

**Pointers:** `JBTweak.m:54–62, 112–123, 145–150`.

Layer opacity is captured only when that layer first enters `state.snapshots`; the percentage label's hidden flag is likewise captured only when its identity changes. Every hooked call subsequently executes the native implementation before hiding the same objects again, but any new native opacity/hidden decision is discarded. On disable, window removal, or invalid geometry, `JBRestore` replays the first snapshot, not the latest native state.

Concrete sequence: first native opacity is A; a later native layout/setter changes it to B; lines 114–116 keep A and overwrite B with zero; restoration at line 59 writes A. The label has the analogous failure. A later native layout requested by preference reload may repair this, but restoration itself does not guarantee it, especially on detach/fallback.

**Fix direction:** restore the saved native fields before invoking the original implementation, then capture its resulting visibility before re-hiding, with nesting protection. Do not simply refresh snapshots from already-hidden values. Also restore/drop snapshots for layers that cease being selected, rather than retaining their hidden state until the whole icon is restored.

### 2. P2 — Enabling does not refresh hosts first encountered while disabled

**Pointers:** `JBTweak.m:93, 99–110, 176–181`.

`JBHosts` receives a host only after successful custom-state creation. With `Enabled=false` at startup, every hook exits at line 93 without registering its host. Turning the tweak on makes `JBReload` enumerate an empty host table, so it neither applies the icon nor requests layout for those already-visible views. They remain native until another layout, charge setter, or window callback happens. Initially unsupported/invalid hosts have the same refresh gap.

**Fix direction:** register each live host on the main thread before the enabled/geometry eligibility checks, independently of whether it currently has custom state. Keep weak ownership.

### 3. P3 — Custom rendering ignores native dark/light foreground

**Pointers:** `JBTweak.m:128–131`.

The fill is permanently green and the outline nearly white; neither follows host/native foreground changes. On a light background where the native status bar uses dark content, the replacement retains its white outline. At zero charge the green fill is absent, leaving only that low-contrast outline. If a fixed white/green palette is intentional, accept this as a design limitation rather than a blocker.

**Fix direction:** derive the outline from a validated native foreground/tint source and refresh it on appearance changes, or document the fixed-palette constraint.

### 4. P3 — Conditional null-IMP publication race during installation

**Pointers:** `JBTweak.m:145–156, 170–173`.

`JBSwap` publishes a replacement in the runtime before its returned original IMP is stored in `JBHooks[i]`. A concurrent call in that interval enters a trampoline whose original slot is still NULL and calls it without a guard. Ordinary UIKit main-thread execution serializes installation and view callbacks, so this is not an established crash/blocker here; however, the later off-main dispatch in `JBUpdate` does not protect the original call, which runs first.

**Fix direction:** initialize a stable per-method original before publishing its wrapper, with appropriate synchronization if concurrent callers are supported; otherwise explicitly constrain installation and hooked entry to main-thread use.

## Checks without findings

- Hook signatures check `void` versus `double` precisely. Saved originals are per target class; inherited methods are added on the target rather than replacing a superclass method, and related target classes are skipped. No deterministic self/subclass recursion was found.
- Under ARC, associated state and layer ownership are sound; weak host/layer/label references avoid retaining their owners. Copied Core Foundation preferences and created CGPaths are released. Nil weak references during restoration are safe.
- `JBIconCore.c:16–22` rejects nonfinite, out-of-range, and undersized inputs before geometry is used. Unknown essential layer implementations and invalid readings take the native-restoration path. No geometry-driven division-by-zero or path-table bounds issue was found.

**Release interpretation:** no P1 blocker demonstrated by these three sources alone. Address the P2 findings for reliable enable/disable and native restoration; actual private-class compatibility, visual behavior, and real arm64e execution remain unverified.
