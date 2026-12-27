#!/usr/bin/env python3
"""查看 GitHub Actions 最近一次 run 的状态；失败时打印关键错误行与日志尾部。

用法: GITHUB_TOKEN=... py -3 scripts/inspect_run.py [run_id]
不带 run_id 时看最近一次 workflow_dispatch。
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_ipa_via_github as g  # noqa: E402

REPO = os.environ.get("GITHUB_REPO", "rdpman-ios")


def main():
    gh = g.GitHub(g.token())
    _, me, _ = gh.request("GET", "/user")
    owner = me["login"]
    if len(sys.argv) > 1:
        run_id = sys.argv[1]
    else:
        _, data, _ = gh.request(
            "GET",
            f"/repos/{owner}/{REPO}/actions/workflows/{g.WORKFLOW_FILE}/runs?per_page=3",
        )
        runs = data.get("workflow_runs", [])
        if not runs:
            print("no runs")
            return
        run_id = str(runs[0]["id"])
        print("latest run:", run_id, runs[0].get("status"), runs[0].get("conclusion"), runs[0].get("html_url"))
    _, jobs, _ = gh.request("GET", f"/repos/{owner}/{REPO}/actions/runs/{run_id}/jobs")
    for j in jobs.get("jobs", []):
        print("JOB", j["id"], j["name"], j["conclusion"])
        for s in j.get("steps", []):
            print("  STEP", s["name"], s["conclusion"])
        if j.get("conclusion") not in ("success", "skipped"):
            body = gh.download(f"https://api.github.com/repos/{owner}/{REPO}/actions/jobs/{j['id']}/logs")
            lines = body.decode("utf-8", "replace").splitlines()
            print("LINES", len(lines))
            shown = 0
            for l in lines:
                low = l.lower()
                if ("error:" in low or "fatal error" in low or "ld:" in low or "undefined symbols" in low
                        or "error #" in low or "command phasescriptexecution failed" in low) and "warning" not in low:
                    print("HIT", l[:500])
                    shown += 1
                    if shown >= 60:
                        print("...")
                        break
            print("---- last 20 lines ----")
            print("\n".join(lines[-20:]))


if __name__ == "__main__":
    main()
