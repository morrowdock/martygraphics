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

The hosted macOS runners use Xcode 26.6 on virtual machines. Long expressions that mix operators, literals and
overloaded functions (for example `simd` vector arithmetic with numeric literals in a test assertion) can take the
type checker a long time there, and sometimes it stops with "unable to type-check this expression in reasonable time"
(#108 and the fixes before it). To find these early, the `macos-engine-rest` shard of `CI` runs a type-check guard:

- What it checks: `swift build --build-tests` of the root package (the `MartyGraphics*` sources and tests) with
  `-Xfrontend -warn-long-expression-type-checking=200` and `-Xfrontend -warn-long-function-bodies=200`. Any
  "took N ms to type-check" warning fails the step. The log and a PR annotation give the file and line of each hit.
  The `Examples/` and `tools/` packages are not in scope.
- Threshold: 200 ms per expression or function body on the hosted runner (`TYPECHECK_MS` in
  `.github/workflows/ci.yml`). The #108-class expressions ran until the compiler gave up, far above 200 ms, so the
  guard catches them while they are still only slow. 200 ms was not measured on hosted `main` before the guard was added
  (no Mac was used); the first hosted run is the measurement. If a hit on unchanged code is runner noise, raise the
  value in a small PR and say why. Do not raise it to pass a new hit.
- How to fix a hit: split the expression into typed `let` steps, so each step has one known type. For example,
  instead of `XCTAssertEqual(a * 2 + b * 0.5 - c / 3, d, accuracy: 1e-6)`, write
  `let twoA: SIMD3<Float> = a * 2`, `let halfB: SIMD3<Float> = b * 0.5`, `let thirdC: SIMD3<Float> = c / 3` and
  `let sum: SIMD3<Float> = twoA + halfB - thirdC`, then assert on `sum`. Explicit types on literals
  (`Float(2)`) and on closure parameters also help. Behavior must stay the same.
- Local check on a Mac: `swift build --build-tests -Xswiftc -Xfrontend -Xswiftc -warn-long-expression-type-checking=200
  -Xswiftc -Xfrontend -Xswiftc -warn-long-function-bodies=200`. A local Mac is faster than the hosted runner, so a
  local pass is not proof; the hosted guard decides. Linux cannot run this on the full package, because the package
  needs `simd` and SwiftUI.

## Changelogs and releases

Every merged user-facing change adds an entry to the relevant CHANGELOG.md (root, website/, or the public repo). Releases (TestFlight, site deploy, tags) fail without one. Batch site deploys into releases.

The Changelog PR check requires a new nonempty entry under `## [Unreleased]` and a standard category, compared with the base branch. A dated-section addition does not satisfy the PR check. Existing entry text must be preserved; moving or editing an old entry is not a new entry. Documentation in docs/, tests, CI files and contribution policy are excluded; mixed product changes still require an entry. A maintainer can set `no-changelog` for changes with no user-facing effect. This label is not a release waiver.
