---
name: release
description: Deliver a tested Stagehand iOS build to internal TestFlight or diagnose a failed delivery. Use for version changes, beta uploads and verifying processing and What to Test notes.
---

# Deliver a Stagehand beta

Read [TestFlight](../../../Docs/testflight.md) and the local settings section in
[Testing](../../../Docs/testing.md). Keep tester invitations, a public link, store submission and
release tags separate from a beta upload. Never include credentials in the repository or logs.

## Choose the build

1. Check that the intended commit is on the remote `main` and that GitHub has the right repository.
   Inspect recent Build runs for this commit. A push with delivery enabled already requests a beta.
   Follow that run before dispatching another.
2. Change `MARKETING_VERSION` in `project.yml` only for a requested version change. Review
   `App/TestFlight.txt` for the actual features to test. Regenerate the Xcode project after a
   project change. When a push is authorized, follow the commit rules in CONTRIBUTING.md.
3. CI chooses the build number. The helper `scripts/set-version.sh` changes local defaults only.
   Do not bump them for each beta or assume the local build number is the uploaded one.

## Deliver and verify

- Verify the branch-only `apple-release` deployment policy, environment secret names and
  `STAGEHAND_BETA_DELIVERY_ENABLED` repository variable. Leave a disabled workflow disabled
  unless the maintainer authorized enabling it.
- For a requested fresh beta, run `gh workflow run build.yml --ref main -f testflight=true`.
  Follow the run through the unsigned archive, tests, signing, processing and notes. A green run
  with a skipped upload is an unsigned build.
- If delivery fails, use the recovery steps in [TestFlight](../../../Docs/testflight.md). Retry
  notes on their own. Never resubmit a build already accepted by Apple.
- For a manual upload outside CI, use the tested run's `Stagehand.xcarchive` artifact and compare
  its SHA-256, version and build with the run summary. Use `Scripts/sign-archive.sh check upload`
  and then `Scripts/sign-archive.sh upload <archive>`. Run `Scripts/testflight-notes.sh <version>
  <build>` from the matching commit.
- Verify the exact iOS build in the internal group and check for missing compliance or another
  distribution hold. Report the commit, version, build, run link and verified availability.
