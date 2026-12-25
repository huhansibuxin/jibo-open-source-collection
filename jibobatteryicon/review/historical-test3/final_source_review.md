# Final static source review — iOS 16 cosmetic battery icon

## Verdict

**NO SOURCE-IDENTIFIED P1 BLOCKER under ordinary main-thread, normal-return execution. One conditional P2 restoration gap remains; the disabled-at-start refresh P2 is resolved.** The fixes improve established-state restoration, but the first/recreated-state nested-call case prevents closing the restoration finding without qualification. A new exception-unwinding weakness is conditional P3 hardening, not an established normal-execution failure.

This is a static source snapshot, not runtime, visual, private-API compatibility, arm64e/PAC, or release certification. No build, installation, injection, runtime execution, broad research, source modification, or preference regeneration was performed. Only this review document was written.

Reviewed: `src/JBTweak.m`, `src/JBIconCore.h`, `src/JBIconCore.c`, `prefs/JBPrefs.m`, prior `review/source_review.md`, and generated `prefs/Resources/Root.plist` / `Info.plist`. Both generated plists were parsed as property lists; no build was used.

## Disposition of prior findings

| Prior finding | Final disposition |
| --- | --- |
| P2 stale native visibility restoration | **Partially resolved.** Correct for already-associated state across normally returning nested hooks; residual first/recreated-state nesting case below. |
| P2 hosts encountered while disabled not refreshed on enable | **Resolved for hosts observed by a hook.** Weak registration precedes enablement/eligibility exits, and reload applies plus requests layout. |
| P3 fixed white/green appearance | **Accepted documented design constraint.** Generated Root footer explicitly states fixed colors, no low-power yellow, and reduced contrast on white backgrounds. |
| P3 original IMP published too late | **Prior null-slot window resolved.** Atomic original slots are populated before wrapper publication, with acquire loads and null guards. This does not certify arbitrary competing swizzlers or PAC behavior. |

## Remaining P2 — Native-call depth is absent until custom state exists

**Pointers:** `JBTweak.m:74–78, 107–139, 161–177`.

`JBBeginNative` increments depth only when a `JBIconState` is already associated. If an outer original starts with no custom state, that outer native invocation has no tracked depth. A nested hooked call can therefore create and suppress custom state before the outer original has completed. The outer `JBApply` subsequently reveals the nested snapshot and can overwrite the outer original's newer native visibility decision.

Concrete source-supported sequence, assuming valid geometry/layers and a native nested call:

1. First outer `layoutSubviews` enters with no associated state; its begin returns nil.
2. Its original calls a hooked `setChargePercent:`. That begin also returns nil. After the nested original returns, its end applies the tweak, captures native body opacity A, and suppresses it.
3. The still-running outer original sets that same layer to native opacity B, where B differs from A.
4. The outer end still holds nil and calls `JBApply`. The newly associated state has depth zero. `JBReveal` at line 129 writes A over B, and the subsequent snapshot captures A again.
5. Disable/detach/fallback then restores A, not the final native B. The percentage label has the analogous hidden-flag risk.

For example, A=1 and B=0 results in a later restore showing a layer the outer native implementation intended to hide. State recreation after a prior restore has the same exposure. This is a residual form of the original P2, not proof that iOS 16 actually takes this particular native call sequence; native call nesting was not exercised or researched.

**Fix direction:** keep per-host native-call depth independently of optional rendering state, establish it at every main-thread hook entry, and prevent state creation/application until the outermost original returns. Do not use one global depth across unrelated hosts. Then the first snapshot is taken after the entire outer native invocation, not an inner invocation. Preserve unconditional weak registration.

### Established-state path now behaves correctly

With state already associated, the outer begin reveals the previous native snapshot before invoking the original and increments depth. Nested begins do not reveal again; nested ends do not reapply. The outer end alone reapplies, capturing the final native opacities/label flag (`JBTweak.m:57–78, 129–139, 161–177`). Layers or labels leaving the selection are revealed before the old snapshot set is replaced. Disable, detach, invalid geometry, and unsupported essential layers invoke restoration/removal when no native invocation is active (`65–72, 107–117`). The former unconditional first-snapshot reuse is fixed on this path.

## Conditional new P3 — Depth is not exception-safe

**Pointers:** `JBTweak.m:111, 161–177`.

Both trampolines call the original and only then call `JBEndNative`, without `@finally`. If an original throws an Objective-C exception that an enclosing caller catches, an existing state's incremented depth remains nonzero. Later applies return at line 111, including preference-disable restoration; the native layers may have been revealed while the custom container remains attached. This can persistently prevent refresh/restoration after that recovered exception.

This is a fix-introduced conditional regression, not evidence that these UIKit originals normally throw or recover. It does not change the normal-return verdict. If recovered exceptions are in scope, balance depth in `@finally` and decide separately whether application should run while unwinding; avoid allowing cleanup to replace the original exception.

## Disabled-at-start refresh verification

`JBApply` adds the host to `JBHosts` at line 109, before the depth, enabled, window, ancestry, geometry, and supported-layer exits. Initialization creates a weak table before hooks are installed (`223–229`). `JBReload` iterates a strong array snapshot of its weak live hosts, calls `JBApply`, and requests layout (`212–217`). Thus a view encountered while disabled, or initially ineligible, is retained only weakly and is reconsidered on enable. A view never encountered by any hook is not discovered proactively; that is outside the prior observed-host defect.

## Other focused checks

- **Hook publication:** `JBSwap` release-stores the known original before adding/replacing the method; trampolines acquire-load and guard it (`165–192`). The returned previous IMP is retained after replacement. No normal-path null-original call or deterministic self-recursion was found. Related classes are still excluded (`194–210`).
- **Preferences:** `JBPrefs.m:11–19` uses the same `local.jibo.batteryicon` domain and `/changed` notification as the tweak. Generated Root has one `Enabled` switch, a Boolean true default, and the matching domain. Generated Info names `JBBatteryPrefsController`, matching the implementation. Parsing and these contract checks passed.
- **Geometry/ownership:** core source hashes are unchanged from the prior review. Finite/range/minimum-size rejection remains before path use; invalid/unsupported readings retain the native fallback. Weak host/layer/label references and associated rendering-state ownership remain coherent; path and copied preference releases remain present.
- **Appearance/thread boundary:** fixed colors are intentional, not a regression. Original methods still execute on their calling thread; main-queue dispatch of application does not make off-main UIKit calls safe or guarantee off-main native-visibility preservation. The verdict remains limited to main-thread execution, as in the prior review.

## SHA256 of every reviewed input

Paths are relative to `/var/minis/workspace/jibo_battery_icon_010`.

```text
c0ca7e85066bc1650cc9df3beb02824b6cdd561bae677c40fe9dfd58640894f2  src/JBTweak.m
b301b0cf189cea7955b834bae4d0d8edb8089944bb1c707b29255e7d28198daa  src/JBIconCore.h
eccff924d2468e3d77ac1309ba2eb8b98f2fa23d51cd6e8fe0142cbb40f179a5  src/JBIconCore.c
2bb33e4aad95277636e6b644e4e682a99f8efb4c795bc6a9322aeb3a4a47d60d  prefs/JBPrefs.m
8a7bc20f6acc00eede7df3e6985896676d16382ed83b1f56d96a3e541708229b  review/source_review.md
14ffb4b1a99d21404d67a8c9f153026ded78915696111f2cc4a1ce737f06b9cf  prefs/Resources/Root.plist
5c8b7289b2d1f1a5cfd082485da41dc67d582bee8f026af0eb3dc0cfb9fb906b  prefs/Resources/Info.plist
```
