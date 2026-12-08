#!/usr/bin/env python3
"""Revokes the development certificates that earlier runs of this workflow
made, and no other certificate.

Each TestFlight run signs its archive on a fresh Mac, where Xcode makes a new
Apple Development certificate through the App Store Connect key; its private
key goes with the machine, so nobody can sign with it afterwards. Apple allows
a few at a time: once the limit is reached, archiving fails with "Your account
has reached the maximum number of certificates".

A certificate counts as this workflow's only when Apple issued it while one
of this workflow's own signing jobs was running, by GitHub's record of the
job's start and end (Apple dates a certificate, its notBefore, ten minutes
before it issues it). Certificates made at any other time (on
someone's Mac, by another project's builds) are left alone, as is every
distribution certificate.

Reads KEY_ID, ISSUER_ID and AUTH_KEY_PATH (Apple), GITHUB_TOKEN,
GITHUB_REPOSITORY and GITHUB_API_URL (GitHub), and REVOKE ("true" to revoke;
otherwise it only says what it would do). It prints no names: only counts,
dates and run numbers.
"""
import base64
import datetime as dt
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

APPLE = "https://api.appstoreconnect.apple.com/v1"
DEVELOPMENT = {"DEVELOPMENT", "IOS_DEVELOPMENT"}
WORKFLOW = "testflight.yml"
# Apple dates a certificate ten minutes before it issues it: the ones this
# workflow's runs made read 9 to 10 minutes before each archive started.
BACKDATED = dt.timedelta(minutes=10)
# Apple's clock and GitHub's may differ a little.
MARGIN = dt.timedelta(minutes=4)


def request(url: str, headers: dict, method: str = "GET") -> tuple[int, dict]:
    """Status and body; status 0 when Apple couldn't be reached (tried twice)."""
    for attempt in range(2):
        req = urllib.request.Request(url, method=method, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=30) as response:
                body = response.read()
                return response.status, (json.loads(body) if body else {})
        except urllib.error.HTTPError as failure:
            try:
                return failure.code, json.load(failure)
            except ValueError:
                return failure.code, {}
        except (TimeoutError, urllib.error.URLError, OSError) as failure:
            print(f"Apple didn't answer ({failure.__class__.__name__}); " + ("trying again." if attempt == 0 else "giving up."))
            if attempt == 0:
                time.sleep(5)
    return 0, {}


def when(text: str | None) -> dt.datetime | None:
    if not text:
        return None
    return dt.datetime.fromisoformat(text.replace("Z", "+00:00")).astimezone(dt.timezone.utc)


def issued(content: str | None) -> dt.datetime | None:
    """The certificate's notBefore, from its DER content."""
    if not content:
        return None
    from cryptography import x509

    cert = x509.load_der_x509_certificate(base64.b64decode(content))
    return cert.not_valid_before_utc


def job_windows(now: dt.datetime) -> list[tuple[dt.datetime, dt.datetime, str]]:
    """When each job of this workflow ran (every run and attempt), by GitHub."""
    api = os.environ.get("GITHUB_API_URL", "https://api.github.com")
    repo = os.environ["GITHUB_REPOSITORY"]
    headers = {"Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28"}
    if os.environ.get("GITHUB_TOKEN"):
        headers["Authorization"] = f"Bearer {os.environ['GITHUB_TOKEN']}"
    windows = []
    page = 1
    while True:
        status, body = request(f"{api}/repos/{repo}/actions/workflows/{WORKFLOW}/runs?per_page=100&page={page}", headers)
        if status != 200:
            raise RuntimeError(f"GitHub answered {status} when listing this workflow's runs.")
        runs = body.get("workflow_runs", [])
        for run in runs:
            jobs_page = 1
            while True:
                status, jobs = request(
                    f"{api}/repos/{repo}/actions/runs/{run['id']}/jobs?filter=all&per_page=100&page={jobs_page}", headers)
                if status != 200:
                    raise RuntimeError(f"GitHub answered {status} when listing the jobs of run {run['run_number']}.")
                for job in jobs.get("jobs", []):
                    # Only the job that signs (the one with the Archive step).
                    if not any(step.get("name") == "Archive" for step in job.get("steps", [])):
                        continue
                    start = when(job.get("started_at"))
                    if start is None:
                        continue
                    end = when(job.get("completed_at")) or now
                    windows.append((start - MARGIN, end + MARGIN, f"{run['run_number']}.{job.get('run_attempt', 1)}"))
                if len(jobs.get("jobs", [])) < 100:
                    break
                jobs_page += 1
        if len(runs) < 100:
            break
        page += 1
    return windows


def made_by(stamp: dt.datetime, windows) -> str | None:
    return next((label for start, end, label in windows if start <= stamp <= end), None)


def main() -> int:
    import jwt

    key_id = os.environ["KEY_ID"]
    issuer = os.environ["ISSUER_ID"]
    with open(os.environ["AUTH_KEY_PATH"], encoding="utf-8") as f:
        private_key = f.read()
    now = int(time.time())
    token = jwt.encode(
        {"iss": issuer, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"},
        private_key, algorithm="ES256", headers={"kid": key_id, "typ": "JWT"})
    apple = {"Authorization": f"Bearer {token}"}
    fields = urllib.parse.quote("certificateType,certificateContent,expirationDate")
    status, body = request(f"{APPLE}/certificates?limit=200&fields[certificates]={fields}", apple)
    if status == 0:
        print("::warning::Apple didn't answer; the tidy-up of old development certificates waits for the next run.")
        return 0
    if status != 200:
        print(f"::error::App Store Connect answered {status} when listing certificates.")
        return 1
    certificates = body.get("data", [])
    windows = job_windows(dt.datetime.now(dt.timezone.utc))
    ours, others, kept, unknown = [], [], 0, 0
    for item in certificates:
        attributes = item.get("attributes", {})
        if attributes.get("certificateType", "") not in DEVELOPMENT:
            kept += 1
            continue
        try:
            stamp = issued(attributes.get("certificateContent"))
        except ValueError:
            stamp = None
        if stamp is None:
            unknown += 1
            continue
        run = made_by(stamp + BACKDATED, windows)
        if run:
            ours.append((item["id"], stamp, run))
        else:
            others.append(stamp)
            kept += 1
    print(f"{len(certificates)} certificates; {len(ours)} development ones made by earlier runs of this workflow.")
    print(f"Left alone: {kept} others" + (f", and {unknown} whose date could not be read." if unknown else "."))
    for stamp in sorted(others):
        print(f"  left alone: a development certificate made {stamp:%Y-%m-%d %H:%M} UTC, outside this workflow's runs")
    revoke = os.environ.get("REVOKE", "").lower() == "true"
    failed = 0
    for cert_id, stamp, run in sorted(ours, key=lambda c: c[1]):
        line = f"development certificate made {stamp:%Y-%m-%d %H:%M} UTC, during run {run}"
        if not revoke:
            print(f"would revoke the {line}")
            continue
        status, _ = request(f"{APPLE}/certificates/{cert_id}", apple, method="DELETE")
        if status in (200, 204):
            print(f"revoked the {line}")
        elif status == 0:
            # Apple didn't answer: the next run finds it again and revokes it then;
            # an unanswered tidy-up never stops a build.
            print(f"::warning::Apple didn't answer; the {line} is left for the next run")
        else:
            print(f"::warning::could not revoke the {line} ({status})")
            failed += 1
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
