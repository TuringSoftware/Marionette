# Stagehand on TestFlight

On `main`, [Build](../.github/workflows/build.yml) creates one unsigned iOS archive for iPhone and
iPad, runs every package's tests and checks the laptop controls, Desktop Only, About and the local
StoreKit fixture in an iPhone simulator. None of these steps uses Apple credentials.
[Pull request checks](testing.md#continuous-integration-and-releases) depend on the files changed.
Tags and pull requests cannot start delivery.

## Send a beta

With automatic delivery enabled, push to `main`. For another build of the current commit, use
**Actions → Build → Run workflow**, choose `main` and select **Send this build**. A manual run with
the box unchecked stops after building and testing.

```sh
gh workflow run build.yml --ref main -f testflight=true
```

The workflow reads the marketing version from `project.yml`. It assigns the run number plus three
as the build number, continuing above the last upstream build. Gaps are expected. The build number
in `project.yml` is for local development. Edit [What to Test](../App/TestFlight.txt) alongside
the changes testers should try.

Signing runs one build at a time. After testing, a superseded commit skips signing. The upload job
checks the Xcode version and the archive's SHA-256, then signs that same archive with a temporary
keychain. It checks the bundle ID, team, version, build number and entitlements before upload.
The notes job waits for that exact iOS build to finish processing and reads back its en-US notes.
It checks [Apple's internal testing state](https://developer.apple.com/documentation/appstoreconnectapi/internalbetastate)
and verifies automatic access for Stagehand Internal. Group membership is a separate step.

## Configure a release environment

1. Register the explicit iOS app ID `app.stagehand.remotedesktop`. Create an iOS record for
   **Stagehand — Remote Desktop** with primary language English (US) and SKU `stagehand-ios`.
   [Check the identifiers before uploading](https://developer.apple.com/help/app-store-connect/reference/app-information/app-information/).
2. In TestFlight, create **Stagehand Internal** as an
   [internal group](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers/)
   with automatic distribution and feedback enabled. Membership is managed in App Store Connect.
   The workflow sends no invitations, creates no public link and makes no App Review submission.
3. Create the GitHub environment `apple-release`. Under **Deployment branches and tags**, use
   **Selected branches and tags** with one branch rule for `main` and no tag rules. Only trusted
   maintainers should be able to land changes to `main`, including changes to release scripts.
4. Add the following **environment secrets**. Keep them out of repository secrets, the source tree,
   build artifacts and logs.

| Secret | Value |
| --- | --- |
| `APPLE_TEAM_ID` | Team on the distribution profile |
| `APPLE_API_ISSUER_ID`, `APPLE_API_KEY_ID` | App Store Connect team API key identifiers |
| `APPLE_API_PRIVATE_KEY` | Raw multiline PEM from the matching .p8 file |
| `IOS_DISTRIBUTION_CERTIFICATE_BASE64` | Base64 of a password-protected Apple Distribution .p12 including the private key |
| `IOS_DISTRIBUTION_CERTIFICATE_PASSWORD` | Password for that .p12 |
| `IOS_APP_STORE_PROFILE_BASE64` | Base64 of the App Store profile for this app and certificate |

5. Run Build once without delivery. After the checks pass, set the **repository variable**
   `STAGEHAND_BETA_DELIVERY_ENABLED` to `true`. Dispatch the first beta. Set the variable to
   `false` to stop new deliveries while keeping unsigned builds and tests running. An upload that
   has already started may still finish.

## Resolve a blocked build

- **Failed tests or signing.** Fix the reported cause, then dispatch a fresh build. Re-running the
  upload job would reuse a build number that Apple may already have received.
- **Processing timeout or missing notes.** Re-run only the failed notes job. From the same commit
  with [asc](https://github.com/rorkai/App-Store-Connect-CLI) 7.18.0 authenticated, the equivalent
  command is `Scripts/testflight-notes.sh <version> <build>`. It never uploads another binary.
- **Missing compliance.** Stagehand ships OpenSSL and supports SSH. The project leaves
  `ITSAppUsesNonExemptEncryption` unset until the publisher confirms the applicable classification.
  Review [Apple's export compliance questions](https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance)
  for the actual distribution territories. Complete any required answers in App Store Connect,
  then re-run just the failed notes job to confirm access.
- **Donation unavailable.** The simulator uses a local StoreKit fixture. It creates no real product.
  TestFlight requires a matching product in App Store Connect for the donation to be available.

For a development device or an explicitly requested manual upload, see
[local signing](testing.md#continuous-integration-and-releases).
