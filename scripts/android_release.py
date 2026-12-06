"""Prepare, validate and stage the signed APK from a protected main checkout."""

import hashlib
import json
import os
import re
import subprocess
import sys
from pathlib import Path

APK = "app-release.apk"
BUNDLE = f"{APK}.intoto.jsonl"
APPLICATION_ID = "fyi.littup"
SIGNER_SHA256 = "e36c76ecb3fcd3a25e2f8c7905c4becb4929e9140c042ba7175acc652d3d68b1"
OUTPUT = Path("build/app/outputs/flutter-apk")
AAB = Path("build/app/outputs/bundle/release/app-release.aab")


class ReleaseError(Exception):
    pass


def command(*argv, payload=None):
    return subprocess.run(
        argv, input=payload, text=True, check=True, stdout=subprocess.PIPE
    ).stdout


def api(path, *, method="GET", data=None):
    argv = ["gh", "api", f"repos/{os.environ['GITHUB_REPOSITORY']}/{path}"]
    if data is not None:
        argv += ["--method", method, "--input", "-"]
    return json.loads(
        command(*argv, payload=json.dumps(data) if data is not None else None)
    )


def release_list():
    repo = os.environ["GITHUB_REPOSITORY"]
    raw = command("gh", "api", "--paginate", f"repos/{repo}/releases?per_page=100")
    decoder = json.JSONDecoder()
    releases = []
    while raw := raw.lstrip():
        page, end = decoder.raw_decode(raw)
        releases.extend(page)
        raw = raw[end:]
    return releases


def latest_production(releases):
    production = (
        release
        for release in releases
        if not release["draft"] and not release["prerelease"]
    )
    return max(production, key=lambda release: release["published_at"], default=None)


def approved_commit(env, head):
    if (
        env.get("GITHUB_EVENT_NAME"),
        env.get("GITHUB_REF"),
        env.get("GITHUB_REF_PROTECTED"),
    ) != ("workflow_dispatch", "refs/heads/main", "true"):
        raise ReleaseError(
            "Release signing requires a manual dispatch on protected refs/heads/main."
        )
    sha = env.get("GITHUB_SHA", "")
    if not re.fullmatch(r"[0-9a-f]{40}", sha) or head != sha:
        raise ReleaseError(
            "Checked-out commit does not match the full SHA of the release dispatch."
        )
    return sha


def tag_name():
    version = re.search(
        r"^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+[1-9][0-9]*\s*$",
        Path("pubspec.yaml").read_text(),
        re.MULTILINE,
    )
    if not version:
        raise ReleaseError(
            "pubspec.yaml must contain a major.minor.patch+build version."
        )
    return f"v{version[1]}"


def tagged_commit(tag):
    ref = f"refs/tags/{tag}"
    raw = command("git", "ls-remote", "--tags", "origin", ref, f"{ref}^{{}}")
    refs = {name: sha for sha, name in (line.split() for line in raw.splitlines())}
    return refs.get(f"{ref}^{{}}", refs.get(ref))


def require_tag_commit(tag, sha, *, exists=False):
    target = tagged_commit(tag)
    if target != sha and (target is not None or exists):
        raise ReleaseError(
            f"Tag {tag} does not point to build commit {sha}. It will not be moved."
        )
    return target


def find_draft(tag, releases):
    matches = [release for release in releases if release["tag_name"] == tag]
    if any(not release["draft"] for release in matches):
        raise ReleaseError(
            f"Release {tag} is already public. Choose a new version in pubspec.yaml."
        )
    if len(matches) > 1:
        raise ReleaseError(
            f"More than one draft matches {tag}. Resolve the duplicate before retrying."
        )
    return matches[0] if matches else None


def get_draft(release_id, tag):
    release = api(f"releases/{release_id}")
    if not release["draft"] or release["tag_name"] != tag:
        raise ReleaseError(f"Release {tag} is no longer the expected draft. Stopping.")
    return release


def asset_for(release, name):
    matches = [asset for asset in release["assets"] if asset["name"] == name]
    if len(matches) > 1:
        raise ReleaseError(
            f"Release {release['tag_name']} contains multiple assets named {name}."
        )
    return matches[0] if matches else None


def is_uploaded(asset):
    if asset is None:
        return False
    state = asset["state"]
    if state == "uploaded" and asset["size"] > 0:
        return True
    if state == "starter" and asset["size"] == 0:
        return False
    raise ReleaseError(f"Unexpected asset state for {asset['name']}: {state}.")


def digest(path):
    with path.open("rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def download(release, asset, destination):
    destination.parent.mkdir(parents=True, exist_ok=True)
    with destination.open("wb") as file:
        subprocess.run(
            [
                "gh",
                "api",
                "-H",
                "Accept: application/octet-stream",
                f"repos/{os.environ['GITHUB_REPOSITORY']}/releases/assets/{asset['id']}",
            ],
            check=True,
            stdout=file,
        )
    if destination.stat().st_size != asset["size"]:
        raise ReleaseError(
            f"Downloaded {asset['name']} from {release['tag_name']} has the wrong size."
        )
    expected = asset.get("digest")
    if expected and expected != f"sha256:{digest(destination)}":
        raise ReleaseError(
            f"Downloaded {asset['name']} from {release['tag_name']} has the wrong digest."
        )


def android_tool(name):
    locations = Path(os.environ["ANDROID_HOME"], "build-tools").glob(f"*/{name}")
    tools = [
        path
        for path in locations
        if re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", path.parent.name)
    ]
    if not tools:
        raise ReleaseError(f"Android build tool {name} is missing.")
    return str(
        max(tools, key=lambda path: tuple(map(int, path.parent.name.split("."))))
    )


def verify_signature(apk, expected=SIGNER_SHA256):
    try:
        output = command(
            android_tool("apksigner"), "verify", "--verbose", "--print-certs", str(apk)
        )
    except subprocess.CalledProcessError as error:
        raise ReleaseError(
            f"Android signature verification failed for {apk.name}."
        ) from error
    count = re.findall(r"^Number of signers: ([0-9]+)$", output, re.MULTILINE)
    identities = re.findall(
        r"^(?:Signer #\d+|V(?:1|2|3\.0) Signer:) certificate SHA-256 digest: (.*)$",
        output,
        re.MULTILINE,
    )
    if (
        count != ["1"]
        or len(identities) != 1
        or not re.fullmatch(r"[a-fA-F0-9]{64}", identities[0])
    ):
        raise ReleaseError(
            f"Could not establish a single Android signing certificate for {apk.name}."
        )
    if identities[0].lower() != expected:
        raise ReleaseError(
            f"Android signing certificate SHA-256 does not match: {identities[0]}."
        )


def verify_bundle(bundle, expected=SIGNER_SHA256):
    """App bundles use JAR signing, which apksigner cannot check."""
    try:
        # jarsigner exits 0 for unsigned archives, so require its verdict too.
        verdict = command("jarsigner", "-J-Duser.language=en", "-verify", str(bundle))
        output = command(
            "keytool", "-J-Duser.language=en", "-printcert", "-jarfile", str(bundle)
        )
    except subprocess.CalledProcessError as error:
        raise ReleaseError(
            f"Bundle signature verification failed for {bundle.name}."
        ) from error
    identities = {
        match.replace(":", "").lower()
        for match in re.findall(r"^\s*SHA256: ([0-9A-F:]{95})$", output, re.MULTILINE)
    }
    # -strict would also reject the self-signed certificates Android requires.
    if (
        "jar verified." not in verdict
        or "unsigned entries" in verdict
        or identities != {expected}
    ):
        raise ReleaseError(
            f"{bundle.name} is not signed only by the expected certificate."
        )


def manifest(apk):
    try:
        output = command(android_tool("aapt2"), "dump", "badging", str(apk))
    except subprocess.CalledProcessError as error:
        raise ReleaseError(
            f"Could not read the Android manifest of {apk.name}."
        ) from error
    package = re.findall(
        r"^package: name='([^']+)' versionCode='([1-9][0-9]*)' versionName='([^']*)'",
        output,
        re.MULTILINE,
    )
    if len(package) != 1 or package[0][0] != APPLICATION_ID:
        raise ReleaseError(
            f"Could not verify {APPLICATION_ID} and its versionCode in {apk.name}."
        )
    _, code, version = package[0]
    return int(code), version


def check_version(candidate, releases, work_dir):
    previous = latest_production(releases)
    if previous is None:
        return
    tag = previous["tag_name"]
    try:
        asset = asset_for(previous, APK)
        if not is_uploaded(asset):
            raise ReleaseError(f"Missing uploaded {APK}.")
        path = work_dir / f"previous-{previous['id']}-{asset['id']}.apk"
        if not path.exists():
            download(previous, asset, path)
        previous_code, _ = manifest(path)
    except (ReleaseError, OSError, subprocess.CalledProcessError) as error:
        raise ReleaseError(
            f"Cannot verify versionCode of previous production release {tag}: {error}"
        ) from error
    if candidate <= previous_code:
        raise ReleaseError(
            f"APK versionCode {candidate} must be greater than {previous_code} in {tag}."
        )


def verify_provenance(apk, sha, *, bundle=None):
    repo = os.environ["GITHUB_REPOSITORY"]
    argv = [
        "gh",
        "attestation",
        "verify",
        str(apk),
        "-R",
        repo,
        "--signer-workflow",
        f"{repo}/.github/workflows/release.yml",
        "--source-ref",
        "refs/heads/main",
        "--source-digest",
        sha,
    ]
    if bundle is not None:
        argv += ["--bundle", str(bundle)]
    command(*argv)


def release_notes(sha):
    return (
        "## Verify the Android APK\n\n"
        "```sh\n"
        "gh attestation verify app-release.apk \\\n"
        "  -R richizo/littup \\\n"
        "  --signer-workflow richizo/littup/.github/workflows/release.yml \\\n"
        f"  --source-digest {sha}\n"
        "```\n"
    )


def prepare(tag, sha, work_dir):
    draft = find_draft(tag, release_list())
    require_tag_commit(tag, sha, exists=draft is not None)
    has_apk = has_bundle = False
    if draft is not None:
        apk = asset_for(draft, APK)
        bundle = asset_for(draft, BUNDLE)
        has_apk, has_bundle = is_uploaded(apk), is_uploaded(bundle)
        if has_bundle and not has_apk:
            raise ReleaseError(
                "Draft has an attestation bundle without an APK. Restore the matching APK before retrying."
            )
        for asset, exists in ((apk, has_apk), (bundle, has_bundle)):
            if exists:
                download(draft, asset, OUTPUT / asset["name"])
    state = {
        "tag": tag,
        "sha": sha,
        "draft_id": draft["id"] if draft else None,
        "has_apk": has_apk,
        "has_bundle": has_bundle,
    }
    (work_dir / "state.json").write_text(json.dumps(state))
    with open(os.environ["GITHUB_OUTPUT"], "a") as outputs:
        for key in ("has_apk", "has_bundle"):
            print(f"{key}={str(state[key]).lower()}", file=outputs)


def verify_candidate(state, work_dir, releases):
    apk = OUTPUT / APK
    verify_signature(apk)
    code, version = manifest(apk)
    if f"v{version}" != state["tag"]:
        raise ReleaseError(f"APK versionName {version} does not match {state['tag']}.")
    check_version(code, releases, work_dir)
    if state["has_apk"]:
        # A partial attempt already registered this APK before attaching it.
        bundle = OUTPUT / BUNDLE if state["has_bundle"] else None
        verify_provenance(apk, state["sha"], bundle=bundle)


def attach_assets(release_id, tag, paths):
    for path in paths:
        draft = get_draft(release_id, tag)
        existing = asset_for(draft, path.name)
        if is_uploaded(existing):
            continue
        if existing is not None:
            subprocess.run(
                [
                    "gh",
                    "api",
                    "--method",
                    "DELETE",
                    f"repos/{os.environ['GITHUB_REPOSITORY']}/releases/assets/{existing['id']}",
                ],
                check=True,
            )
        command(
            "gh",
            "release",
            "upload",
            tag,
            str(path),
            "-R",
            os.environ["GITHUB_REPOSITORY"],
        )


def verify_uploaded(release_id, tag, paths, work_dir):
    draft = get_draft(release_id, tag)
    for path in paths:
        asset = asset_for(draft, path.name)
        if not is_uploaded(asset):
            raise ReleaseError(f"Draft {tag} is missing uploaded {path.name}.")
        actual = work_dir / "uploaded" / path.name
        download(draft, asset, actual)
        if digest(actual) != digest(path):
            raise ReleaseError(f"Draft {tag} contains different bytes for {path.name}.")


def stage(state, work_dir, *, publish):
    tag, sha = state["tag"], state["sha"]
    releases = release_list()
    draft = find_draft(tag, releases)
    if state["draft_id"] != (draft["id"] if draft else None):
        raise ReleaseError(
            f"Draft for {tag} changed during the build. Retry from the same run."
        )
    apk, bundle = OUTPUT / APK, OUTPUT / BUNDLE
    verify_candidate(state, work_dir, releases)
    verify_provenance(apk, sha, bundle=bundle)

    if not require_tag_commit(tag, sha, exists=draft is not None):
        api("git/refs", method="POST", data={"ref": f"refs/tags/{tag}", "sha": sha})
    require_tag_commit(tag, sha, exists=True)

    if draft is None:
        generated = api(
            "releases/generate-notes",
            method="POST",
            data={"tag_name": tag, "target_commitish": sha},
        )
        draft = api(
            "releases",
            method="POST",
            data={
                "tag_name": tag,
                "target_commitish": sha,
                "name": f"littup {tag}",
                "draft": True,
                "prerelease": False,
                "body": f"{generated['body']}\n\n{release_notes(sha)}",
            },
        )

    release_id = draft["id"]
    paths = (apk, bundle)
    attach_assets(release_id, tag, paths)
    verified_draft = get_draft(release_id, tag)
    verify_uploaded(release_id, tag, paths, work_dir)
    if release_notes(sha).strip() not in verified_draft["body"]:
        raise ReleaseError(
            f"Draft {tag} is missing its verification command for {sha}. Restore it before publishing."
        )

    if publish:
        # Check again in case another production release was published during the upload.
        code, _ = manifest(apk)
        check_version(code, release_list(), work_dir)
        require_tag_commit(tag, sha, exists=True)
        get_draft(release_id, tag)
        api(
            f"releases/{release_id}",
            method="PATCH",
            data={"draft": False, "make_latest": "true"},
        )
        print(f"Published {tag}.")
    else:
        print(f"Verified draft {tag} is ready for manual review.")


def main(action):
    sha = approved_commit(os.environ, command("git", "rev-parse", "HEAD").strip())
    work_dir = Path(os.environ["RUNNER_TEMP"], "android-release")
    work_dir.mkdir(parents=True, exist_ok=True)
    if action == "prepare":
        prepare(tag_name(), sha, work_dir)
        return
    if action == "verify-bundle":
        verify_bundle(AAB)
        return
    state = json.loads((work_dir / "state.json").read_text())
    if state["sha"] != sha:
        raise ReleaseError("Release state and checked-out commit do not match.")
    if action == "verify":
        verify_candidate(state, work_dir, release_list())
    elif action == "stage":
        stage(state, work_dir, publish=os.environ["PUBLISH_RELEASE"] == "true")
    else:
        raise ReleaseError(f"Unknown release action: {action}.")


if __name__ == "__main__":
    try:
        main(sys.argv[1])
    except (ReleaseError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"Android release stopped: {error}")
