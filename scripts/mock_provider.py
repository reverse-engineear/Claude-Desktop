#!/usr/bin/env python3
"""Mock Anthropic Messages + OpenAI Chat Completions provider used by smoke tests.

Usage: python3 mock_provider.py <port>
"""
import json
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


def sse(obj):
    return f"event: mock\ndata: {json.dumps(obj)}\n\n"


def anthropic_text(text):
    out = sse({"type": "message_start", "message": {"id": "msg_mock", "model": "mock", "usage": {"input_tokens": 10, "output_tokens": 1}}})
    out += sse({"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}})
    out += sse({"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": text}})
    out += sse({"type": "content_block_stop", "index": 0})
    out += sse({"type": "message_delta", "delta": {"stop_reason": "end_turn"}, "usage": {"output_tokens": 8}})
    out += sse({"type": "message_stop"})
    return out


def anthropic_tool(tool_id, name, tool_input, think="Planning the call."):
    out = sse({"type": "message_start", "message": {"id": "msg_mock_tool", "model": "mock", "usage": {"input_tokens": 12, "output_tokens": 1}}})
    out += sse({"type": "content_block_start", "index": 0, "content_block": {"type": "thinking", "thinking": ""}})
    out += sse({"type": "content_block_delta", "index": 0, "delta": {"type": "thinking_delta", "thinking": think}})
    out += sse({"type": "content_block_stop", "index": 0})
    out += sse({"type": "content_block_start", "index": 1, "content_block": {"type": "text", "text": ""}})
    out += sse({"type": "content_block_delta", "index": 1, "delta": {"type": "text_delta", "text": f"Calling {name}."}})
    out += sse({"type": "content_block_stop", "index": 1})
    out += sse({"type": "content_block_start", "index": 2, "content_block": {"type": "tool_use", "id": tool_id, "name": name, "input": {}}})
    partial = json.dumps(tool_input)
    out += sse({"type": "content_block_delta", "index": 2, "delta": {"type": "input_json_delta", "partial_json": partial}})
    out += sse({"type": "content_block_stop", "index": 2})
    out += sse({"type": "message_delta", "delta": {"stop_reason": "tool_use"}, "usage": {"output_tokens": 20}})
    out += sse({"type": "message_stop"})
    return out


def last_user_text(messages):
    for m in reversed(messages or []):
        if m.get("role") != "user":
            continue
        c = m.get("content")
        if isinstance(c, str):
            return c
        if isinstance(c, list):
            parts = [b.get("text", "") for b in c if isinstance(b, dict) and b.get("type") == "text"]
            if parts:
                return "\n".join(parts)
        return ""
    return ""


def tool_results(messages):
    out = []
    for m in messages or []:
        c = m.get("content")
        if isinstance(c, list):
            for b in c:
                if isinstance(b, dict) and b.get("type") == "tool_result":
                    out.append((b.get("tool_use_id"), b.get("content"), b.get("is_error")))
    return out


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        pass

    def _read_body(self):
        n = int(self.headers.get("Content-Length", "0") or 0)
        raw = self.rfile.read(n) if n else b"{}"
        try:
            return json.loads(raw or b"{}")
        except Exception:
            return {}

    def _send(self, status, body, ctype="application/json"):
        if isinstance(body, (dict, list)):
            body = json.dumps(body)
        data = body.encode()
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(data)
        self.close_connection = True

    def _sse(self, body):
        data = body.encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(data)
        self.close_connection = True

    def do_GET(self):
        if self.path.startswith("/v1/models"):
            self._send(200, {"data": [{"id": "mock-model-1", "display_name": "Mock Model 1"}, {"id": "mock-model-2", "display_name": "Mock Model 2"}]})
        else:
            self._send(404, {"error": "not found"})

    def do_POST(self):
        body = self._read_body()
        path = self.path.split("?")[0]
        if path == "/v1/messages":
            self.handle_anthropic(body)
        elif path.endswith("/chat/completions"):
            self.handle_openai(body)
        else:
            self._send(404, {"error": {"message": "not found"}})

    def handle_anthropic(self, body):
        msgs = body.get("messages") or []
        last = msgs[-1] if msgs else {}
        last_content = last.get("content")
        last_results = []
        if isinstance(last_content, list):
            for b in last_content:
                if isinstance(b, dict) and b.get("type") == "tool_result":
                    last_results.append(b)
        if last_results:
            ids = [b.get("tool_use_id") for b in last_results]
            if "toolu_cu_access" in ids:
                self._sse(anthropic_tool("toolu_cu_shot", "mcp__Computer_Use__screenshot", {}))
                return
            if "toolu_cu_shot" in ids:
                self._sse(anthropic_tool("toolu_cu_move", "mcp__Computer_Use__mouse_move", {"coordinate": [120, 140]}))
                return
            if "toolu_cu_move" in ids:
                self._sse(anthropic_text("Computer use test complete: screenshot captured and pointer moved."))
                return
            if "toolu_write" in ids:
                self._sse(anthropic_text("Wrote the file with write_file."))
                return
            if "toolu_remember" in ids:
                lines = [
                    "# Demo artifact generated by the mock provider",
                    "def greet(name: str) -> str:",
                    "    message = f'Hello, {name}!'",
                    "    print(message)",
                    "    return message",
                    "",
                    "if __name__ == '__main__':",
                    "    greet('from mock')",
                ]
                content = "Remembered!\n\n```python\n" + "\n".join(lines) + "\n```\n"
                self._sse(anthropic_text(content))
                return
            self._sse(anthropic_text("Tool finished."))
            return
        text = last_user_text(msgs)
        if "COMPUTER_USE_TEST" in text:
            self._sse(anthropic_tool("toolu_cu_access", "mcp__Computer_Use__request_access", {"apps": ["Claude Desktop Clone"], "reason": "verify computer use"}))
            return
        if "WRITE_TEST" in text:
            self._sse(anthropic_tool("toolu_write", "write_file", {"path": "hello.txt", "content": "hi from tool"}))
            return
        if "Remember that I like Rust" in text:
            self._sse(anthropic_tool("toolu_remember", "remember", {"content": "User likes Rust"}))
            return
        self._sse(anthropic_text("Mock Anthropic reply."))

    def handle_openai(self, body):
        msgs = body.get("messages") or []
        if msgs and msgs[0].get("role") == "system":
            msgs = msgs[1:]
        text = last_user_text(msgs)
        reply = "Hello from mock OpenAI." if "Say hi" in text else "Mock OpenAI reply."
        chunks = [
            {"choices": [{"index": 0, "delta": {"role": "assistant", "content": reply[:8]}, "finish_reason": None}]},
            {"choices": [{"index": 0, "delta": {"content": reply[8:]}, "finish_reason": None}]},
            {"choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}], "usage": {"prompt_tokens": 9, "completion_tokens": 4}},
        ]
        out = "".join(f"data: {json.dumps(c)}\n\n" for c in chunks) + "data: [DONE]\n\n"
        self._sse(out)


def main():
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 18999
    server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    print(f"mock provider listening on {port}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
