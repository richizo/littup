# Android releases

Releases start with a manual **Release → Run workflow** dispatch on protected
`main`. Bump the version name and Android build number in `pubspec.yaml` before
dispatching. The APK manifest is the source of truth for `versionCode`: it
must be greater than the manifest code of the latest published, non-prerelease
release. The APK must use the same Android signing certificate as the public
v0.1.0 APK.

Use the default unchecked **publish** option to stage a draft. Publish from
GitHub Releases only after its workflow reports that both assets were verified.
Select **publish** for the workflow to verify and publish in the same run.
The APK is always named `app-release.apk`. The website follows the
[latest APK download](https://github.com/richizo/littup/releases/latest/download/app-release.apk).

On a failed attempt, rerun the original workflow job to retain its build commit
and inputs. An existing tag is only reused when it points to that exact commit.
A draft APK can be reused only after its Android signature and matching
provenance have been verified. An empty failed-upload placeholder can be
retried. A published release, a tag pointing to another commit, or a completed
asset with different bytes requires investigation.

## Repository owner setup

1. In **Settings → Environments**, create `android-release`. Under
   **Deployment branches and tags**, choose **Selected branches and tags**.
   Add a **branch** rule for exactly `main` and leave the tag rules empty.
   Confirm the protection in GitHub before adding any secrets. This repository
   setting applies even if a different branch changes the workflow. Keep the
   required CI and CodeQL checks on `main`.
2. From your existing keystore backup, confirm the Android certificate SHA-256
   against `SIGNER_SHA256` in `scripts/android_release.py`. Add the four new
   secrets **to the environment**:

   | Environment secret | Value |
   | --- | --- |
   | `RELEASE_ANDROID_KEYSTORE_BASE64` | Base64 of the original Android keystore |
   | `RELEASE_KEYSTORE_PASSWORD` | Keystore password |
   | `RELEASE_KEY_ALIAS` | Signing key alias |
   | `RELEASE_KEY_PASSWORD` | Signing key password |

3. After confirming the exact branch restriction and the four environment
   secret names, delete repository-scoped copies named
   `ANDROID_KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, and
   `KEY_PASSWORD`. Check for any repository-scoped copies of the new names as
   well. Old commits can still contain the former tag-triggered workflow, so do
   not keep the old credentials available while waiting to do a production run.
4. In **Settings → General → Releases**, enable **Enable release immutability**
   before publishing a new release. This locks the tag and assets of releases
   published after activation. Leave v0.1.0 and its existing assets in place.
5. Merge the workflow through the required checks. For the next intended
   version, dispatch on `main` with **publish** unchecked. Check that the
   draft contains the APK and its provenance bundle, and that its notes show
   the full commit SHA and release workflow. Then publish the verified draft.

[GitHub Environments](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments) ·
[Immutable releases](https://docs.github.com/en/repositories/releasing-projects-on-github/enabling-immutable-releases)
