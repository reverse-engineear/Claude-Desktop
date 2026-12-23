#!/usr/bin/env python3
"""End-to-end HTTP/SSE smoke test for the Claude Desktop Clone backend.

Run through scripts/smoke-test.sh, which starts the mock provider and backend.
"""
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

BASE = sys.argv[1].rstrip("/")
MOCK = sys.argv[2].rstrip("/")
WORKSPACE = sys.argv[3]
DATA_DIR = sys.argv[4]

passed = 0
failures = []


def check(name, cond, detail=""):
    global passed
    if cond:
        passed += 1
        print(f"  ok  {name}")
    else:
        failures.append(f"{name}: {detail}")
        print(f" FAIL {name}: {detail}")


def req(method, path, body=None, raw=None, ctype="application/json", timeout=40):
    url = BASE + path
    data = None
    headers = {"Accept": "application/json"}
    if raw is not None:
        data = raw
        headers["Content-Type"] = ctype
    elif body is not None:
        data = json.dumps(body).encode()
        headers["Content-Type"] = "application/json"
    r = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(r, timeout=timeout) as resp:
            text = resp.read().decode()
            ct = resp.headers.get("Content-Type", "")
            if "json" in ct and text:
                return resp.status, json.loads(text)
            return resp.status, text
    except urllib.error.HTTPError as e:
        text = e.read().decode()
        try:
            return e.code, json.loads(text)
        except Exception:
            return e.code, text


def chat_stream(payload, timeout=60):
    url = BASE + "/api/chat/stream"
    data = json.dumps(payload).encode()
    r = urllib.request.Request(url, data=data, headers={"Accept": "text/event-stream", "Content-Type": "application/json"}, method="POST")
    events = []
    with urllib.request.urlopen(r, timeout=timeout) as resp:
        for raw in resp:
            line = raw.decode().strip()
            if line.startswith("data:"):
                try:
                    events.append(json.loads(line[5:].strip()))
                except Exception:
                    pass
    return events


print("== health & seed ==")
if len(sys.argv) > 5 and sys.argv[5] == "--after-restart":
    st, convs = req("GET", "/api/conversations")
    check("conversation survived restart", st == 200 and any(c["title"] == "Renamed chat" for c in convs), str([c["title"] for c in convs]))
    st, arts = req("GET", "/api/artifacts")
    check("artifacts survived restart", st == 200 and len(arts) >= 1)
    st, mems = req("GET", "/api/memories")
    check("memories survived restart", st == 200 and any(m["content"] == "User likes Rust" for m in mems))
    st, convs_all = req("GET", "/api/conversations?include_incognito=true")
    check("incognito gone after restart", st == 200 and all(not c.get("incognito") for c in convs_all), str([c.get("incognito") for c in convs_all]))
    st, eps = req("GET", "/api/endpoints")
    check("endpoints survived restart", st == 200 and any(e["name"] == "Mock Anthropic" for e in eps))
    st, projs = req("GET", "/api/projects")
    check("project survived restart", st == 200 and any(p["name"] == "Alpha Renamed" for p in projs))
    print()
    if failures:
        print(f"SMOKE TEST FAILED: {len(failures)} failure(s), {passed} passed")
        sys.exit(1)
    print(f"SMOKE TEST PASSED (after restart): {passed} checks")
    sys.exit(0)
st, health = req("GET", "/api/health")
check("health returns ok", st == 200 and health.get("ok") is True, str(health))
check("both providers listed", set(health.get("providers", [])) >= {"anthropic", "openai"}, str(health))

st, endpoints = req("GET", "/api/endpoints")
check("three seeded endpoints", st == 200 and len(endpoints) >= 3, str(endpoints)[:200])
check("api keys are not exposed", all("api_key" not in e for e in endpoints))

st, skills = req("GET", "/api/skills")
names = sorted(s["name"] for s in skills)
check("seven bundled skills", st == 200 and len(skills) == 7, str(names))
check("expected skill names", set(names) >= {"docx", "pdf", "pdf-reading", "pptx", "xlsx", "draft-design-system", "frontend-design"}, str(names))

st, models = req("GET", "/api/models")
check("models catalog populated", st == 200 and len(models) >= 20, str(len(models)) if st == 200 else str(models))
st, catalog = req("GET", "/api/catalog")
check("catalog includes effort levels", st == 200 and "max" in catalog.get("effort_levels", []), str(list(catalog))[:200])

# The demo MCP server may still be starting when the backend becomes healthy.
import time
mcp_demo = None
for _ in range(40):
    st, mcp_servers = req("GET", "/api/mcp")
    mcp_demo = next((m for m in mcp_servers if m["name"] == "Local Tools (Demo)"), None)
    if mcp_demo and mcp_demo.get("status") == "connected":
        break
    time.sleep(0.25)
check("demo MCP server connected", mcp_demo is not None and mcp_demo.get("status") == "connected", str(mcp_demo)[:300])
check("demo MCP exposes tools/resources/prompts", mcp_demo and len(mcp_demo["tools"]) >= 6 and len(mcp_demo["resources"]) >= 2 and len(mcp_demo["prompts"]) >= 1)
check("demo MCP python script bundled", os.path.exists(os.path.join(DATA_DIR, "demo_mcp.py")))

print("== settings ==")
st, settings = req("GET", "/api/settings")
check("settings loaded", st == 200 and settings.get("display_name") == "there", str(settings)[:200])
st, settings = req("PATCH", "/api/settings", {"theme": "dark", "display_name": "Tester", "custom_instructions": "Be concise.", "memory_enabled": True})
check("settings patched", st == 200 and settings.get("theme") == "dark" and settings.get("display_name") == "Tester", str(settings))
st, settings = req("GET", "/api/settings")
check("settings persisted", st == 200 and settings.get("custom_instructions") == "Be concise.")
req("PATCH", "/api/settings", {"theme": "system"})

print("== endpoints ==")
st, anth = req("POST", "/api/endpoints", {
    "name": "Mock Anthropic",
    "provider": "anthropic",
    "base_url": MOCK,
    "api_key": "test-key-1234",
    "models": ["mock-claude"],
    "default_model": "mock-claude",
})
check("create anthropic endpoint", st == 200 and anth.get("has_api_key") is True and anth.get("api_key_hint", "").endswith("1234"), str(anth)[:300])
anth_id = anth["id"]
st, oai = req("POST", "/api/endpoints", {
    "name": "Mock OpenAI",
    "provider": "openai",
    "base_url": MOCK + "/v1",
    "api_key": "test-key-5678",
    "models": ["gpt-4o-mini"],
    "default_model": "gpt-4o-mini",
})
check("create openai endpoint", st == 200 and oai.get("has_api_key") is True, str(oai)[:300])
oai_id = oai["id"]
for label, eid in [("anthropic", anth_id), ("openai", oai_id)]:
    st, res = req("POST", f"/api/endpoints/{eid}/test")
    check(f"{label} endpoint test ok", st == 200 and res.get("ok") is True, str(res)[:300])
    st, res = req("POST", f"/api/endpoints/{eid}/models/refresh")
    check(f"{label} model refresh", st == 200 and "mock-model-1" in res.get("models", []), str(res)[:250])

st, bad = req("POST", "/api/endpoints", {"name": "Bad", "provider": "martian", "base_url": "http://x"})
check("invalid provider rejected", st == 400, str(bad))
st, _ = req("POST", "/api/endpoints", {"name": "Temp", "provider": "openai", "base_url": "http://127.0.0.1:1"})
st2, eps = req("GET", "/api/endpoints")
tmp = next(e for e in eps if e["name"] == "Temp")
st, _ = req("DELETE", f"/api/endpoints/{tmp['id']}")
st2, eps = req("GET", "/api/endpoints")
check("delete endpoint", st == 200 and all(e["name"] != "Temp" for e in eps))

print("== projects & conversations ==")
st, proj = req("POST", "/api/projects", {"name": "Alpha Project", "description": "Smoke project", "instructions": "Answer like a pirate."})
check("create project", st == 200 and proj.get("name") == "Alpha Project", str(proj)[:200])
st, projs = req("GET", "/api/projects")
check("list projects", st == 200 and any(p["id"] == proj["id"] for p in projs))
st, proj = req("PUT", f"/api/projects/{proj['id']}", {"name": "Alpha Renamed", "description": "Smoke project", "instructions": "Answer like a pirate."})
check("update project", st == 200 and proj.get("name") == "Alpha Renamed", str(proj)[:200])

print("== skills & memories ==")
st, skill = req("POST", "/api/skills", {"name": "smoke-skill", "description": "Created by smoke test", "content": "# Smoke\n\n- Be brief\n- Use bullets", "enabled": True})
check("create skill", st == 200 and skill.get("name") == "smoke-skill", str(skill)[:200])
skill_id = skill["id"]
st, toggled = req("POST", f"/api/skills/{skill_id}/toggle")
check("toggle skill off", st == 200 and toggled.get("enabled") is False, str(toggled)[:200])
st, toggled = req("POST", f"/api/skills/{skill_id}/toggle")
check("toggle skill back on", st == 200 and toggled.get("enabled") is True)
st, updated = req("PUT", f"/api/skills/{skill_id}", {"name": "smoke-skill", "description": "Edited", "content": "# Smoke\n\nBe even briefer.", "enabled": True})
check("update skill", st == 200 and updated.get("description") == "Edited", str(updated)[:200])

import tempfile
skill_md = b"---\nname: imported-skill\ndescription: Imported from markdown\n---\n\n# Imported\n\nFollow these steps.\n"
st, imported = req("POST", "/api/skills/import", raw=skill_md, ctype="text/markdown")
check("import markdown skill", st == 200 and imported.get("name") == "imported-skill" and "Follow these steps" in imported.get("content", ""), str(imported)[:250])
if st == 200:
    req("DELETE", f"/api/skills/{imported['id']}")
# Import via a file on disk (the GUI uses this flow).
skill_path = os.path.join(DATA_DIR, "import-me.md")
with open(skill_path, "w") as f:
    f.write("---\nname: file-skill\ndescription: From disk\n---\n\n# File skill\n\nDo the thing.\n")
st, imported2 = req("POST", "/api/skills/import_file", {"path": skill_path})
check("import skill from file path", st == 200 and imported2.get("name") == "file-skill", str(imported2)[:250])
if st == 200:
    req("DELETE", f"/api/skills/{imported2['id']}")
st, _ = req("DELETE", f"/api/skills/{skill_id}")

st, mem = req("POST", "/api/memories", {"content": "Prefers dark mode and Rust examples."})
check("add memory", st == 200 and mem.get("content", "").startswith("Prefers dark"), str(mem)[:200])

print("== MCP actions ==")
if mcp_demo:
    mid = mcp_demo["id"]
    st, res = req("POST", f"/api/mcp/{mid}/call", {"tool": "echo", "arguments": {"text": "hello mcp"}})
    check("call MCP echo tool", st == 200 and "hello mcp" in json.dumps(res), str(res)[:300])
    st, res = req("POST", f"/api/mcp/{mid}/call", {"tool": "save_note", "arguments": {"title": "smoke", "content": "note body"}})
    check("call MCP save_note tool", st == 200, str(res)[:200])
    st, res = req("POST", f"/api/mcp/{mid}/read_resource", {"uri": "demo://about"})
    check("read MCP resource", st == 200 and "Local Tools" in json.dumps(res), str(res)[:250])
    st, res = req("POST", f"/api/mcp/{mid}/get_prompt", {"name": "summarize_notes", "arguments": {"style": "brief"}})
    check("get MCP prompt", st == 200 and "messages" in res or "description" in res, str(res)[:250])
    st, res = req("POST", f"/api/mcp/{mid}/disconnect")
    check("disconnect MCP", st == 200, str(res)[:150])
    st, res = req("POST", f"/api/mcp/{mid}/connect")
    check("reconnect MCP", st == 200 and res.get("status") == "connected", str(res)[:250])

st, imported_mcp = req("POST", "/api/mcp/import", {"mcpServers": {"Imported Echo": {"command": "python3", "args": [os.path.join(DATA_DIR, "demo_mcp.py")]}}})
check("import MCP servers JSON", st == 200, str(imported_mcp)[:250])
st, mcp_servers = req("GET", "/api/mcp")
added = next((m for m in mcp_servers if m["name"] == "Imported Echo"), None)
check("imported MCP listed", added is not None, str([m["name"] for m in mcp_servers]))
if added:
    req("DELETE", f"/api/mcp/{added['id']}")

print("== Anthropic chat with tool loop ==")
events = chat_stream({
    "endpoint_id": anth_id,
    "model": "mock-claude",
    "message": "Remember that I like Rust",
    "thinking": True,
    "effort": "low",
    "skill_ids": [s["id"] for s in skills if s["name"] == "frontend-design"],
    "project_id": proj["id"],
})
types = [e.get("type") for e in events]
error_ev = next((e for e in events if e.get("type") == "error"), None)
check("chat stream finishes without error", error_ev is None and "done" in types, str(error_ev))
for needed in ["conversation", "user_message", "message_start", "thinking_delta", "delta", "tool_start", "tool_exec_start", "tool_result", "message", "done"]:
    check(f"event {needed}", needed in types, str(types))
done = next((e for e in events if e.get("type") == "done"), {})
conv_id = done.get("conversation_id")
tool_result_ev = next((e for e in events if e.get("type") == "tool_result"), {})
check("tool result is success", tool_result_ev.get("is_error") is False and "Saved to memory" in json.dumps(tool_result_ev), str(tool_result_ev)[:300])
deltas = "".join(e.get("text", "") for e in events if e.get("type") == "delta")
check("streamed text received", "Remembered!" in deltas and len(deltas) > 20, deltas[:120])
check("title generated", done.get("title") not in (None, "", "New chat"), str(done.get("title")))

st, detail = req("GET", f"/api/conversations/{conv_id}")
roles = [m["role"] for m in detail.get("messages", [])]
blocks = [b for m in detail.get("messages", []) for b in m.get("blocks", [])]
check("conversation persisted", st == 200 and detail["title"] == done.get("title"), str(detail)[:200])
check("messages have user/assistant/tool roles", roles.count("user") == 1 and roles.count("assistant") == 2 and "tool" in roles, str(roles))
check("tool_use input parsed from stream", any(b.get("type") == "tool_use" and b.get("name") == "remember" and b.get("input", {}).get("content") == "User likes Rust" for b in blocks), str(blocks)[:400])
check("thinking block persisted", any(b.get("type") == "thinking" for b in blocks))
check("conversation attached to project", detail.get("project_id") == proj["id"], str(detail.get("project_id")))

st, mems = req("GET", "/api/memories")
check("remember tool saved memory", st == 200 and any(m["content"] == "User likes Rust" for m in mems), str(mems)[:250])

st, arts = req("GET", "/api/artifacts")
check("artifact extracted from fenced block", st == 200 and any(a["language"] == "python" and "from mock" in a["code"] for a in arts), str(arts)[:300])
if arts:
    art = next(a for a in arts if a["language"] == "python")
    check("artifact links back to conversation", art.get("conversation_id") == conv_id, str(art.get("conversation_id")))
    st, art_res = req("GET", "/api/artifacts")
    check("artifacts endpoint stable", st == 200 and len(art_res) == len(arts))

st, exported = req("GET", f"/api/conversations/{conv_id}/export")
check("export conversation as markdown", st == 200 and "# " in exported and "Remembered!" in exported, str(exported)[:120])

st, conv = req("PUT", f"/api/conversations/{conv_id}", {"title": "Renamed chat", "thinking": False})
check("update conversation", st == 200 and conv.get("title") == "Renamed chat" and conv.get("thinking") is False, str(conv)[:200])
st, convs = req("GET", "/api/conversations?mode=chat")
check("list conversations by mode", st == 200 and any(c["id"] == conv_id for c in convs))
st, convs_code = req("GET", "/api/conversations?mode=code")
check("mode filter excludes chat", st == 200 and all(c["id"] != conv_id for c in convs_code))

st, conv_next = req("GET", f"/api/conversations/{conv_id}")
events2 = chat_stream({"conversation_id": conv_id, "model": "mock-claude", "message": "What do I like?", "thinking": False})
types2 = [e.get("type") for e in events2]
check("follow-up turn on conversation", "done" in types2 and not any(e.get("type") == "error" for e in events2), str([e for e in events2 if e.get("type") == "error"]))
deltas2 = "".join(e.get("text", "") for e in events2 if e.get("type") == "delta")
check("follow-up receives mock reply", "Mock Anthropic reply." in deltas2, deltas2[:150])
st, detail2 = req("GET", f"/api/conversations/{conv_id}")
check("follow-up persisted messages", len(detail2.get("messages", [])) >= 6, str(len(detail2.get("messages", []))))

print("== OpenAI chat (incognito) ==")
events = chat_stream({
    "endpoint_id": oai_id,
    "model": "gpt-4o-mini",
    "message": "Say hi",
    "thinking": False,
    "incognito": True,
})
types = [e.get("type") for e in events]
err = next((e for e in events if e.get("type") == "error"), None)
check("openai stream finishes without error", err is None and "done" in types, str(err))
deltas = "".join(e.get("text", "") for e in events if e.get("type") == "delta")
check("openai streamed text", deltas == "Hello from mock OpenAI.", deltas)
incog_id = next(e for e in events if e.get("type") == "done")["conversation_id"]
st, incog_detail = req("GET", f"/api/conversations/{incog_id}")
check("incognito retrievable from memory", st == 200 and incog_detail["incognito"] is True, str(incog_detail)[:200])
st, convs = req("GET", "/api/conversations")
check("incognito hidden from conversation list", st == 200 and all(c["id"] != incog_id for c in convs))
st, convs_all = req("GET", "/api/conversations?include_incognito=true")
check("incognito listed only with include flag", st == 200 and any(c["id"] == incog_id for c in convs_all), str([c.get("incognito") for c in convs_all]))
# Verify no incognito rows made it to disk.
import sqlite3
conn = sqlite3.connect(os.path.join(DATA_DIR, "claude-clone.db"))
rows = conn.execute("select count(*) from conversations where incognito=1 or id=?", (incog_id,)).fetchone()[0]
conn.close()
check("incognito never written to SQLite", rows == 0, str(rows))

print("== built-in tools in a workspace ==")
st, res = req("POST", "/api/fs/file", {"path": os.path.join(WORKSPACE, "notes.txt"), "content": "alpha\nbeta\n"})
check("fs write file", st == 200 and res.get("ok") is True, str(res)[:200])
st, res = req("GET", "/api/fs/file?path=" + urllib.parse.quote(os.path.join(WORKSPACE, "notes.txt")))
check("fs read file", st == 200 and "beta" in json.dumps(res), str(res)[:200])
st, res = req("GET", "/api/fs/tree?path=" + urllib.parse.quote(WORKSPACE))
check("fs tree", st == 200 and "notes.txt" in json.dumps(res), str(res)[:250])
st, res = req("GET", "/api/fs/roots")
check("fs roots", st == 200 and isinstance(res, dict) and "home" in res and "cwd" in res, str(res)[:200])

events = chat_stream({
    "endpoint_id": anth_id,
    "model": "mock-claude",
    "message": "WRITE_TEST please create hello.txt",
    "mode": "code",
    "workspace_path": WORKSPACE,
    "permission_mode": "accept_edits",
    "thinking": False,
})
err = next((e for e in events if e.get("type") == "error"), None)
check("code mode chat completes", err is None and any(e.get("type") == "done" for e in events), str(err))
hello = os.path.join(WORKSPACE, "hello.txt")
check("write_file wrote into workspace", os.path.exists(hello) and open(hello).read() == "hi from tool", open(hello).read() if os.path.exists(hello) else "missing")
tr = [e for e in events if e.get("type") == "tool_result"]
check("write_file tool result success", tr and tr[0].get("is_error") is False, str(tr)[:200])
code_conv = next(e for e in events if e.get("type") == "done")["conversation_id"]
st, detail = req("GET", f"/api/conversations/{code_conv}")
check("code conversation stored mode/workspace/permission", detail["mode"] == "code" and detail["workspace_path"] == WORKSPACE and detail["permission_mode"] == "accept_edits", str(detail)[:300])

os.remove(hello)
events = chat_stream({
    "endpoint_id": anth_id,
    "model": "mock-claude",
    "message": "WRITE_TEST again but read-only",
    "mode": "code",
    "workspace_path": WORKSPACE,
    "permission_mode": "ask",
    "thinking": False,
})
tr = [e for e in events if e.get("type") == "tool_result"]
check("ask mode denies write_file", not os.path.exists(hello) and tr and tr[0].get("is_error") is True and "Permission denied" in json.dumps(tr), str(tr)[:300])

print()
if failures:
    print(f"SMOKE TEST FAILED: {len(failures)} failure(s), {passed} passed")
    for f in failures:
        print(" -", f)
    sys.exit(1)
print(f"SMOKE TEST PASSED: {passed} checks")
