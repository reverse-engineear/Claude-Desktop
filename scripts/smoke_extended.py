#!/usr/bin/env python3
"""Smoke test for the expanded Claude Desktop clone features.

Starts nothing; expects an engine at API_BASE (default http://127.0.0.1:8787)
with a temporary data dir. Exercises plugins, styles, scheduled tasks,
workspace APIs, project files, artifacts, export/import, diagnostics, voice
(failure-tolerant), updates, account and usage endpoints.
"""
import json
import os
import sys
import urllib.error
import urllib.request

BASE = os.environ.get("API_BASE", "http://127.0.0.1:8787").rstrip("/")
checks = 0
failures = []


def call(method, path, body=None, timeout=30):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(BASE + path, data=data, method=method)
    req.add_header("accept", "application/json")
    if data is not None:
        req.add_header("content-type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            raw = resp.read().decode()
            return resp.status, (json.loads(raw) if raw.strip() else None)
    except urllib.error.HTTPError as e:
        raw = e.read().decode()
        try:
            return e.code, json.loads(raw)
        except Exception:
            return e.code, raw


def check(name, cond, detail=""):
    global checks
    checks += 1
    if cond:
        print(f"  ok   {name}")
    else:
        print(f"  FAIL {name} {detail}")
        failures.append(f"{name}: {detail}")


print("== health/settings ==")
st, j = call("GET", "/api/health")
check("health", st == 200 and j.get("ok"), str(j))
st, j = call("PATCH", "/api/settings", {"language": "fr", "web_search_enabled": True, "show_usage": True, "max_tokens": 4096})
check("settings extended", st == 200 and j.get("language") == "fr" and j.get("max_tokens") == 4096, str(j))
call("PATCH", "/api/settings", {"language": "en", "max_tokens": 8192})

print("== plugins ==")
st, j = call("GET", "/api/plugins")
check("list plugins", st == 200 and isinstance(j, list), str(j))
st, j = call("GET", "/api/plugins/directory")
check("plugin directory", st == 200 and isinstance(j, dict) and "bundled" in j, str(j)[:200])
st, j = call("POST", "/api/plugins/install", {"id": "github"})
check("install github plugin", st == 200 and j.get("installed") and j.get("id") == "github", str(j))
st, j = call("POST", "/api/plugins/github/toggle")
check("toggle plugin", st == 200 and "enabled" in j, str(j))
st, j = call("GET", "/api/plugin-marketplaces")
check("marketplaces", st == 200 and isinstance(j, list), str(j)[:200])
st, j = call("POST", "/api/plugin-marketplaces", {"name": "Test", "url": "https://example.com/plugins.json"})
check("add marketplace", st == 200 and j.get("name") == "Test", str(j))
if st == 200:
    call("DELETE", f"/api/plugin-marketplaces/{j.get('id')}")

print("== styles ==")
st, j = call("GET", "/api/styles")
check("list styles", st == 200 and len(j) >= 4, str(j)[:200])
st, j = call("POST", "/api/styles", {"name": "Smoke style", "description": "test", "instructions": "Be brief"})
check("create style", st == 200 and j.get("name") == "Smoke style", str(j))
if st == 200:
    st2, _ = call("DELETE", f"/api/styles/{j.get('id')}")
    check("delete style", st2 == 200, str(st2))

print("== account / usage ==")
st, j = call("GET", "/api/account")
check("account", st == 200 and "name" in j, str(j))
st, j = call("GET", "/api/usage")
check("usage", st == 200 and "usage" in j, str(j)[:200])

print("== scheduled tasks ==")
st, j = call("POST", "/api/scheduled-tasks", {"name": "Smoke task", "prompt": "Say hello", "schedule": "every:30m", "enabled": False})
check("create scheduled task", st == 200 and j.get("id"), str(j))
task_id = j.get("id") if isinstance(j, dict) else None
if task_id:
    st, j = call("PUT", f"/api/scheduled-tasks/{task_id}", {"name": "Smoke task 2"})
    check("update scheduled task", st == 200 and j.get("name") == "Smoke task 2", str(j))
    st, j = call("GET", f"/api/scheduled-tasks/{task_id}/runs")
    check("task runs list", st == 200 and isinstance(j, list), str(j))
    st, j = call("DELETE", f"/api/scheduled-tasks/{task_id}")
    check("delete scheduled task", st == 200, str(j))

print("== project files ==")
st, j = call("POST", "/api/projects", {"name": "Smoke Project", "description": "", "instructions": "hi"})
check("create project", st == 200 and j.get("id"), str(j))
pid = j.get("id") if isinstance(j, dict) else None
if pid:
    st, j = call("POST", f"/api/projects/{pid}/files", {"name": "notes.md", "content": "# Notes\nhello"})
    check("add project file", st == 200 and j.get("name") == "notes.md", str(j))
    fid = j.get("id") if isinstance(j, dict) else None
    st, j = call("GET", f"/api/projects/{pid}/files")
    check("list project files", st == 200 and len(j) == 1, str(j))
    if fid:
        st, j = call("DELETE", f"/api/projects/{pid}/files/{fid}")
        check("delete project file", st == 200, str(j))
    call("DELETE", f"/api/projects/{pid}")

print("== artifacts ==")
st, j = call("POST", "/api/saved-artifacts", {"title": "Smoke", "language": "html", "code": "<h1>Hi</h1>"})
check("save artifact", st == 200 and j.get("id"), str(j))
aid = j.get("id") if isinstance(j, dict) else None
st, j = call("GET", "/api/saved-artifacts")
check("list saved artifacts", st == 200 and any(a.get("id") == aid for a in j), str(j)[:200])
st, j = call("POST", "/api/artifacts/open", {"title": "Smoke", "language": "html", "code": "<h1>Hi</h1>"})
check("open artifact", st == 200 and j.get("ok"), str(j))
st, j = call("POST", "/api/artifacts/export", {"title": "Smoke", "language": "html", "code": "<h1>Hi</h1>"})
check("export artifact", st == 200 and j.get("path"), str(j))
if aid:
    st, j = call("DELETE", f"/api/saved-artifacts/{aid}")
    check("delete saved artifact", st == 200, str(j))

print("== workspace / git / terminal ==")
tmp = os.path.join(os.environ.get("TEMP", "/tmp"), "claude-clone-smoke-ws")
os.makedirs(tmp, exist_ok=True)
with open(os.path.join(tmp, "hello.txt"), "w", encoding="utf8") as f:
    f.write("hello workspace\n")
st, j = call("POST", "/api/workspace/fs/mkdir", {"path": os.path.join(tmp, "sub")})
check("fs mkdir", st == 200 and os.path.isdir(os.path.join(tmp, "sub")), str(j))
st, j = call("POST", "/api/workspace/fs/write", {"path": os.path.join(tmp, "sub", "a.txt"), "content": "abc"})
check("fs write", st == 200 and os.path.exists(os.path.join(tmp, "sub", "a.txt")), str(j))
st, j = call("POST", "/api/workspace/fs/rename", {"from": os.path.join(tmp, "sub", "a.txt"), "to": os.path.join(tmp, "sub", "b.txt")})
check("fs rename", st == 200 and os.path.exists(os.path.join(tmp, "sub", "b.txt")), str(j))
st, j = call("GET", "/api/workspace/fs/search?path=" + urllib.request.quote(tmp) + "&q=hello")
check("fs search", st == 200 and len(j.get("matches", [])) >= 1, str(j)[:200])
st, j = call("GET", "/api/workspace/fs/preview?path=" + urllib.request.quote(os.path.join(tmp, "hello.txt")))
check("fs preview", st == 200 and "hello workspace" in (j.get("content") or ""), str(j)[:200])
st, j = call("POST", "/api/workspace/terminal", {"path": tmp, "command": "echo smoke-term"})
check("terminal", st == 200 and "smoke-term" in (j.get("stdout") or ""), str(j))
st, j = call("POST", "/api/workspace/git", {"path": tmp, "action": "init"})
check("git init", st == 200 and j.get("ok"), str(j)[:200])
st, j = call("POST", "/api/workspace/git", {"path": tmp, "action": "status"})
check("git status", st == 200 and j.get("ok") and j.get("parsed") is not None, str(j)[:300])

print("== web ==")
st, j = call("GET", "/api/web/search?q=" + urllib.request.quote("rust programming language") + "&count=3", timeout=45)
check("web search endpoint reachable", st == 200 and isinstance(j, dict) and "results" in j, str(j)[:200])
st, j = call("POST", "/api/web/fetch", {"url": "https://example.com"}, timeout=30)
check("web fetch example.com", st == 200 and "Example Domain" in (j.get("text") or ""), str(j)[:200])

print("== export/import/templates/diagnostics ==")
st, j = call("GET", "/api/export")
check("export", st == 200 and "data" in j, str(j)[:200])
st, j = call("POST", "/api/templates/export", {"format": "admx"})
check("admx template", st == 200 and "policy" in (j.get("content") or "").lower(), str(j)[:200])
st, j = call("GET", "/api/diagnostics")
check("diagnostics", st == 200 and "counts" in j, str(j)[:200])
st, j = call("GET", "/api/updates/check")
check("updates", st == 200 and "current_version" in j, str(j)[:200])
st, j = call("GET", "/api/enterprise/policy")
check("enterprise policy", st == 200 and "policies" in j, str(j)[:200])
st, j = call("GET", "/api/notifications")
check("notifications", st == 200 and isinstance(j, list), str(j)[:200])
st, j = call("POST", "/api/voice/speak", {"text": ""})
check("voice speak validation", st == 400, str(j)[:200])

print(f"\n{checks - len(failures)}/{checks} checks passed")
if failures:
    print("FAILURES:")
    for f in failures:
        print(" -", f)
    sys.exit(1)
