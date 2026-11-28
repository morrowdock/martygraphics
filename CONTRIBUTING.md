# Contributing

Small bug reports and focused pull requests are welcome during this early preview.
Explain the behavior, provide a synthetic reproduction, and run the checks in README.md.
Use original synthetic fixtures and document changes to the public format.
Do not submit personal data, course-derived material, generation instructions,
private adapters, credentials, or proprietary templates.

Every commit must include a DCO sign-off. By signing, you certify the
[Developer Certificate of Origin 1.1](https://developercertificate.org/) (full text in [DCO](DCO)).
Use `git commit -s` and an email you are comfortable publishing; a GitHub noreply
address is recommended. A sign-off is a certification, not a cryptographic signature.

Every pull request must pass the required `CI` check run `hygiene` (whitespace,
tool tests, DCO, file manifest). The `macos` check (hosted build and Swift tests)
also runs, but does not block a merge; a red result is fixed or reverted at once. They run
automatically on each push to the PR; a fork PR runs with a read-only token and
no secrets. Branch protection also requires the branch to be up to date with
`main` before merging, because the checks test the PR head itself, not a
synthetic merge; update the branch when GitHub asks. `main` takes only squash
merges. On a push to `main` whose previous commit is unknown (for example a new
branch or a rewritten history), the `hygiene` DCO step checks only the last
commit, so it can miss a missing sign-off on earlier commits of a multi-commit
push. This is acceptable only because `main` takes squash merges of reviewed
PRs, force pushes are disabled, and the rules include administrators. Hosted runners have no real GPU, so local GPU and iOS-simulator
receipts are still required where [Verify on Mac](docs/VERIFY-ON-MAC.md) and
[local validation](docs/LOCAL-VALIDATION.md) ask for them.

Follow CODE_OF_CONDUCT.md. Report vulnerabilities using SECURITY.md.

## Slow type-checking

The hosted macOS jobs run on the `macos-26` runner image, and the workflow selects Xcode 26.6 with `xcode-select`.
Long expressions that mix operators, literals and overloaded functions (for example vector or `Float` arithmetic
with numeric literals in a test assertion) can take the type checker a long time there. Sometimes it stops with
"unable to type-check this expression in reasonable time" (#108 and the fixes before it). To find these early, the
`macos-engine-rest` shard of `CI` runs a type-check guard:

- What it checks: `swift build --build-tests` of the root package (the `MartyGraphics*` sources and tests) with
  `-Xfrontend -warn-long-expression-type-checking=200` and `-Xfrontend -warn-long-function-bodies=200`. It collects
  each "took <N>ms to type-check" warning (expressions, function bodies, closures), lists each site once with its
  highest time, and gives the file, line and column in the log and as a PR annotation. The `Examples/` and `tools/`
  packages are not in scope.
- Modes: `TYPECHECK_ENFORCE` in `.github/workflows/ci.yml` is `"false"` now, so hits are warnings and the step stays
  green. A failed build always fails the step, and so does any "unable to type-check" error (the #108 case), even if
  the build exits 0. A line with the target text in a location format the scanner does not know is reported as
  unparsed; it is a warning now and fails the step when enforcing, so a format change cannot pass as zero hits.
- Threshold: 200ms per expression or function body (`TYPECHECK_MS`). The #108-class expressions ran until the
  compiler gave up, far above 200ms, so the guard should see them while they are still only slow. Linux cannot build
  the full package (`simd`, SwiftUI), so only hosted runs measure it.
- Baseline, measured on Swift sources equal to `main` at 216fa2b (PR #117 runs): CI run 46175934369 reported 14
  sites over 200ms. The slowest were `MGSolidReasons.swift:268` (1408ms), `AnnotationLayoutTests.swift:475` (1126ms)
  and `:483` (1073ms); the others were 204–493ms. A later run on the same sources (CI run 46176700280) reported 5
  sites over 200ms and 0 unparsed lines. The count varies between hosted runs, so one run is not a stable baseline.
  Design v2 (#116) changed `MGCanvasRenderer` and other sources after 216fa2b; the first run on the new `main`
  refreshes this baseline.
- Plan: fix those sites first, collect the reported times from a few more hosted runs, then set `TYPECHECK_MS` above
  the slowest remaining site with headroom for runner noise and set `TYPECHECK_ENFORCE` to `"true"`. Until then the
  guard stays report-only. Lower the value as slow sites are fixed. Do not raise it to pass a new hit; fix the hit.
- How to fix a hit: split the expression into typed `let` steps, so each step has one known type. For example,
  instead of `XCTAssertEqual(a * 2 + b * 0.5 - c / 3, d, accuracy: 1e-6)` with `Float` values, write
  `let twoA: Float = a * 2`, `let halfB: Float = b * 0.5`, `let thirdC: Float = c / 3` and
  `let sum: Float = twoA + halfB - thirdC`, then assert on `sum`. Explicit types on literals (`Float(2)`) and on
  closure parameters also help. Behavior must stay the same.
- Local check on a Mac: `swift build --build-tests -Xswiftc -Xfrontend -Xswiftc -warn-long-expression-type-checking=200
  -Xswiftc -Xfrontend -Xswiftc -warn-long-function-bodies=200`. Local times can differ from the hosted runner, so a
  local pass is not proof; the hosted guard decides.
- Cost: the shard's `swift test` passes the same flags, so it is expected to reuse the guard's build and add no
  second build. Hosted minutes and build reuse are not measured yet.

## Changelogs and releases

Every merged user-facing change adds an entry to the relevant CHANGELOG.md (root, website/, or the public repo). Releases (TestFlight, site deploy, tags) fail without one. Batch site deploys into releases.

The Changelog PR check requires a new nonempty entry under `## [Unreleased]` and a standard category, compared with the base branch. A dated-section addition does not satisfy the PR check. Existing entry text must be preserved; moving or editing an old entry is not a new entry. Documentation in docs/, tests, CI files and contribution policy are excluded; mixed product changes still require an entry. A maintainer can set `no-changelog` for changes with no user-facing effect. This label is not a release waiver.
