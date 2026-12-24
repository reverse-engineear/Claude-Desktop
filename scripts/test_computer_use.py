#!/usr/bin/env python3
"""End-to-end test for the bundled Computer Use MCP feature.

Starts a private Xvfb display (on Linux, unless DISPLAY is already set and
--no-xvfb is passed), the mock Anthropic/OpenAI provider, and the backend with a
fresh data dir. Verifies:
  * the Computer Use MCP server is seeded and connected
  * direct MCP calls are blocked until Settings -> Computer use is enabled
  * request_access, screenshot (PNG image content), batch, mouse/keyboard tools work
  * a chat turn using full access exposes the computer tools, returns screenshot
    images in tool_result events, persists them, and the mock model loop completes
  * ask permission mode hides the computer tools from the model
  * REST API rejects computer-use tool calls while the setting is disabled

Usage: python3 scripts/test_computer_use.py
"""
import base64
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BACKEND = ROOT / "backend"
BIN = os.environ.get("CLAUDE_CLONE_BIN") or str(BACKEND / "target/release/claude-desktop-clone")
if not os.access(BIN, os.X_OK):
    BIN = str(BACKEND / "target/debug/claude-desktop-clone")
if not os.access(BIN, os.X_OK):
    sys.exit("Backend binary not found. Build it first: scripts/build-backend.sh (or --release)")

PASS = 0
FAIL = 0


def check(name, cond, detail=""):
    global PASS, FAIL
    if cond:
        PASS += 1
        print(f"  ok  {name}")
    else:
        FAIL += 1
        print(f"  FAIL {name}: {detail}")


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


def free_display():
    for n in range(90, 140):
        if not os.path.exists(f"/tmp/.X11-unix/X{n}"):
            return f":{n}"
    raise RuntimeError("No free X display number found")


def http(base, method, path, body=None, timeout=90):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(base + path, data=data, headers={"Content-Type": "application/json"}, method=method)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            raw = resp.read().decode()
            try:
                return resp.status, json.loads(raw)
            except Exception:
                return resp.status, raw
    except urllib.error.HTTPError as e:
        raw = e.read().decode()
        try:
            return e.code, json.loads(raw)
        except Exception:
            return e.code, raw


def stream_chat(base, req_body):
    req = urllib.request.Request(
        base + "/api/chat/stream",
        data=json.dumps(req_body).encode(),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    events = []
    with urllib.request.urlopen(req, timeout=120) as resp:
        for raw in resp:
            line = raw.decode().strip()
            if line.startswith("data:"):
                try:
                    events.append(json.loads(line[5:].strip()))
                except Exception:
                    pass
    return events


def kill_tree(pid):
    if not pid:
        return
    try:
        kids = subprocess.check_output(["pgrep", "-P", str(pid)], text=True).split()
    except Exception:
        kids = []
    for k in kids:
        kill_tree(int(k))
    try:
        os.kill(pid, 15)
    except Exception:
        pass


def main():
    xvfb = None
    mock = None
    api = None
    tmp = tempfile.mkdtemp(prefix="claude-clone-cu-")
    data_dir = Path(tmp) / "data"
    data_dir.mkdir(parents=True)
    env = dict(os.environ)
    display = env.get("DISPLAY")
    no_xvfb = "--no-xvfb" in sys.argv
    if os.name == "posix" and sys.platform.startswith("linux") and not no_xvfb:
        if not display or not os.path.exists(f"/tmp/.X11-unix/X{display.lstrip(':').split('.')[0]}"):
            display = free_display()
            xvfb = subprocess.Popen(["Xvfb", display, "-screen", "0", "1280x900x24"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            time.sleep(1.0)
        env["DISPLAY"] = display
    mock_port = free_port()
    api_port = free_port()
    base = f"http://127.0.0.1:{api_port}"
    try:
        print(f"Display: {display or '(default)'}; backend: {os.path.basename(BIN)} on {api_port}")
        mock = subprocess.Popen([sys.executable, str(ROOT / "scripts/mock_provider.py"), str(mock_port)], stdout=open(Path(tmp) / "mock.log", "w"), stderr=subprocess.STDOUT)
        time.sleep(0.4)
        benv = dict(env, CLAUDE_CLONE_DATA_DIR=str(data_dir), CLAUDE_CLONE_PORT=str(api_port))
        api = subprocess.Popen([BIN, "--no-static"], env=benv, stdout=open(Path(tmp) / "backend.log", "w"), stderr=subprocess.STDOUT)
        for _ in range(80):
            try:
                st, _ = http(base, "GET", "/api/health", timeout=2)
                if st == 200:
                    break
            except Exception:
                pass
            if api.poll() is not None:
                raise RuntimeError("Backend exited early: " + (Path(tmp) / "backend.log").read_text()[-1000:])
            time.sleep(0.25)
        else:
            raise RuntimeError("Backend did not become healthy")

        print("== seed & gating ==")
        st, settings = http(base, "GET", "/api/settings")
        check("computer use disabled by default", st == 200 and settings.get("computer_use_enabled") is False, str(settings))
        cu = None
        for _ in range(40):
            st, servers = http(base, "GET", "/api/mcp")
            cu = next((s for s in servers if "computer use" in s["name"].lower()), None) if isinstance(servers, list) else None
            if cu and cu.get("status") == "connected" and len(cu.get("tools", [])) >= 40:
                break
            time.sleep(0.25)
        check("Computer Use MCP server seeded and connected", cu is not None and cu.get("status") == "connected", str(cu and cu.get("status")))
        tool_names = [t["name"] for t in (cu or {}).get("tools", [])]
        for required in ["request_access", "screenshot", "zoom", "left_click", "type", "key", "computer_batch", "app_screenshot", "app_click", "request_full_control"]:
            check(f"tool {required} listed", required in tool_names)
        check("tool count >= 40", len(tool_names) >= 40, str(len(tool_names)))

        st, res = http(base, "POST", f"/api/mcp/{cu['id']}/call", {"tool": "screenshot", "arguments": {}})
        check("direct call blocked while disabled", st == 403, f"{st} {res}")

        st, settings = http(base, "PATCH", "/api/settings", {"computer_use_enabled": True})
        check("enable computer use setting", st == 200 and settings.get("computer_use_enabled") is True, str(settings))

        print("== direct MCP tools ==")
        st, res = http(base, "POST", f"/api/mcp/{cu['id']}/call", {"tool": "request_access", "arguments": {"apps": ["Claude Desktop Clone"], "reason": "test"}})
        text = " ".join(b.get("text", "") for b in res.get("content", [])) if isinstance(res, dict) else str(res)
        check("request_access succeeds", st == 200 and "Access granted" in text, text[:200])
        st, res = http(base, "POST", f"/api/mcp/{cu['id']}/call", {"tool": "screenshot", "arguments": {}})
        content = res.get("content", []) if isinstance(res, dict) else []
        img = next((b for b in content if b.get("type") == "image"), None)
        shot_text = " ".join(b.get("text", "") for b in content if b.get("type") == "text")
        png_ok = False
        png_w = png_h = 0
        if img:
            try:
                png = base64.b64decode(img["data"])
                png_w = int.from_bytes(png[16:20], "big")
                png_h = int.from_bytes(png[20:24], "big")
                png_ok = png[:8] == b"\x89PNG\r\n\x1a\n" and png_w > 0 and png_h > 0
            except Exception:
                png_ok = False
        check("screenshot returns image content", st == 200 and img is not None and img.get("mimeType") == "image/png", str(content[:1])[:200])
        check("screenshot is a valid PNG", png_ok)
        check("screenshot is a valid PNG with matching dimensions", png_ok and f"{png_w}x{png_h}" in shot_text, shot_text[:200])
        check("screenshot text reports display and masking", "display:" in shot_text.lower() and "other displays" in shot_text.lower() and "mask" in shot_text.lower(), shot_text[:240])
        st, res = http(base, "POST", f"/api/mcp/{cu['id']}/call", {"tool": "computer_batch", "arguments": {"actions": [{"action": "mouse_move", "coordinate": [60, 70]}, {"action": "left_click", "coordinate": [60, 70]}, {"action": "cursor_position"}, {"action": "screenshot", "scale": 0.5}]}})
        content = res.get("content", []) if isinstance(res, dict) else []
        joined = " ".join(b.get("text", "") for b in content if b.get("type") == "text")
        check("computer_batch succeeds with image", st == 200 and not res.get("isError") and any(b.get("type") == "image" for b in content), joined[:200])
        check("batch moved cursor to frame(60, 70)", "frame(60, 70)" in joined, joined[:200])
        check("batch cursor_position reports frame(60, 70)", "Cursor at frame(60, 70)" in joined, joined[:200])
        check("batch scaled screenshot to 640x450", "640x450" in joined, joined[:200])

        print("== display switching, zoom, drag, unicode, full control ==")
        st, res = http(base, "POST", f"/api/mcp/{cu['id']}/call", {"tool": "switch_display", "arguments": {"display": "auto"}})
        text = " ".join(b.get("text", "") for b in res.get("content", [])) if isinstance(res, dict) else str(res)
        check("switch_display auto succeeds", st == 200 and not res.get("isError") and "using" in text.lower(), text[:200])
        st, res = http(base, "POST", f"/api/mcp/{cu['id']}/call", {"tool": "switch_display", "arguments": {"display": "bogus-display-xyz"}})
        text = " ".join(b.get("text", "") for b in res.get("content", [])) if isinstance(res, dict) else str(res)
        check("switch_display bogus name returns error listing displays", st == 200 and res.get("isError") is True and "available displays" in text.lower() and "auto" in text.lower(), text[:240])
        st, res = http(base, "POST", f"/api/mcp/{cu['id']}/call", {"tool": "request_full_control", "arguments": {}})
        text = " ".join(b.get("text", "") for b in res.get("content", [])) if isinstance(res, dict) else str(res)
        check("request_full_control succeeds", st == 200 and not res.get("isError") and "full-screen control" in text.lower(), text[:200])
        st, res = http(base, "POST", f"/api/mcp/{cu['id']}/call", {"tool": "release_full_control", "arguments": {}})
        text = " ".join(b.get("text", "") for b in res.get("content", [])) if isinstance(res, dict) else str(res)
        check("release_full_control succeeds", st == 200 and not res.get("isError") and "released" in text.lower(), text[:200])
        st, res = http(base, "POST", f"/api/mcp/{cu['id']}/call", {"tool": "screenshot", "arguments": {}})
        check("full screenshot succeeds before zoom", st == 200 and not res.get("isError"), str(res)[:180])
        st, res = http(base, "POST", f"/api/mcp/{cu['id']}/call", {"tool": "zoom", "arguments": {"region": [10, 10, 210, 160]}})
        content = res.get("content", []) if isinstance(res, dict) else []
        zimg = next((b for b in content if b.get("type") == "image"), None)
        ztext = " ".join(b.get("text", "") for b in content if b.get("type") == "text")
        zoom_ok = False
        if zimg:
            try:
                zpng = base64.b64decode(zimg["data"])
                zw = int.from_bytes(zpng[16:20], "big")
                zh = int.from_bytes(zpng[20:24], "big")
                zoom_ok = zpng[:8] == b"\x89PNG\r\n\x1a\n" and zw == 200 and zh == 150
            except Exception:
                zoom_ok = False
        check("zoom returns valid PNG with requested source dimensions", st == 200 and not res.get("isError") and zoom_ok and "full screenshot" in ztext.lower(), f"{ztext[:160]} {str(zimg)[:60]}")
        st, res = http(base, "POST", f"/api/mcp/{cu['id']}/call", {"tool": "left_click_drag", "arguments": {"start_coordinate": [20, 20], "coordinate": [120, 120]}})
        text = " ".join(b.get("text", "") for b in res.get("content", [])) if isinstance(res, dict) else str(res)
        check("left_click_drag succeeds", st == 200 and not res.get("isError") and "Dragged from frame(20, 20) to frame(120, 120)" in text, text[:200])
        st, res = http(base, "POST", f"/api/mcp/{cu['id']}/call", {"tool": "left_mouse_down", "arguments": {}})
        down_ok = st == 200 and isinstance(res, dict) and not res.get("isError")
        st2, res2 = http(base, "POST", f"/api/mcp/{cu['id']}/call", {"tool": "left_mouse_up", "arguments": {}})
        up_ok = st2 == 200 and isinstance(res2, dict) and not res2.get("isError")
        check("left_mouse_down and left_mouse_up succeed", down_ok and up_ok, f"{str(res)[:120]} {str(res2)[:120]}")
        if sys.platform.startswith("linux"):
            st, res = http(base, "POST", f"/api/mcp/{cu['id']}/call", {"tool": "type", "arguments": {"text": "café"}})
            text = " ".join(b.get("text", "") for b in res.get("content", [])) if isinstance(res, dict) else str(res)
            check("type non-ASCII 'café' succeeds on Linux", st == 200 and not res.get("isError") and "Typed 4 character" in text, text[:200])

        print("== chat tool loop with mock provider ==")
        st, ep = http(base, "POST", "/api/endpoints", {"name": "CU Mock", "provider": "anthropic", "base_url": f"http://127.0.0.1:{mock_port}", "api_key": "test", "models": ["mock-claude"], "default_model": "mock-claude"})
        check("create mock endpoint", st == 200 and ep.get("id"), str(ep)[:200])
        events = stream_chat(base, {"endpoint_id": ep["id"], "model": "mock-claude", "message": "COMPUTER_USE_TEST", "mode": "chat", "permission_mode": "full", "title": "CU E2E"})
        types = [e["type"] for e in events]
        check("stream ends with done", "done" in types and "error" not in types, str([e for e in events if e["type"] == "error"])[:200])
        results = [e for e in events if e["type"] == "tool_result"]
        by_name = {e["name"]: e for e in results}
        check("model called request_access tool", "mcp__Computer_Use__request_access" in by_name and not by_name["mcp__Computer_Use__request_access"]["is_error"], str(by_name.keys()))
        shot = by_name.get("mcp__Computer_Use__screenshot")
        check("screenshot tool result includes image", shot is not None and len(shot.get("images", [])) == 1 and len(shot["images"][0]["data"]) > 100, str(shot and {k: v for k, v in shot.items() if k != "images"}))
        check("mouse_move tool called", "mcp__Computer_Use__mouse_move" in by_name and not by_name["mcp__Computer_Use__mouse_move"]["is_error"])
        done = next((e for e in events if e["type"] == "done"), None)
        check("final assistant message produced", any(e["type"] == "message" and e.get("message", {}).get("role") == "assistant" and any(b.get("type") == "text" and "Computer use test complete" in b.get("text", "") for b in e["message"].get("blocks", [])) for e in events))
        if done:
            st, detail = http(base, "GET", f"/api/conversations/{done['conversation_id']}")
            tool_msgs = [m for m in detail.get("messages", []) if m.get("role") == "tool"]
            img_blocks = [b for m in tool_msgs for b in m.get("blocks", []) if b.get("type") == "tool_result" and b.get("images")]
            check("screenshot image persisted in conversation", st == 200 and len(img_blocks) == 1 and len(img_blocks[0]["images"][0]["data"]) > 100, str(len(img_blocks)))

        print("== ask mode hides computer tools ==")
        events2 = stream_chat(base, {"endpoint_id": ep["id"], "model": "mock-claude", "message": "COMPUTER_USE_TEST", "mode": "chat", "permission_mode": "ask", "title": "CU Ask"})
        results2 = [e for e in events2 if e["type"] == "tool_result"]
        check("ask mode tool calls are unknown/denied", len(results2) >= 1 and all(e["is_error"] for e in results2), str([(e["name"], e["is_error"]) for e in results2]))
    finally:
        for p in (api, mock):
            if p is not None:
                kill_tree(p.pid)
                try:
                    p.wait(timeout=3)
                except Exception:
                    pass
        if xvfb is not None:
            kill_tree(xvfb.pid)
            try:
                xvfb.wait(timeout=3)
            except Exception:
                pass
        if os.environ.get("KEEP_TMP") == "1":
            print("Kept temp dir:", tmp)
        else:
            shutil.rmtree(tmp, ignore_errors=True)
    print(f"\nCOMPUTER USE TEST {'PASSED' if FAIL == 0 else 'FAILED'}: {PASS} passed, {FAIL} failed")
    return 0 if FAIL == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
