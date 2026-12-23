#!/usr/bin/env python3
"""Zero-dependency MCP stdio server bundled with Claude Desktop Clone.

It implements the Model Context Protocol JSON-RPC handshake, tool discovery, tool calls,
resources and prompts over newline-delimited stdin/stdout. Logs go to stderr only.
"""
import ast
import datetime as dt
import json
import operator
import os
import sys
from pathlib import Path

SERVER_NAME = "claude-clone-local-tools"
SERVER_VERSION = "1.0.0"
DEFAULT_PROTOCOL = "2025-06-18"
DATA_DIR = Path(os.environ.get("CLAUDE_CLONE_DEMO_DIR", str(Path.home() / ".claude-desktop-clone")))
NOTES_FILE = DATA_DIR / "demo_notes.json"

TOOLS = [
    {
        "name": "echo",
        "description": "Echo a message back. Useful for checking that the MCP connection works.",
        "inputSchema": {
            "type": "object",
            "properties": {"text": {"type": "string", "description": "Text to echo"}},
            "required": ["text"],
        },
    },
    {
        "name": "get_time",
        "description": "Return the current date and time in ISO-8601 form.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "calculate",
        "description": "Evaluate a safe arithmetic expression (+, -, *, /, //, %, **, parentheses, abs, round, min, max).",
        "inputSchema": {
            "type": "object",
            "properties": {"expression": {"type": "string", "description": "Arithmetic expression"}},
            "required": ["expression"],
        },
    },
    {
        "name": "save_note",
        "description": "Save or update a note in the local demo notebook.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "title": {"type": "string"},
                "content": {"type": "string"},
            },
            "required": ["title", "content"],
        },
    },
    {
        "name": "list_notes",
        "description": "List the titles and sizes of all notes in the local demo notebook.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "read_note",
        "description": "Read a note by title from the local demo notebook.",
        "inputSchema": {
            "type": "object",
            "properties": {"title": {"type": "string"}},
            "required": ["title"],
        },
    },
]

BIN_OPS = {
    ast.Add: operator.add,
    ast.Sub: operator.sub,
    ast.Mult: operator.mul,
    ast.Div: operator.truediv,
    ast.FloorDiv: operator.floordiv,
    ast.Mod: operator.mod,
    ast.Pow: operator.pow,
}
UNARY_OPS = {ast.UAdd: operator.pos, ast.USub: operator.neg}


def safe_eval(node):
    if isinstance(node, ast.Expression):
        return safe_eval(node.body)
    if isinstance(node, ast.Constant) and isinstance(node.value, (int, float)):
        return node.value
    if isinstance(node, ast.BinOp) and type(node.op) in BIN_OPS:
        left, right = safe_eval(node.left), safe_eval(node.right)
        if isinstance(node.op, ast.Pow) and abs(right) > 1000:
            raise ValueError("exponent too large")
        return BIN_OPS[type(node.op)](left, right)
    if isinstance(node, ast.UnaryOp) and type(node.op) in UNARY_OPS:
        return UNARY_OPS[type(node.op)](safe_eval(node.operand))
    if isinstance(node, ast.Call) and isinstance(node.func, ast.Name):
        fns = {"abs": abs, "round": round, "min": min, "max": max, "int": int, "float": float}
        if node.func.id in fns and not node.keywords:
            return fns[node.func.id](*[safe_eval(a) for a in node.args])
    raise ValueError("unsupported expression")


def load_notes():
    try:
        data = json.loads(NOTES_FILE.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


def save_notes(notes):
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    tmp = NOTES_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(notes, indent=2, ensure_ascii=False), encoding="utf-8")
    tmp.replace(NOTES_FILE)


def text_result(text, is_error=False):
    return {"content": [{"type": "text", "text": str(text)}], "isError": is_error}


def call_tool(name, args):
    args = args or {}
    try:
        if name == "echo":
            return text_result(args.get("text", ""))
        if name == "get_time":
            return text_result(dt.datetime.now().astimezone().isoformat(timespec="seconds"))
        if name == "calculate":
            expr = str(args.get("expression", ""))
            if len(expr) > 300:
                return text_result("Expression too long", True)
            return text_result(safe_eval(ast.parse(expr, mode="eval")))
        if name == "save_note":
            title = str(args.get("title", "")).strip()
            if not title:
                return text_result("title is required", True)
            notes = load_notes()
            notes[title] = str(args.get("content", ""))
            save_notes(notes)
            return text_result(f"Saved note '{title}' ({len(notes[title])} characters).")
        if name == "list_notes":
            notes = load_notes()
            if not notes:
                return text_result("No notes yet. Use save_note to create one.")
            return text_result("\n".join(f"- {t} ({len(c)} chars)" for t, c in sorted(notes.items())))
        if name == "read_note":
            notes = load_notes()
            title = str(args.get("title", ""))
            return text_result(notes[title]) if title in notes else text_result(f"Note '{title}' not found", True)
        return text_result(f"Unknown tool: {name}", True)
    except Exception as exc:
        return text_result(f"{type(exc).__name__}: {exc}", True)


def handle(msg):
    method = msg.get("method")
    mid = msg.get("id")
    params = msg.get("params") or {}
    if mid is None:
        return None  # notification
    if method == "initialize":
        version = params.get("protocolVersion") or DEFAULT_PROTOCOL
        return {
            "jsonrpc": "2.0",
            "id": mid,
            "result": {
                "protocolVersion": version,
                "capabilities": {"tools": {"listChanged": False}, "resources": {}, "prompts": {}},
                "serverInfo": {"name": SERVER_NAME, "version": SERVER_VERSION},
                "instructions": "Local demo tools: echo, time, arithmetic and a tiny note notebook.",
            },
        }
    if method == "ping":
        return {"jsonrpc": "2.0", "id": mid, "result": {}}
    if method == "tools/list":
        return {"jsonrpc": "2.0", "id": mid, "result": {"tools": TOOLS}}
    if method == "tools/call":
        return {"jsonrpc": "2.0", "id": mid, "result": call_tool(params.get("name"), params.get("arguments"))}
    if method == "resources/list":
        return {
            "jsonrpc": "2.0",
            "id": mid,
            "result": {
                "resources": [
                    {"uri": "demo://about", "name": "About Local Tools", "description": "Information about this MCP server", "mimeType": "text/markdown"},
                    {"uri": "notes://all", "name": "All notes", "description": "Every saved note as JSON", "mimeType": "application/json"},
                ]
            },
        }
    if method == "resources/read":
        uri = params.get("uri", "")
        if uri == "demo://about":
            text = "# Local Tools (Demo)\n\nA zero-dependency MCP server bundled with Claude Desktop Clone. It provides echo, time, calculator and notes tools."
        elif uri == "notes://all":
            text = json.dumps(load_notes(), indent=2, ensure_ascii=False)
        else:
            return {"jsonrpc": "2.0", "id": mid, "error": {"code": -32002, "message": f"Resource not found: {uri}"}}
        return {"jsonrpc": "2.0", "id": mid, "result": {"contents": [{"uri": uri, "mimeType": "text/plain", "text": text}]}}
    if method == "prompts/list":
        return {
            "jsonrpc": "2.0",
            "id": mid,
            "result": {
                "prompts": [
                    {
                        "name": "summarize_notes",
                        "description": "Summarize everything in the notebook",
                        "arguments": [{"name": "style", "description": "Summary style", "required": False}],
                    }
                ]
            },
        }
    if method == "prompts/get":
        style = (params.get("arguments") or {}).get("style", "concise")
        notes = load_notes()
        return {
            "jsonrpc": "2.0",
            "id": mid,
            "result": {
                "description": "Summarize notes",
                "messages": [
                    {
                        "role": "user",
                        "content": {"type": "text", "text": f"Summarize these notes in a {style} style:\n{json.dumps(notes, ensure_ascii=False)}"},
                    }
                ],
            },
        }
    return {"jsonrpc": "2.0", "id": mid, "error": {"code": -32601, "message": f"Method not found: {method}"}}


def main():
    for raw in sys.stdin:
        raw = raw.strip()
        if not raw:
            continue
        try:
            msg = json.loads(raw)
        except Exception as exc:
            print(f"invalid json: {exc}", file=sys.stderr)
            continue
        # Support JSON-RPC batches as well as single messages.
        if isinstance(msg, list):
            replies = [r for r in (handle(m) for m in msg) if r is not None]
            if replies:
                sys.stdout.write(json.dumps(replies) + "\n")
        else:
            reply = handle(msg)
            if reply is not None:
                sys.stdout.write(json.dumps(reply, ensure_ascii=False) + "\n")
        sys.stdout.flush()


if __name__ == "__main__":
    main()
