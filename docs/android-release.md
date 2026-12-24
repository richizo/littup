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

## Immutability and compromise

Release immutability is enabled: after publishing, the tag and the APK of a
release cannot change. v0.1.9 was published before that and is not immutable.

If the signing key or the GitHub account may be compromised: stop offering
updates (unpublish the newest release and do not publish another), revoke
access and tokens, tell users through the repository and website, then rotate
the key. Installed apps accept a rotated key when the new APK's signing lineage
contains the installed certificate, so rotate with a lineage rather than a
fresh key.

## Names the installed apps depend on

Installed apps update themselves from the latest release, so two names are a
contract: the tag must be `vX.Y.Z` (digits only, no suffix) and the APK must be
named `app-release.apk`. GitHub publishes the SHA-256 of each asset (`digest`);
the app checks the download against it and then against the signing certificate
and `versionCode`. A release without that asset or digest is only offered as a
link to its page. To fix a bad release, publish a higher version: deleting the
release only makes the app report that it is up to date. Anyone on 0.1.9 or
older installs the first version with this feature by hand.

## Release notes

The draft starts from GitHub's generated notes, grouped by the pull request
labels `enhancement` (Features), `bug` (Fixes), `security` (Security) and
`documentation` (Documentation), as configured in `.github/release.yml`. Label
pull requests before the release, and label each `Version x.y.z` pull request
`skip-changelog`: the configuration can exclude labels and authors but not
titles.

The notes are shown inside the app as plain text, so review them in the draft
before publishing and keep links and Markdown out of them.

Before publishing, edit the draft so that it lists the changes a user can see.
Pull requests by Dependabot are left out of the generated notes, so mention a
dependency update that fixes a vulnerability by hand. When a release fixes a
vulnerability that has a CVE, name the CVE identifier in the Security section.

## Google Play

Do not upload the current bundle to Play yet. The app declares
`REQUEST_INSTALL_PACKAGES` for self-updates, which Play restricts, and its
policy rejects updates outside Play. Play needs a build flavor without the
installer, its permission and its receiver first.

Each run also builds `app-release.aab`, signed with the same key, and keeps it
for 30 days as the `app-release-aab` workflow artifact. Once a `store` flavor
exists, upload it by hand in Play Console; until then the bundle is not for
upload. When enrolling in Play App Signing, choose to provide your own
app signing key and use this keystore, so that Play and GitHub installs can
update each other. Follow the export steps shown by Play Console on your own
machine; the keystore never belongs in the repository.

A personal developer account created after 13 November 2023 needs a closed test
with 12 testers opted in for 14 consecutive days before production access.

Providing this key means Google also holds a key that can sign updates for
GitHub installs, and the same keystore stays the upload key. Declining or
accepting Play's "upgrade app signing key" later matters: a new key breaks
updates between Play and GitHub.

The bundle steps run before the draft release is staged, so a bundle failure
stops the whole release. Before uploading, check the download with
`gh attestation verify app-release.aab -R richizo/littup`. A published version
cannot be rebuilt, so keep the file.

## F-Droid

Not submitted yet: the inclusion policy expects some months of public
development. F-Droid builds without the signing properties, which leaves the
release APK unsigned.

Store texts live in `fastlane/metadata/android/`. The privacy policy is
`docs/privacy.html`, published at <https://littup.fyi/privacy.html>.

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
