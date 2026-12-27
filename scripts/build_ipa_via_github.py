#!/usr/bin/env python3
"""在没有 Mac 的情况下，把 app-ios 推到 GitHub 并用 GitHub Actions 的 macOS runner 编出 IPA，
下载到本机并复制到 C:\\Users\\Administrator\\Desktop\\APP\\rdpman-ios.ipa。

需要: 环境变量 GITHUB_TOKEN —— GitHub Fine-grained Personal Access Token（或 classic PAT）。
  权限（fine-grained）: Contents: Read and write；Actions: Read and write；
                        Workflows: Read and write（推送 .github/workflows 文件需要）；
                        Variables: Read and write（设置 RDPMAN_BUILD_FREERDP 变量）
  classic PAT: repo + workflow + actions 权限。

用法:
  GITHUB_TOKEN=ghp_xxx python scripts/build_ipa_via_github.py --mock       # 先验证能编译（模拟内核，快）
  GITHUB_TOKEN=ghp_xxx python scripts/build_ipa_via_github.py --freerdp    # 编 FreeRDP 内核（慢）
  可选: --repo rdpman-ios  --private  --no-wait  --logs 具体runid  --dest <path>

脚本只用标准库（urllib / zipfile），Windows 上 `py -3 scripts/build_ipa_via_github.py` 即可。
"""
import argparse
import base64
import io
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile

API = "https://api.github.com"
DEFAULT_DEST = r"C:\Users\Administrator\Desktop\APP\rdpman-ios.ipa"
WORKFLOW_FILE = "build-unsigned-ipa.yml"
WORKFLOW_PATH = ".github/workflows/build-unsigned-ipa.yml"

SKIP_DIRS = {".git", "build", "dist", "DerivedData", "__pycache__", "node_modules", ".venv"}
SKIP_SUFFIX = (".ipa", ".xcuserstate")


def token():
    t = os.environ.get("GITHUB_TOKEN", "").strip()
    if not t:
        print("缺少环境变量 GITHUB_TOKEN", file=sys.stderr)
        sys.exit(2)
    return t


class NoAuthOnRedirect(urllib.request.HTTPRedirectHandler):
    """GitHub 的 logs / artifact 下载会 302 到带签名 URL 的对象存储；
    把 Authorization 头带过去会被对象存储拒绝（401），所以跨主机重定向时去掉它。"""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        new = super().redirect_request(req, fp, code, msg, headers, newurl)
        if new is not None:
            try:
                items = dict(new.header_items())
                new.headers = {}
                new.unredirected_hdrs = {}
                for k, v in items.items():
                    if k.lower() in ("authorization", "host"):
                        continue
                    new.add_header(k, v)
            except Exception:
                pass
        return new


OPENER = urllib.request.build_opener(NoAuthOnRedirect())


class GitHub:
    def __init__(self, tok):
        self.tok = tok

    def request(self, method, path_or_url, body=None, raw=False, allow=(), headers=None):
        url = path_or_url if path_or_url.startswith("http") else API + path_or_url
        data = None
        hdrs = {
            "Authorization": f"Bearer {self.tok}",
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "rdpman-ios-builder",
        }
        if headers:
            hdrs.update(headers)
        if body is not None:
            data = json.dumps(body).encode("utf-8")
            hdrs["Content-Type"] = "application/json"
        req = urllib.request.Request(url, data=data, headers=hdrs, method=method)
        try:
            with OPENER.open(req, timeout=120) as resp:
                payload = resp.read()
                if raw:
                    return resp.status, payload, dict(resp.headers)
                if payload:
                    return resp.status, json.loads(payload.decode("utf-8")), dict(resp.headers)
                return resp.status, None, dict(resp.headers)
        except urllib.error.HTTPError as e:
            payload = e.read()
            if e.code in allow:
                try:
                    return e.code, json.loads(payload.decode("utf-8")), dict(e.headers)
                except Exception:
                    return e.code, payload, dict(e.headers)
            text = payload.decode("utf-8", "replace")[:2000]
            raise RuntimeError(f"GitHub API {method} {url} -> HTTP {e.code}: {text}")

    def download(self, url):
        # artifact 下载会 302 到另一台主机，Authorization 只需要第一跳
        req = urllib.request.Request(url, headers={
            "Authorization": f"Bearer {self.tok}",
            "Accept": "application/vnd.github+json",
            "User-Agent": "rdpman-ios-builder",
        })
        with OPENER.open(req, timeout=300) as resp:
            return resp.read()


def collect_files(root):
    out = []
    for base, dirs, files in os.walk(root):
        rel_base = os.path.relpath(base, root).replace("\\", "/")
        dirs[:] = [d for d in sorted(dirs) if d not in SKIP_DIRS and not d.endswith(".xcframework")]
        for fn in sorted(files):
            if fn.endswith(SKIP_SUFFIX) or fn == ".DS_Store":
                continue
            rel = fn if rel_base == "." else f"{rel_base}/{fn}"
            out.append(rel.replace("\\", "/"))
    return out


def ensure_repo(gh, owner, repo, private):
    status, data, _ = gh.request("GET", f"/repos/{owner}/{repo}", allow=(404,))
    if status == 200:
        print(f"仓库已存在: {owner}/{repo}")
        return data
    print(f"创建仓库 {owner}/{repo} (private={private}) ...")
    _, data, _ = gh.request("POST", "/user/repos", {
        "name": repo,
        "private": private,
        "description": "RdpMan iOS (SwiftUI + FreeRDP)",
        "auto_init": False,
    })
    return data


def push_tree(gh, owner, repo, root, branch, message):
    files = collect_files(root)
    # 空仓库不能用 Git Data API（blobs 会 409）；先用 Contents API 建一个初始提交
    status, ref, _ = gh.request("GET", f"/repos/{owner}/{repo}/git/ref/heads/{branch}", allow=(404, 409))
    if not (status == 200 and isinstance(ref, dict) and ref.get("object")):
        print("空仓库，先初始化默认分支 ...")
        gh.request("PUT", f"/repos/{owner}/{repo}/contents/README.md", {
            "message": "init repository",
            "content": base64.b64encode(b"# rdpman-ios\n").decode("ascii"),
        })
        time.sleep(2)
    print(f"上传 {len(files)} 个文件到 {owner}/{repo}@{branch} ...")
    tree = []
    for idx, rel in enumerate(files, 1):
        with open(os.path.join(root, rel), "rb") as f:
            content = f.read()
        _, blob, _ = gh.request("POST", f"/repos/{owner}/{repo}/git/blobs", {
            "content": base64.b64encode(content).decode("ascii"),
            "encoding": "base64",
        })
        mode = "100755" if rel.endswith(".sh") else "100644"
        tree.append({"path": rel, "mode": mode, "type": "blob", "sha": blob["sha"]})
        if idx % 10 == 0 or idx == len(files):
            print(f"  blob {idx}/{len(files)}")

    status, ref, _ = gh.request("GET", f"/repos/{owner}/{repo}/git/ref/heads/{branch}", allow=(404, 409))
    parents = []
    base_tree = None
    if status == 200 and isinstance(ref, dict) and ref.get("object"):
        parent_sha = ref["object"]["sha"]
        parents = [parent_sha]
        _, commit, _ = gh.request("GET", f"/repos/{owner}/{repo}/git/commits/{parent_sha}")
        base_tree = commit["tree"]["sha"]

    body = {"tree": tree}
    if base_tree:
        body["base_tree"] = base_tree
    _, new_tree, _ = gh.request("POST", f"/repos/{owner}/{repo}/git/trees", body)
    commit_body = {"message": message, "tree": new_tree["sha"]}
    if parents:
        commit_body["parents"] = parents
    _, new_commit, _ = gh.request("POST", f"/repos/{owner}/{repo}/git/commits", commit_body)
    if parents:
        gh.request("PATCH", f"/repos/{owner}/{repo}/git/refs/heads/{branch}", {"sha": new_commit["sha"], "force": True})
    else:
        gh.request("POST", f"/repos/{owner}/{repo}/git/refs", {"ref": f"refs/heads/{branch}", "sha": new_commit["sha"]})
    print(f"已推送 commit {new_commit['sha'][:10]}")
    return new_commit["sha"]


def set_variable(gh, owner, repo, name, value):
    status, _, _ = gh.request("GET", f"/repos/{owner}/{repo}/actions/variables/{name}", allow=(404,))
    if status == 200:
        gh.request("PATCH", f"/repos/{owner}/{repo}/actions/variables/{name}", {"name": name, "value": value})
    else:
        gh.request("POST", f"/repos/{owner}/{repo}/actions/variables", {"name": name, "value": value})
    print(f"变量 {name}={value}")


def wait_for_workflow_file(gh, owner, repo):
    for _ in range(12):
        status, data, _ = gh.request("GET", f"/repos/{owner}/{repo}/actions/workflows/{WORKFLOW_FILE}", allow=(404,))
        if status == 200:
            return True
        time.sleep(5)
    return False


def dispatch_and_wait(gh, owner, repo, branch, wait=True, timeout_s=5400):
    print("触发 workflow_dispatch ...")
    gh.request("POST", f"/repos/{owner}/{repo}/actions/workflows/{WORKFLOW_FILE}/dispatches",
               {"ref": branch})
    if not wait:
        return None
    deadline = time.time() + timeout_s
    run = None
    started = time.time()
    while time.time() < deadline:
        _, data, _ = gh.request("GET", f"/repos/{owner}/{repo}/actions/workflows/{WORKFLOW_FILE}/runs?event=workflow_dispatch&branch={urllib.parse.quote(branch)}&per_page=5")
        runs = data.get("workflow_runs", []) if isinstance(data, dict) else []
        for r in runs:
            if r.get("created_at"):
                # 取新触发的那个：创建时间晚于触发前 30 秒
                from datetime import datetime, timezone
                created = datetime.strptime(r["created_at"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc).timestamp()
                if created >= started - 30:
                    run = r
                    break
        if run:
            break
        time.sleep(5)
    if not run:
        print("没有找到新触发的 run（稍后再看 Actions 页面）")
        return None
    run_id = run["id"]
    print(f"run id={run_id}  {run.get('html_url')}")
    last_status = None
    while time.time() < deadline:
        _, r, _ = gh.request("GET", f"/repos/{owner}/{repo}/actions/runs/{run_id}")
        s = f"{r.get('status')} / {r.get('conclusion')}"
        if s != last_status:
            print("  状态:", s)
            last_status = s
        if r.get("status") == "completed":
            return run_id, r.get("conclusion")
        time.sleep(15)
    print("等待超时")
    return run_id, "timeout"


def print_failure_logs(gh, owner, repo, run_id, tail=120):
    _, jobs, _ = gh.request("GET", f"/repos/{owner}/{repo}/actions/runs/{run_id}/jobs")
    for job in jobs.get("jobs", []):
        print(f"\n--- job: {job.get('name')} ({job.get('conclusion')}) ---")
        for step in job.get("steps", []):
            if step.get("conclusion") == "failure":
                print(f"  failed step: {step.get('name')}")
        jid = job.get("id")
        if not jid:
            continue
        try:
            body = gh.download(f"{API}/repos/{owner}/{repo}/actions/jobs/{jid}/logs")
            text = body.decode("utf-8", "replace").splitlines()
            print("\n".join(text[-tail:]))
        except Exception as e:  # noqa
            print(f"  取日志失败: {e}")


def download_ipa(gh, owner, repo, run_id, dest):
    _, data, _ = gh.request("GET", f"/repos/{owner}/{repo}/actions/runs/{run_id}/artifacts")
    arts = data.get("artifacts", []) if isinstance(data, dict) else []
    target = None
    for a in arts:
        if a.get("name") == "RdpMan-unsigned-ipa" and not a.get("expired"):
            target = a
            break
    if not target:
        print("没找到 artifact RdpMan-unsigned-ipa；实际有:", [a.get("name") for a in arts])
        return None
    print(f"下载 artifact {target['name']} ({target.get('size_in_bytes', 0)} bytes) ...")
    blob = gh.download(target["archive_download_url"])
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    with zipfile.ZipFile(io.BytesIO(blob)) as zf:
        ipa_names = [n for n in zf.namelist() if n.lower().endswith(".ipa")]
        if not ipa_names:
            print("压缩包里没有 .ipa:", zf.namelist())
            return None
        ipa = zf.read(ipa_names[0])
    with open(dest, "wb") as f:
        f.write(ipa)
    print(f"已保存 {dest} ({len(ipa)} bytes)")
    return dest


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", default=os.environ.get("GITHUB_REPO", "rdpman-ios"))
    ap.add_argument("--branch", default="main")
    ap.add_argument("--private", action="store_true", help="建私有仓库（macOS 分钟数受免费额度限制）")
    ap.add_argument("--mock", action="store_true", help="不编 FreeRDP（模拟内核，先验证 Swift 能编译）")
    ap.add_argument("--freerdp", action="store_true", help="连同 FreeRDP 内核一起编（真实 RDP 连接）")
    ap.add_argument("--no-push", action="store_true")
    ap.add_argument("--no-wait", action="store_true")
    ap.add_argument("--logs", type=int, default=0, help="只打印某个 run 的失败日志")
    ap.add_argument("--dest", default=DEFAULT_DEST)
    args = ap.parse_args()

    gh = GitHub(token())
    _, me, _ = gh.request("GET", "/user")
    owner = me["login"]
    print(f"GitHub 用户: {owner}")

    if args.logs:
        print_failure_logs(gh, owner, args.repo, args.logs)
        return

    ensure_repo(gh, owner, args.repo, args.private)

    if args.mock and args.freerdp:
        print("--mock 与 --freerdp 只能选一个", file=sys.stderr)
        sys.exit(2)
    if args.mock:
        set_variable(gh, owner, args.repo, "RDPMAN_BUILD_FREERDP", "0")
    elif args.freerdp:
        set_variable(gh, owner, args.repo, "RDPMAN_BUILD_FREERDP", "1")

    root = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
    if not args.no_push:
        push_tree(gh, owner, args.repo, root, args.branch, "Update RdpMan iOS sources from build_ipa_via_github.py")
        wait_for_workflow_file(gh, owner, args.repo)

    res = dispatch_and_wait(gh, owner, args.repo, args.branch, wait=not args.no_wait)
    if not res:
        return
    run_id, conclusion = res
    if conclusion != "success":
        print(f"构建失败: {conclusion}")
        print_failure_logs(gh, owner, args.repo, run_id)
        sys.exit(1)
    download_ipa(gh, owner, args.repo, run_id, args.dest)


if __name__ == "__main__":
    main()
