#!/usr/bin/env python3
"""Upload App Store screenshots from docs/store/ios to the app's editable App Store version.

  asc-screenshots.py <bundle-id> <version> [--dir docs/store/ios] [--locale en-US] [--dry-run]

  env: ASC_KEY_PATH, ASC_KEY_ID, ASC_ISSUER_ID

Opens <version> on the App Store (creating it if no version is editable; an editable version with
another number is renamed), then, per screen size below, replaces that size's screenshots with the
matching files, in file-name order. Sizes with no files are left alone. A version waiting for review
or later can't change its screenshots, so the script stops if <version> is past editing.
Never prints keys.
"""
import argparse
import hashlib
import importlib.util
import os
import sys
import time
import urllib.request

_spec = importlib.util.spec_from_file_location(
    "asc_submit", os.path.join(os.path.dirname(os.path.abspath(__file__)), "asc-submit.py"))
asc_submit = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(asc_submit)
rel = asc_submit.rel

# App Store Connect display type -> file-name prefixes in docs/store/ios (the golden tests'
# names). The Duo slot takes the inner screen, upright and sideways.
SETS = {
    "APP_IPHONE_67": ("iphone-",),
    "APP_IPAD_PRO_3GEN_129": ("ipad-",),
    "APP_IPHONE_DUO": ("duo-inner-",),
}


def editable_version(asc, app, version):
    versions = asc.get(f"/v1/apps/{app}/appStoreVersions", **{"filter[platform]": "IOS", "limit": 50})["data"]
    for v in versions:
        if v["attributes"]["versionString"] == version and asc_submit.state(v) not in asc_submit.EDITABLE:
            raise SystemExit(f"{version} is {asc_submit.state(v)}; its screenshots can't change now")
    for v in versions:
        if asc_submit.state(v) in asc_submit.EDITABLE:
            if v["attributes"]["versionString"] != version:
                print(f"renaming editable version {v['attributes']['versionString']} to {version}")
                asc.patch("appStoreVersions", v["id"], {"versionString": version})
            return v["id"]
    print(f"creating App Store version {version}")
    return asc.post("appStoreVersions", {"platform": "IOS", "versionString": version},
                    {"app": rel("apps", app)})["id"]


def upload(asc, set_id, path):
    data = open(path, "rb").read()
    shot = asc.post("appScreenshots", {"fileName": os.path.basename(path), "fileSize": len(data)},
                    {"appScreenshotSet": rel("appScreenshotSets", set_id)})
    for op in shot["attributes"]["uploadOperations"]:
        chunk = data[op["offset"]:op["offset"] + op["length"]]
        headers = {h["name"]: h["value"] for h in op.get("requestHeaders", [])}
        req = urllib.request.Request(op["url"], data=chunk, method=op["method"], headers=headers)
        with urllib.request.urlopen(req, timeout=120) as r:
            if r.status >= 300:
                raise RuntimeError(f"upload of {path} returned {r.status}")
    asc.patch("appScreenshots", shot["id"], {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()})
    return shot["id"]


def wait_processed(asc, ids, minutes=10):
    deadline, pending = time.time() + minutes * 60, set(ids)
    failed = {}
    while pending and time.time() < deadline:
        for i in list(pending):
            a = asc.get(f"/v1/appScreenshots/{i}")["data"]["attributes"]
            st = (a.get("assetDeliveryState") or {})
            if st.get("state") == "COMPLETE":
                pending.discard(i)
            elif st.get("state") == "FAILED":
                pending.discard(i)
                failed[a["fileName"]] = "; ".join(e.get("description", e.get("code", "")) for e in st.get("errors", []))
        if pending:
            time.sleep(5)
    return pending, failed


def main():
    p = argparse.ArgumentParser()
    p.add_argument("bundle_id")
    p.add_argument("version")
    p.add_argument("--dir", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "docs", "store", "ios"))
    p.add_argument("--locale", default="en-US")
    p.add_argument("--dry-run", action="store_true")
    args = p.parse_args()

    files = sorted(f for f in os.listdir(args.dir) if f.endswith(".png"))
    plan = {t: [f for f in files if f.startswith(prefixes)] for t, prefixes in SETS.items()}
    for t, fs in plan.items():
        print(f"{t}: {', '.join(fs) or '(none, left alone)'}")
    if args.dry_run:
        return

    asc = asc_submit.Asc()
    app = asc_submit.app_id(asc, args.bundle_id)
    version = editable_version(asc, app, args.version)
    locs = asc.get(f"/v1/appStoreVersions/{version}/appStoreVersionLocalizations")["data"]
    loc = next((l["id"] for l in locs if l["attributes"]["locale"] == args.locale), None)
    if not loc:
        raise SystemExit(f"version {args.version} has no {args.locale} localization")
    sets = {s["attributes"]["screenshotDisplayType"]: s for s in
            asc.get(f"/v1/appStoreVersionLocalizations/{loc}/appScreenshotSets", include="appScreenshots")["data"]}

    failures = {}
    for display, fs in plan.items():
        if not fs:
            continue
        s = sets.get(display)
        if s:
            for old in s["relationships"]["appScreenshots"]["data"]:
                asc.call("DELETE", f"/v1/appScreenshots/{old['id']}")
            set_id = s["id"]
        else:
            set_id = asc.post("appScreenshotSets", {"screenshotDisplayType": display},
                              {"appStoreVersionLocalization": rel("appStoreVersionLocalizations", loc)})["id"]
        ids = [upload(asc, set_id, os.path.join(args.dir, f)) for f in fs]
        asc.call("PATCH", f"/v1/appScreenshotSets/{set_id}/relationships/appScreenshots",
                 body={"data": [{"type": "appScreenshots", "id": i} for i in ids]})
        pending, failed = wait_processed(asc, ids)
        failures.update(failed)
        print(f"{display}: {len(ids) - len(failed) - len(pending)} processed, {len(failed)} failed, {len(pending)} still processing")
    for name, why in failures.items():
        print(f"  {name} failed: {why}")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
