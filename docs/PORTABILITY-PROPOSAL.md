# Proposal: a shared scene core with renderer adapters

Status: architecture proposal. **The core and adapter split has not started.**
No Windows, browser or Linux support is claimed. No blanket rewrite is selected.
Step 1 (inventory and semantic fixtures, no file moves) is recorded in the
[portability map](PORTABILITY-MAP.md); its Swift expectations still need a Mac run.
Step 2 has four seams in place, each written with the Swift standard library only and with no file moves:
[text classification](PORTABILITY-STEP2-TEXT.md), [number formatting](PORTABILITY-STEP2-NUMBERS.md),
[JSON decode](PORTABILITY-STEP2-JSON.md) and [canonical encode](PORTABILITY-STEP2-ENCODE.md). No other seam is
implemented.

## Current dependency boundary

The package currently builds one target. SwiftUI/Combine host presentation and
control state; CoreGraphics provides geometry/layout types; SceneKit/simd and
AppKit/UIKit support 3D/platform integration. Model, validation, patches, streams,
templates and timeline semantics are mixed into that same Apple-targeted package.
Foundation/bridging and lock/registry behavior also need explicit portability tests.

Native iPad support does not inherently require an Apple-only core architecture.
The present renderers are Apple-specific because of their framework dependencies;
the core/adapter separation has not been implemented or validated here.

## A bounded proposal

1. **Map and test before moving files.** Inventory platform imports and public API
   types. Capture the current parser, reference, numeric, patch and stream semantics
   in original synthetic fixtures, including invalid inputs and rollback behavior.
2. **Candidate core boundary.** Evaluate scene/JSON models, validation, grammar,
   patch/stream processing, timeline and template/pack contracts independently of
   rendering. Treat CoreGraphics geometry, font measurement, global registry locks
   and host lifecycle as explicit seams rather than assuming they are portable.
3. **Preserve Apple integration.** Keep SwiftUI Canvas and SceneKit adapters and
   existing host APIs while a small core separation proves compatibility. A native
   renderer is not discarded just to make a browser proof of concept.
4. **Browser feasibility with the SAME protocol.** A browser renderer must consume
   the same versioned scene/patch format and shared fixture corpus. It must not
   quietly add a different set of meanings, bounds or commands under the same name.
   Evaluate a small renderer adapter or validated-core bridge; select neither a
   language rewrite nor WASM as a foregone conclusion.
5. **Parity before support claims.** For each shared fixture compare acceptance or
   rejection, reason category, resolved items/steps, computed values, revisions,
   timeline samples and failed-update rollback. Compare pixels/layout separately
   with documented tolerances for fonts, antialiasing and camera differences.
6. **Test targets independently.** Windows, browser and Linux each need their own
   build/runtime/security/accessibility evidence. One browser demo does not prove
   Windows native support, Linux support, or Swift running in the browser.

## Preserve constraints

Keep closed keys, finite ranges, item/text/step/byte limits, cycle rejection,
strict stream finalization and transactional patches. Larger scenes require the
same [evidence-led limit review](CAPABILITIES.md#bounds-are-part-of-the-contract)
as any other expansion. Untrusted scenes do not gain arbitrary code execution.

The first implementation proposal should choose a small module/API seam, list
affected consumers, show shared-fixture tests and state a rollback path. It needs
independent integration review before a scoped forward-port. Source ownership and
license/privacy exclusions still apply; no automatic private mirror is introduced.
