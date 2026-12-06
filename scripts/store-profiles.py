#!/usr/bin/env python3
"""App Store signing for an archive without Xcode's Apple account: prints the ExportOptions lines that sign it with the
Mac's own Apple Distribution certificate.

  python3 scripts/store-profiles.py <path to .xcarchive>

For every bundle in the archive (the app and its extensions) it finds an active App Store profile that holds that
certificate, or makes one, through the App Store Connect API (`asc.py`). It installs the profile where Xcode looks
for it and prints `signingCertificate` and `provisioningProfiles` as plist lines for `testflight.sh`'s ExportOptions.
Why: Xcode's account is read from a part of the Keychain that is closed while the screen is locked, and a signing run
then makes Xcode drop the account (docs/SHARED.md → Apple Developer Program). The certificate's key lives in the login
Keychain, which stays open. Nothing secret is printed: profile ids and the certificate's SHA-1 are public facts.
"""
import base64
import datetime
import glob
import hashlib
import os
import plistlib
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asc  # noqa: E402

PROFILES_DIR = os.path.expanduser("~/Library/Developer/Xcode/UserData/Provisioning Profiles")


def fail(message):
    print(message, file=sys.stderr)
    sys.exit(1)


def call(method, path, body=None):
    status, answer = asc.request(method, path, body)
    if not 200 <= status < 300:
        errors = (answer or {}).get("errors") or [{}]
        fail(f"App Store Connect refused {method.upper()} {path.split('?')[0]} ({status}): "
             f"{errors[0].get('detail') or errors[0].get('title') or 'no detail'}")
    return answer or {}


def bundle_ids(archive):
    """The app's bundle id and its extensions', read from the archive."""
    apps = glob.glob(os.path.join(archive, "Products", "Applications", "*.app"))
    if len(apps) != 1:
        fail(f"Expected one app in {archive}/Products/Applications, found {len(apps)}.")
    bundles = [apps[0]] + sorted(glob.glob(os.path.join(apps[0], "PlugIns", "*.appex"))) \
        + sorted(glob.glob(os.path.join(apps[0], "Extensions", "*.appex")))
    ids = []
    for bundle in bundles:
        with open(os.path.join(bundle, "Info.plist"), "rb") as f:
            ids.append(plistlib.load(f)["CFBundleIdentifier"])
    return ids


def local_distribution_hashes():
    """SHA-1s of the valid Apple Distribution identities (certificate with its private key) in the Keychain."""
    out = subprocess.run(["security", "find-identity", "-v", "-p", "codesigning"],
                         capture_output=True, text=True, check=True).stdout
    return {line.split()[1].upper() for line in out.splitlines()
            if '"Apple Distribution:' in line and len(line.split()) > 2}


def certificate():
    """The newest distribution certificate in the team that this Mac holds the key for: (id, SHA-1)."""
    local = local_distribution_hashes()
    if not local:
        fail("No Apple Distribution certificate with its key on this Mac. The owner makes one once: Xcode → Settings → "
             "Accounts → the team → Manage Certificates → + → Apple Distribution.")
    now = datetime.datetime.now(datetime.timezone.utc)
    found = []
    for cert in call("get", "/v1/certificates?filter[certificateType]=DISTRIBUTION"
                            "&fields[certificates]=certificateContent,expirationDate&limit=50")["data"]:
        sha1 = hashlib.sha1(base64.b64decode(cert["attributes"]["certificateContent"])).hexdigest().upper()
        expires = datetime.datetime.fromisoformat(cert["attributes"]["expirationDate"])
        if sha1 in local and expires > now:
            found.append((expires, cert["id"], sha1))
    if not found:
        fail("The Mac's Apple Distribution certificate is not (or no longer) in the team's certificates.")
    _, cert_id, sha1 = max(found)
    return cert_id, sha1


def profiles_for(cert_id):
    """Active App Store profiles holding the certificate, by bundle id resource: {bundleId id: (uuid, content)}."""
    answer = call("get", "/v1/profiles?filter[profileType]=IOS_APP_STORE&filter[profileState]=ACTIVE"
                         "&include=bundleId,certificates&fields[profiles]=uuid,profileContent,bundleId,certificates"
                         "&limit=200")
    found = {}
    for profile in answer["data"]:
        links = profile["relationships"]
        if any(c["id"] == cert_id for c in links["certificates"]["data"] or []):
            found[links["bundleId"]["data"]["id"]] = (profile["attributes"]["uuid"],
                                                      profile["attributes"]["profileContent"])
    return found


def bundle_resource(identifier):
    answer = call("get", f"/v1/bundleIds?filter[identifier]={identifier}&fields[bundleIds]=identifier&limit=200")
    match = [b["id"] for b in answer["data"] if b["attributes"]["identifier"] == identifier]
    if not match:
        fail(f"{identifier} is not registered with Apple yet. Register it once with an export-only run of the old kind "
             "(Xcode's account, screen unlocked): docs/SHARED.md → Apple Developer Program.")
    return match[0]


def make_profile(identifier, bundle_id, cert_id):
    name = f"{identifier} store {datetime.date.today().isoformat()}"
    body = {"data": {"type": "profiles", "attributes": {"name": name, "profileType": "IOS_APP_STORE"},
                     "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundle_id}},
                                       "certificates": {"data": [{"type": "certificates", "id": cert_id}]}}}}
    made = call("post", "/v1/profiles", body)["data"]["attributes"]
    print(f"Made the App Store profile \"{name}\".", file=sys.stderr)
    return made["uuid"], made["profileContent"]


def install(uuid, content):
    os.makedirs(PROFILES_DIR, exist_ok=True)
    path = os.path.join(PROFILES_DIR, f"{uuid}.mobileprovision")
    if not os.path.exists(path):
        with open(path, "wb") as f:
            f.write(base64.b64decode(content))


def main(argv):
    if len(argv) != 2 or not argv[1].endswith(".xcarchive"):
        print(__doc__, file=sys.stderr)
        return 2
    identifiers = bundle_ids(argv[1])
    cert_id, sha1 = certificate()
    existing = profiles_for(cert_id)
    lines = [f"\t<key>signingCertificate</key><string>{sha1}</string>", "\t<key>provisioningProfiles</key><dict>"]
    for identifier in identifiers:
        bundle_id = bundle_resource(identifier)
        uuid, content = existing.get(bundle_id) or make_profile(identifier, bundle_id, cert_id)
        install(uuid, content)
        lines.append(f"\t\t<key>{identifier}</key><string>{uuid}</string>")
    lines.append("\t</dict>")
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
