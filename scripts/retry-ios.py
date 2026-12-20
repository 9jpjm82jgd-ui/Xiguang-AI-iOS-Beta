import json
import os
import re
import sys
import urllib.request
from datetime import datetime

LIMIT = 3


def next_retry(run, jobs, head, latest):
    if (run["status"] != "completed" or run["conclusion"] != "failure"
            or run["event"] not in ("push", "workflow_dispatch")
            or run["head_branch"] != "main" or run["head_sha"] != head
            or run["id"] != latest or run["path"] != ".github/workflows/build-ios.yml"):
        return None
    match = re.fullmatch(r"iOS build · retry ([0-3])", run["display_title"])
    if not match or int(match[1]) >= LIMIT:
        return None
    mac = [j for j in jobs if j["name"] == "build"]
    if len(mac) != 1 or any(j["conclusion"] != "success" for j in jobs if j != mac[0]):
        return None
    j = mac[0]
    if (j["conclusion"] != "cancelled" or j.get("runner_id") not in (0, None)
            or j.get("runner_name") or j["steps"] != []
            or not any(label.startswith("macos-") for label in j["labels"])):
        return None
    if not j.get("completed_at") or not j.get("created_at"):
        return None
    def timestamp(s):
        return datetime.fromisoformat(s.replace("Z", "+00:00"))
    if (timestamp(j["completed_at"]) - timestamp(j["created_at"])).total_seconds() < 890:
        return None
    return int(match[1]) + 1


def api(path, payload=None):
    headers = {"Authorization": "Bearer " + os.environ["GH_TOKEN"],
               "Accept": "application/vnd.github+json", "Content-Type": "application/json"}
    url = os.environ["GITHUB_API_URL"] + "/repos/" + os.environ["GITHUB_REPOSITORY"] + path
    body = None if payload is None else json.dumps(payload).encode()
    with urllib.request.urlopen(urllib.request.Request(url, data=body, headers=headers), timeout=20) as response:
        return json.loads(response.read() or b"{}")


WORKFLOW = "/actions/workflows/build-ios.yml"


def latest_build():
    runs = api(WORKFLOW + "/runs?branch=main&per_page=30")["workflow_runs"]
    if not runs or any(r["status"] != "completed" for r in runs):
        return None
    return runs[0]


def main():
    if os.environ.get("PAUSED", "").lower() == "true":
        print("Retries paused.")
        return
    run = latest_build()
    if not run or run["conclusion"] != "failure":
        print("No failed build ready to retry.")
        return
    if os.environ.get("GITHUB_EVENT_NAME") == "workflow_run":
        with open(os.environ["GITHUB_EVENT_PATH"], encoding="utf-8") as stream:
            event = json.load(stream)["workflow_run"]
        if (event["id"], event["run_attempt"]) != (run["id"], run["run_attempt"]):
            print("Ignoring an older completion event.")
            return
    if run["head_repository"]["full_name"] != os.environ["GITHUB_REPOSITORY"]:
        return
    base = "/actions/runs/" + str(run["id"])
    jobs = api(base + "/attempts/" + str(run["run_attempt"]) + "/jobs")["jobs"]
    head = api("/branches/main")["commit"]["sha"]
    count = next_retry(run, jobs, head, run["id"])
    if count is None:
        print("Not a queue timeout, superseded revision or retry limit reached.")
        return
    # Another build or a manual re-run may have started during the API calls.
    current = latest_build()
    if (not current or current["id"] != run["id"]
            or current["run_attempt"] != run["run_attempt"]
            or current["conclusion"] != "failure"
            or api("/branches/main")["commit"]["sha"] != head):
        print("Build changed during check. Skipping.")
        return
    print("Retry", count, "of", LIMIT, "for", run["html_url"])
    api(WORKFLOW + "/dispatches", {"ref": "main", "inputs": {"queue_retry": str(count)}})


def test():
    run = dict(status="completed", conclusion="failure", event="push", head_branch="main",
               head_sha="abc", id=123, path=".github/workflows/build-ios.yml",
               display_title="iOS build · retry 0")
    job = dict(name="build", conclusion="cancelled", runner_id=0, runner_name="", steps=[],
               labels=["macos-15"], created_at="2026-12-16T14:40:23Z", completed_at="2026-12-16T14:55:24Z")
    assert next_retry(run, [job], "abc", 123) == 1
    assert next_retry(run, [dict(job, runner_id=None)], "abc", 123) == 1
    assert next_retry(run, [dict(name="fixtures", conclusion="success"), job], "abc", 123) == 1
    for n in range(4):
        retry = dict(run, event="workflow_dispatch", display_title=f"iOS build · retry {n}")
        assert next_retry(retry, [job], "abc", 123) == (n + 1 if n < LIMIT else None)
    for change in [dict(conclusion="cancelled"), dict(conclusion="success"), dict(event="pull_request"),
                   dict(head_sha="old"), dict(id=122), dict(head_branch="test"), dict(display_title="unknown")]:
        assert next_retry(dict(run, **change), [job], "abc", 123) is None
    for change in [dict(steps=[{}]), dict(runner_id=99), dict(labels=["windows-latest"]),
                   dict(conclusion="failure"), dict(completed_at="2026-12-16T14:42:00Z"),
                   dict(completed_at=None), dict(created_at=None)]:
        assert next_retry(run, [dict(job, **change)], "abc", 123) is None
    from unittest.mock import patch
    retry = dict(run, run_attempt=1, event="workflow_dispatch", display_title="iOS build · retry 1",
                 head_repository={"full_name": "test/repo"}, html_url="fixture")
    def replay(first, second, expected):
        posted = []
        snapshots = iter([first, second])
        def fake_api(path, payload=None):
            if payload is not None:
                posted.append((path, payload))
            elif path.startswith(WORKFLOW + "/runs?"):
                return {"workflow_runs": next(snapshots)}
            elif path == "/branches/main":
                return {"commit": {"sha": "abc"}}
            elif path.endswith("/jobs"):
                return {"jobs": [job]}
            else:
                raise AssertionError(path)
        with patch.dict(os.environ, {"GITHUB_EVENT_NAME": "schedule", "GITHUB_REPOSITORY": "test/repo", "PAUSED": ""}), patch.dict(globals(), {"api": fake_api}):
            main()
        assert posted == expected
    replay([retry], [retry], [(WORKFLOW + "/dispatches", {"ref": "main", "inputs": {"queue_retry": "2"}})])
    replay([retry], [dict(retry, id=999)], [])
    replay([retry], [dict(retry, run_attempt=2)], [])
    replay([retry, dict(retry, status="queued")], [], [])
    replay([dict(retry, display_title="iOS build · retry 3")], [], [])
    print("Queue timeout policy tests passed")


if __name__ == "__main__":
    test() if "--test" in sys.argv else main()
