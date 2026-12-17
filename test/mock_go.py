#!/usr/bin/env python3
"""Stand-in for OpenCode Go, for tests of claude-go. No network needed.

Usage: mock_go.py PORT

Serves what claude-go and Claude Code use of Go:
  GET  /v1/models                          the model list in $MOCK_MODELS (default:
                                           test/fixtures/go-models.json), sent as it is.
                                           Like Go, it answers a request with no key, and
                                           401 to one with a wrong key.
  POST /anthropic/v1/messages              Anthropic Messages, streaming or not
  POST /anthropic/v1/messages/count_tokens
  HEAD on any path                         200, as for Claude Code's preconnect
Any other path is a 404, so a request sent to the wrong place fails the test.

Every request, whatever its method, is logged in full to $MOCK_LOG, one JSON
line each (method, path, headers, model, system text, message text, tool
names), so tests can assert on exactly what reached Go. POSTs need the key
$MOCK_KEY (default test-go-key), as a Bearer token or in x-api-key.

Replies:
  - "pong" by default, naming the model asked for, or $MOCK_REPLY_MODEL when set;
  - with $MOCK_TOOL set to {"name": ..., "input": {...}}, the first reply is that
    tool call; once Claude Code sends the tool result back, the reply echoes it
    as "TOOL_RESULT<<...>>" so tests can see what the tool produced (or why it
    was refused).
"""
import json
import os
import sys
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

LOG_PATH = os.environ.get("MOCK_LOG", os.devnull)
MODELS_PATH = Path(os.environ.get("MOCK_MODELS") or Path(__file__).resolve().parent / "fixtures" / "go-models.json")
KEY = os.environ.get("MOCK_KEY", "test-go-key")
REPLY_MODEL = os.environ.get("MOCK_REPLY_MODEL", "")
TOOL = json.loads(os.environ["MOCK_TOOL"]) if os.environ.get("MOCK_TOOL") else None


def text_of(content):
    """The text of a message's content, with tool calls and results marked."""
    if isinstance(content, str):
        return content
    parts = []
    for block in content or []:
        block_type = block.get("type")
        if block_type == "text":
            parts.append(block.get("text", ""))
        elif block_type == "tool_result":
            parts.append("TOOL_RESULT:" + text_of(block.get("content")))
        elif block_type == "tool_use":
            parts.append("TOOL_USE:" + json.dumps(block.get("input")))
    return "\n".join(parts)


class MockGo(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def _send(self, code, body, content_type="application/json"):
        self.send_response(code)
        self.send_header("content-type", content_type)
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _json(self, code, obj):
        self._send(code, json.dumps(obj).encode())

    def _key_given(self):
        authorization = self.headers.get("authorization", "")
        return authorization[len("Bearer "):] if authorization.startswith("Bearer ") else self.headers.get("x-api-key")

    def _log(self, body):
        system = body.get("system") or ""
        if not isinstance(system, str):
            system = "\n".join(block.get("text", "") for block in system)
        with open(LOG_PATH, "a", encoding="utf-8") as log_file:
            log_file.write(json.dumps({
                "method": self.command,
                "path": self.path.split("?")[0],
                "headers": {name.lower(): value for name, value in self.headers.items()},
                "model": body.get("model"),
                "system": system,
                "messages": [{"role": message.get("role"), "text": text_of(message.get("content"))} for message in body.get("messages", [])],
                "tools": [tool.get("name") for tool in body.get("tools") or []],
            }) + "\n")

    def do_HEAD(self):
        self._log({})
        self.send_response(200)
        self.send_header("content-length", "0")
        self.end_headers()

    def do_GET(self):
        self._log({})
        if self.path.split("?")[0] != "/v1/models":
            return self._json(404, {"error": "no such path"})
        if self._key_given() not in (None, KEY):
            return self._json(401, {"error": "invalid key"})
        self._send(200, MODELS_PATH.read_bytes())

    def do_POST(self):
        length = int(self.headers.get("content-length", 0))
        body = json.loads(self.rfile.read(length) or b"{}")
        path = self.path.split("?")[0]
        messages = body.get("messages", [])
        self._log(body)
        if path not in ("/anthropic/v1/messages", "/anthropic/v1/messages/count_tokens"):
            return self._json(404, {"type": "error", "error": {"type": "not_found_error", "message": path}})
        if self._key_given() != KEY:
            # It repeats the key it was given, so tests can check that claude-go never shows Go's echo of it.
            return self._json(401, {"type": "error", "error": {"type": "authentication_error", "message": f"bad key {self._key_given()}"}})
        if path.endswith("/count_tokens"):
            return self._json(200, {"input_tokens": 42})

        users = [message for message in messages if message.get("role") == "user"]
        last = text_of(users[-1].get("content")) if users else ""
        tools = [tool.get("name") for tool in body.get("tools") or []]
        if "TOOL_RESULT:" in last:
            content = [{"type": "text", "text": "TOOL_RESULT<<" + last[last.find("TOOL_RESULT:") + 12:] + ">>"}]
            stop = "end_turn"
        elif TOOL and TOOL["name"] in tools:
            content = [{"type": "tool_use", "id": "toolu_" + uuid.uuid4().hex[:12], "name": TOOL["name"], "input": TOOL["input"]}]
            stop = "tool_use"
        else:
            content, stop = [{"type": "text", "text": "pong"}], "end_turn"
        reply = {"id": "msg_" + uuid.uuid4().hex[:12], "type": "message", "role": "assistant",
                 "model": REPLY_MODEL or body.get("model"), "content": content, "stop_reason": stop,
                 "stop_sequence": None, "usage": {"input_tokens": 10, "output_tokens": 5}}
        if not body.get("stream"):
            return self._json(200, reply)

        self.send_response(200)
        self.send_header("content-type", "text/event-stream")
        self.send_header("connection", "close")
        self.end_headers()
        self.close_connection = True

        def event(name, data):
            self.wfile.write(f"event: {name}\ndata: {json.dumps(data)}\n\n".encode())
            self.wfile.flush()

        event("message_start", {"type": "message_start", "message": {**reply, "content": [], "stop_reason": None}})
        for index, block in enumerate(content):
            if block["type"] == "text":
                event("content_block_start", {"type": "content_block_start", "index": index, "content_block": {"type": "text", "text": ""}})
                event("content_block_delta", {"type": "content_block_delta", "index": index, "delta": {"type": "text_delta", "text": block["text"]}})
            else:
                event("content_block_start", {"type": "content_block_start", "index": index, "content_block": {**block, "input": {}}})
                event("content_block_delta", {"type": "content_block_delta", "index": index,
                                              "delta": {"type": "input_json_delta", "partial_json": json.dumps(block["input"])}})
            event("content_block_stop", {"type": "content_block_stop", "index": index})
        event("message_delta", {"type": "message_delta", "delta": {"stop_reason": stop, "stop_sequence": None}, "usage": {"output_tokens": 5}})
        event("message_stop", {"type": "message_stop"})


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), MockGo).serve_forever()
