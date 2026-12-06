import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

import android_release as release

SHA = "a" * 40
TAG = "v0.1.1"
CONTEXT = {
    "GITHUB_EVENT_NAME": "workflow_dispatch",
    "GITHUB_REF": "refs/heads/main",
    "GITHUB_REF_PROTECTED": "true",
    "GITHUB_SHA": SHA,
}


def asset(name, *, state="uploaded", size=10):
    return {"id": 2, "name": name, "state": state, "size": size}


def draft(*assets, body=None):
    return {
        "id": 4,
        "tag_name": TAG,
        "draft": True,
        "assets": list(assets),
        "body": body if body is not None else release.release_notes(SHA),
    }


def production(tag, *, date="2026-12-01T01:00:00Z", assets=None, prerelease=False):
    return {
        "id": 1,
        "tag_name": tag,
        "draft": False,
        "published_at": date,
        "prerelease": prerelease,
        "assets": [asset(release.APK)] if assets is None else assets,
    }


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.state = {
            "tag": TAG,
            "sha": SHA,
            "draft_id": 4,
            "has_apk": False,
            "has_bundle": False,
        }

    def test_rejects_tag_other_branch_unprotected_branch_and_nonmanual_event(self):
        self.assertEqual(release.approved_commit(CONTEXT, SHA), SHA)
        for difference in (
            {"GITHUB_REF": "refs/tags/v0.1.1"},
            {"GITHUB_REF": "refs/heads/feature/main"},
            {"GITHUB_REF_PROTECTED": "false"},
            {"GITHUB_EVENT_NAME": "push"},
        ):
            with (
                self.subTest(difference=difference),
                self.assertRaisesRegex(
                    release.ReleaseError, "protected refs/heads/main"
                ),
            ):
                release.approved_commit(CONTEXT | difference, SHA)
        with self.assertRaisesRegex(release.ReleaseError, "Checked-out commit"):
            release.approved_commit(CONTEXT, "b" * 40)

    @patch.object(release, "command")
    def test_bundle_must_be_verified_and_signed_by_expected_certificate(self, run):
        def certificate(hex_digest):
            pairs = ":".join(
                hex_digest[i : i + 2] for i in range(0, len(hex_digest), 2)
            )
            return f"\t SHA256: {pairs.upper()}\n"

        good, other = "ab" * 32, "cd" * 32
        bundle = self.root / "app-release.aab"

        run.side_effect = ["jar verified.\n", certificate(good)]
        release.verify_bundle(bundle, good)

        for verdict, output in (
            ("jar is unsigned.\n", certificate(good)),
            (
                "jar verified.\nThis jar contains unsigned entries.\n",
                certificate(good),
            ),
            ("jar verified.\n", certificate(other)),
            ("jar verified.\n", certificate(good) + certificate(other)),
            ("jar verified.\n", ""),
        ):
            run.side_effect = [verdict, output]
            with self.subTest(verdict=verdict, output=output):
                with self.assertRaisesRegex(release.ReleaseError, "expected certificate"):
                    release.verify_bundle(bundle, good)

    @patch.object(release, "tagged_commit")
    def test_never_reuses_tag_pointing_to_other_commit(self, target):
        target.return_value = "b" * 40
        with self.assertRaisesRegex(release.ReleaseError, "will not be moved"):
            release.require_tag_commit(TAG, SHA)

    def test_published_release_cannot_be_reused(self):
        with self.assertRaisesRegex(release.ReleaseError, "already public"):
            release.find_draft(TAG, [production(TAG)])

    @patch.object(release, "android_tool", return_value="apksigner")
    @patch.object(release, "command")
    def test_certificate_must_match_exactly_and_be_established(self, command, _):
        def signed(digest):
            return f"Verifies\nNumber of signers: 1\nSigner #1 certificate SHA-256 digest: {digest}\n"

        apk = Path(release.APK)
        for label in ("Signer #1", "V1 Signer:", "V2 Signer:", "V3.0 Signer:"):
            with self.subTest(label=label):
                command.return_value = signed(release.SIGNER_SHA256).replace(
                    "Signer #1", label
                )
                release.verify_signature(apk)
        for output, message in (
            (signed("f" * 64), "does not match"),
            (signed("unknown"), "Could not establish"),
            (
                signed(release.SIGNER_SHA256).replace("signers: 1", "signers: 2"),
                "Could not establish",
            ),
            (
                signed(release.SIGNER_SHA256).replace("Signer #1", "Source Stamp Signer:"),
                "Could not establish",
            ),
            ("Verifies", "Could not establish"),
        ):
            command.return_value = output
            with (
                self.subTest(message=message),
                self.assertRaisesRegex(release.ReleaseError, message),
            ):
                release.verify_signature(apk)
        command.side_effect = subprocess.CalledProcessError(1, "apksigner")
        with self.assertRaisesRegex(
            release.ReleaseError, "signature verification failed"
        ):
            release.verify_signature(apk)

    @patch.object(release, "android_tool", return_value="aapt2")
    @patch.object(release, "command")
    def test_version_is_read_from_manifest(self, command, _):
        apk = Path(release.APK)
        command.return_value = (
            "package: name='fyi.littup' versionCode='13' versionName='0.3.0'\n"
        )
        self.assertEqual(release.manifest(apk), (13, "0.3.0"))
        command.return_value = "package: name='fyi.littup' versionName='0.3.0'\n"
        with self.assertRaisesRegex(release.ReleaseError, "versionCode"):
            release.manifest(apk)

    @patch.object(release, "download")
    @patch.object(release, "manifest", return_value=(7, "0.1.0"))
    def test_compares_to_latest_published_production_apk(self, read_manifest, download):
        latest = production("v0.1.0", date="2026-12-02T01:00:00Z")
        releases = [
            production("v0.0.9"),
            latest,
            production("v9.0.0", date="2026-12-03T01:00:00Z", prerelease=True),
            draft(),
        ]
        release.check_version(8, releases, self.root)
        self.assertEqual(download.call_args.args[0]["tag_name"], "v0.1.0")
        for candidate in (6, 7):
            with (
                self.subTest(candidate=candidate),
                self.assertRaisesRegex(release.ReleaseError, "greater than 7"),
            ):
                release.check_version(candidate, releases, self.root)
        read_manifest.side_effect = release.ReleaseError("no versionCode")
        with self.assertRaisesRegex(
            release.ReleaseError,
            "Cannot verify versionCode of previous production release v0.1.0",
        ):
            release.check_version(8, releases, self.root)
        with self.assertRaisesRegex(release.ReleaseError, "Missing uploaded"):
            release.check_version(8, [production("v0.1.0", assets=[])], self.root)

    @patch.dict(os.environ, {"GITHUB_REPOSITORY": "richizo/littup"})
    @patch.object(release, "get_draft")
    @patch.object(release, "command")
    def test_resume_skips_existing_apk_and_attaches_missing_bundle(
        self, command, get_draft
    ):
        get_draft.return_value = draft(asset(release.APK))
        paths = [self.root / release.APK, self.root / release.BUNDLE]
        release.attach_assets(4, TAG, paths)
        command.assert_called_once_with(
            "gh", "release", "upload", TAG, str(paths[1]), "-R", "richizo/littup"
        )

    @patch.dict(os.environ, {"GITHUB_REPOSITORY": "richizo/littup"})
    @patch.object(release, "get_draft")
    @patch.object(release, "command")
    @patch.object(release.subprocess, "run")
    def test_resume_discards_only_empty_starter_asset(self, run, command, get_draft):
        get_draft.return_value = draft(asset(release.APK, state="starter", size=0))
        release.attach_assets(4, TAG, [self.root / release.APK])
        run.assert_called_once_with(
            [
                "gh",
                "api",
                "--method",
                "DELETE",
                "repos/richizo/littup/releases/assets/2",
            ],
            check=True,
        )
        command.assert_called_once()

    @patch.object(release, "release_list", return_value=[draft()])
    @patch.object(release, "verify_candidate")
    @patch.object(release, "verify_provenance")
    @patch.object(release, "require_tag_commit", return_value=SHA)
    @patch.object(release, "api")
    @patch.object(release, "attach_assets")
    def test_asset_upload_failure_never_publishes(self, attach, api, *_):
        attach.side_effect = subprocess.CalledProcessError(1, "gh release upload")
        with self.assertRaises(subprocess.CalledProcessError):
            release.stage(self.state, self.root, publish=True)
        api.assert_not_called()

    @patch.object(release, "get_draft")
    @patch.object(release, "download")
    def test_uploaded_bytes_must_match_before_publication(self, download, get_draft):
        path = self.root / release.APK
        path.write_bytes(b"validated")
        get_draft.return_value = draft(asset(release.APK))
        download.side_effect = lambda _, __, destination: (
            destination.parent.mkdir(exist_ok=True),
            destination.write_bytes(b"different"),
        )
        with self.assertRaisesRegex(release.ReleaseError, "different bytes"):
            release.verify_uploaded(4, TAG, [path], self.root)

    @patch.object(release, "release_list", return_value=[draft()])
    @patch.object(release, "verify_candidate")
    @patch.object(release, "verify_provenance")
    @patch.object(release, "require_tag_commit", return_value=SHA)
    @patch.object(release, "manifest", return_value=(2, "0.1.1"))
    @patch.object(release, "check_version")
    @patch.object(release, "get_draft", return_value=draft())
    @patch.object(release, "api")
    @patch.object(release, "verify_uploaded")
    @patch.object(release, "attach_assets")
    def test_auto_publish_happens_after_both_assets_are_verified(
        self, attach, verify_uploaded, api, *_
    ):
        steps = Mock()
        steps.attach_mock(attach, "attach")
        steps.attach_mock(verify_uploaded, "verify_uploaded")
        steps.attach_mock(api, "publish")
        release.stage(self.state, self.root, publish=True)
        self.assertEqual(
            [call[0] for call in steps.mock_calls],
            ["attach", "verify_uploaded", "publish"],
        )
        api.assert_called_once_with(
            "releases/4", method="PATCH", data={"draft": False, "make_latest": "true"}
        )

    def test_generated_notes_include_full_build_commit(self):
        notes = release.release_notes(SHA)
        self.assertIn(f"  --source-digest {SHA}", notes)
        self.assertIn(
            "--signer-workflow richizo/littup/.github/workflows/release.yml", notes
        )


if __name__ == "__main__":
    unittest.main()
