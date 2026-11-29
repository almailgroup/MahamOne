#!/usr/bin/env python3
"""The team's signing certificates in App Store Connect, and (only when
asked) the development certificates earlier CI builds made.

Each TestFlight run signs its archive on a fresh Mac, so Xcode makes a new
Apple Development certificate there; its private key goes with the machine,
so nobody can sign with it afterwards. Apple allows a few at a time: once the
limit is reached, archiving fails with "Your account has reached the maximum
number of certificates". With REVOKE=true this revokes the development
certificates made on GitHub's Macs (named after the runner, "Mac-<digits>…"),
and nothing else: a certificate made on anyone's own Mac or any distribution
certificate is left alone.

Reads KEY_ID, ISSUER_ID and AUTH_KEY_PATH (and REVOKE) from the environment.
Prints each certificate's type, name and expiry; nothing secret.
"""
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request

import jwt

API = "https://api.appstoreconnect.apple.com/v1"
CI_NAME = re.compile(r"^Mac-\d{6,}")
DEVELOPMENT = {"DEVELOPMENT", "IOS_DEVELOPMENT"}


def call(path: str, token: str, method: str = "GET") -> tuple[int, dict]:
    request = urllib.request.Request(f"{API}{path}", method=method, headers={"Authorization": f"Bearer {token}"})
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            body = response.read()
            return response.status, (json.loads(body) if body else {})
    except urllib.error.HTTPError as failure:
        try:
            return failure.code, json.load(failure)
        except (ValueError, json.JSONDecodeError):
            return failure.code, {}


def main() -> int:
    key_id = os.environ["KEY_ID"]
    issuer = os.environ["ISSUER_ID"]
    with open(os.environ["AUTH_KEY_PATH"], encoding="utf-8") as f:
        private_key = f.read()
    now = int(time.time())
    token = jwt.encode(
        {"iss": issuer, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"},
        private_key, algorithm="ES256", headers={"kid": key_id, "typ": "JWT"})
    status, body = call("/certificates?limit=200", token)
    if status != 200:
        print(f"::error::App Store Connect answered {status} when listing certificates.")
        return 1
    revoke = os.environ.get("REVOKE", "").lower() == "true"
    made_by_ci = []
    for item in body.get("data", []):
        attributes = item.get("attributes", {})
        kind = attributes.get("certificateType", "")
        name = attributes.get("displayName") or attributes.get("name") or ""
        expires = (attributes.get("expirationDate") or "")[:10]
        ci = kind in DEVELOPMENT and bool(CI_NAME.match(name))
        print(f"{kind:<22} {name:<40} expires {expires}{'  (made by CI)' if ci else ''}")
        if ci:
            made_by_ci.append((item["id"], name))
    print(f"{len(body.get('data', []))} certificates, {len(made_by_ci)} made by CI builds.")
    if not revoke:
        return 0
    failed = 0
    for cert_id, name in made_by_ci:
        status, _ = call(f"/certificates/{cert_id}", token, method="DELETE")
        print(f"revoked {name}" if status in (200, 204) else f"::warning::could not revoke {name} ({status})")
        failed += status not in (200, 204)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
