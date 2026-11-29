"""Build a TelnyxWebRTC release for one WebRTC milestone and open a release PR.

Based on the release script by Stasel (https://github.com/stasel/WebRTC), BSD-3 License.

Unlike upstream, releases are never automatic: the milestone is always given explicitly,
so the Telnyx SDK only moves to a new WebRTC version on purpose.

Usage (from the repository root):
    GITHUB_TOKEN=... MILESTONE=150 python scripts/release.py

Environment:
    MILESTONE       WebRTC/Chromium milestone to build, e.g. 150 (required)
    RELEASE_VERSION Release tag, defaults to "<MILESTONE>.0.0". Use e.g. 150.0.1 to
                    rebuild the same milestone.
    MACOS, MAC_CATALYST  "true" to also build those slices (default: iOS only)
"""

import os
import re
import json
import subprocess
import requests
from dataclasses import dataclass

GITHUB_TOKEN = os.environ.get("GITHUB_TOKEN")
GITHUB_REPO = os.environ.get("GITHUB_REPOSITORY", "team-telnyx/ios-webrtc-library")
FRAMEWORK_NAME = os.environ.get("FRAMEWORK_NAME", "TelnyxWebRTC")
PODSPEC = "Telnyx-WebRTC-lib.podspec"
BASE_BRANCH = "main"
# Seconds without a response before a request fails (per connect/read, not total).
API_TIMEOUT = 60
UPLOAD_TIMEOUT = 600
VERSION_PATTERN = re.compile(r"[0-9]+\.[0-9]+\.[0-9]+")


@dataclass
class Release:
    milestone: int
    version: str
    branch: str


@dataclass
class BuildMetadata:
    filename: str
    checksum: str
    commit: str
    branch: str
    dsym: str


def fail(message):
    print(f"❌ {message}", flush=True)
    os._exit(os.EX_SOFTWARE)


def parseMilestone(milestoneInput):
    """MILESTONE must be a plain number, e.g. "150"."""
    milestoneInput = (milestoneInput or "").strip()
    if not milestoneInput.isascii() or not milestoneInput.isdigit():
        raise ValueError("MILESTONE must be a milestone number, e.g. MILESTONE=150")
    return int(milestoneInput)


def parseReleaseVersion(versionInput, milestone):
    """RELEASE_VERSION must be <milestone>.<minor>.<patch>, e.g. 150.0.1; defaults to <milestone>.0.0.

    It names the git branch, tag and commit, so anything else (including shell
    metacharacters) is rejected before any build or API work.
    """
    version = (versionInput or "").strip() or f"{milestone}.0.0"
    if not VERSION_PATTERN.fullmatch(version):
        raise ValueError(f"RELEASE_VERSION must look like {milestone}.0.1, got: {version!r}")
    if int(version.split(".")[0]) != milestone:
        raise ValueError(f"RELEASE_VERSION {version} does not match milestone M{milestone}")
    return version


def run(args):
    """Runs a command without a shell; returns True on success."""
    return subprocess.run(args).returncode == 0


def getRelease(milestone, version):
    """Resolve the WebRTC branch head for a milestone from the Chromium Dashboard."""
    response = requests.get("https://chromiumdash.appspot.com/fetch_milestones", params={"mstone": milestone}, timeout=API_TIMEOUT)
    response.raise_for_status()
    milestones = response.json()
    if not milestones or not milestones[0].get("webrtc_branch"):
        fail(f"No WebRTC branch found for milestone M{milestone}")
    branch = "branch-heads/" + milestones[0]["webrtc_branch"]
    return Release(milestone=milestone, version=version, branch=branch)


def githubHeaders():
    return {'accept': 'application/vnd.github.v3+json', 'Authorization': f'token {GITHUB_TOKEN}'}


def releaseExists(version):
    response = requests.get(f"https://api.github.com/repos/{GITHUB_REPO}/releases/tags/{version}", headers=githubHeaders(), timeout=API_TIMEOUT)
    return response.status_code == requests.codes.ok


def buildWebRTC(branch):
    os.environ["BRANCH"] = branch
    os.environ["IOS"] = "true"
    os.environ.setdefault("MACOS", "false")
    os.environ.setdefault("MAC_CATALYST", "false")
    return run(["sh", "scripts/build.sh"])


def getBuildMetadata(outputDir):
    with open(f"{outputDir}/metadata.json", 'r') as f:
        jsonData = json.loads(f.read())
        return BuildMetadata(filename=jsonData['file'], checksum=jsonData['checksum'], commit=jsonData['commit'], branch=jsonData['branch'], dsym=jsonData['dsym'])


def createReleaseDraft(release, buildMetadata):
    body = f"{FRAMEWORK_NAME} built from Google WebRTC M{release.milestone}.\n\n"
    body += f"Release notes: https://webrtc.googlesource.com/src.git/+log/refs/{buildMetadata.branch}/\n"
    body += f"WebRTC Branch: [{buildMetadata.branch}](https://chromium.googlesource.com/external/webrtc/+log/{buildMetadata.branch})\n"
    body += f"WebRTC Commit: `{buildMetadata.commit}`\n"
    body += f"SHA 256 checksum: `{buildMetadata.checksum}`"

    fields = {
        'name': f'M{release.milestone}' if release.version == f"{release.milestone}.0.0" else release.version,
        'tag_name': release.version,
        'target_commitish': BASE_BRANCH,
        'draft': True,
        'body': body
    }
    response = requests.post(f"https://api.github.com/repos/{GITHUB_REPO}/releases", json=fields, headers=githubHeaders(), timeout=API_TIMEOUT)
    if response.status_code != requests.codes.created:
        print(response.json())
        fail("Failed creating release draft")
    return response.json()


def uploadReleaseAsset(url, assetLocalPath, assetName):
    url = url.replace(u'{?name,label}', '')
    size = os.stat(assetLocalPath).st_size
    params = {'name': assetName}
    headers = {'Authorization': f'token {GITHUB_TOKEN}', 'Content-Length': str(size), 'Content-Type': 'Application/zip'}
    with open(assetLocalPath, 'rb') as fileToUpload:
        response = requests.post(url, params=params, data=fileToUpload, headers=headers, timeout=UPLOAD_TIMEOUT)
    success = response.status_code == requests.codes.created
    if not success:
        print(response)
    return success


def createPullRequest(release, head):
    body = {
        'title': f'Release {release.version} (WebRTC M{release.milestone})',
        'head': head,
        'base': BASE_BRANCH,
        'body': f'Updated Package.swift and {PODSPEC} for release {release.version} (WebRTC M{release.milestone}).\n\n'
                f'Merge this PR **before** publishing the draft release: publishing creates the {release.version} tag on main, '
                f'and SPM reads Package.swift (URL and checksum) from that tag.'
    }
    response = requests.post(f"https://api.github.com/repos/{GITHUB_REPO}/pulls", json=body, headers=githubHeaders(), timeout=API_TIMEOUT)
    success = response.status_code == requests.codes.created
    if not success:
        print(response)
    return success


def updateFile(path, replacements):
    with open(path, 'r') as f:
        content = f.read()
    for pattern, replacement in replacements:
        content, count = re.subn(pattern, replacement, content)
        if count == 0:
            fail(f"Pattern {pattern!r} not found in {path}")
    with open(path, 'w') as f:
        f.write(content)


def updatePackageFiles(release, buildMetadata):
    assetPath = f"{release.version}/{FRAMEWORK_NAME}-M{release.milestone}.xcframework.zip"
    urlPattern = rf"[0-9]+\.[0-9]+\.[0-9]+/{FRAMEWORK_NAME}-M[0-9]+\.xcframework\.zip"
    updateFile("Package.swift", [
        (urlPattern, assetPath),
        (r'checksum: "[0-9a-f]+"', f'checksum: "{buildMetadata.checksum}"'),
    ])
    updateFile(PODSPEC, [
        (urlPattern, assetPath),
        (r'spec\.version(\s+)= "[0-9]+\.[0-9]+\.[0-9]+"', rf'spec.version\1= "{release.version}"'),
    ])
    updateFile("README.md", [
        (r'\.upToNextMajor\(from: "[0-9]+\.[0-9]+\.[0-9]+"\)', f'.upToNextMajor(from: "{release.version}")'),
        (r"pod 'Telnyx-WebRTC-lib', '~> [0-9]+\.[0-9]+\.[0-9]+'", f"pod 'Telnyx-WebRTC-lib', '~> {release.version}'"),
    ])


if __name__ == "__main__":
    if not GITHUB_TOKEN:
        fail("GITHUB_TOKEN environment variable is not provided")

    try:
        milestone = parseMilestone(os.environ.get("MILESTONE"))
        version = parseReleaseVersion(os.environ.get("RELEASE_VERSION"), milestone)
    except ValueError as error:
        fail(str(error))

    print(f"➡️ Resolving WebRTC branch for M{milestone}...")
    release = getRelease(milestone, version)
    print(f"✅ {release}\n")

    if releaseExists(release.version):
        fail(f"Release {release.version} already exists. Set RELEASE_VERSION (e.g. {milestone}.0.1) to rebuild.")

    # Build WebRTC Frameworks (build.sh fails if the namespace verification fails)
    print("➡️ Building WebRTC Library...")
    if not buildWebRTC(release.branch):
        fail("WebRTC Build Failed")
    print("✅ WebRTC build successful\n")

    # Get metadata build file - it has all the information needed about the build
    outputDir = "./out"
    buildMetadata = getBuildMetadata(outputDir)
    print(buildMetadata)

    print("➡️ Creating new release draft...")
    githubReleaseDraft = createReleaseDraft(release, buildMetadata)

    print("➡️ Uploading assets to github...")
    uploadURL = githubReleaseDraft['upload_url']
    uploadResultFramework = uploadReleaseAsset(
        uploadURL,
        os.path.join(outputDir, buildMetadata.filename),
        f"{FRAMEWORK_NAME}-M{release.milestone}.xcframework.zip"
    )
    uploadResultdSYM = uploadReleaseAsset(
        uploadURL,
        os.path.join(outputDir, buildMetadata.dsym),
        f"{FRAMEWORK_NAME}-M{release.milestone}-dSYM.zip"
    )
    if not uploadResultFramework or not uploadResultdSYM:
        fail("Failed uploading asset to github")
    print(f"✅ Successfully created new draft release in github: {githubReleaseDraft['html_url']}")

    print("➡️ Creating local branch...")
    releaseBranch = f'release-{release.version}'
    if not run(["git", "checkout", "-b", releaseBranch]):
        fail(f"Failed creating branch {releaseBranch}")

    print("➡️ Applying code changes...")
    updatePackageFiles(release, buildMetadata)

    print("➡️ Committing and pushing code to remote...")
    if not run(["git", "add", "Package.swift", PODSPEC, "README.md"]):
        fail("Failed staging release files")
    if not run(["git", "commit", "-m", f"Release {release.version} (WebRTC M{release.milestone})"]):
        fail("Failed committing release files")
    if not run(["git", "push", "origin", releaseBranch]):
        fail("Failed pushing release branch")

    print("➡️ Creating pull request...")
    if not createPullRequest(release, releaseBranch):
        fail("Failed creating pull request in github")

    print("✅ Done. Merge the PR first, then publish the draft release: the tag is created on main at publish time.")
