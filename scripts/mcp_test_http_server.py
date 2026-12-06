#!/usr/bin/env python3
"""一个最小的 MCP「Streamable HTTP」测试服务器（Python 标准库，无依赖）。

- 端点：POST http://127.0.0.1:<port>/mcp
- 协议：JSON-RPC 2.0；响应为 application/json（单帧）。
- 实现：initialize / notifications/initialized / tools/list / tools/call。

在「知言 → 工具与管理 → MCP 服务器」中这样配置：
  名称：test-http
  接入形式：HTTP 接口
  URL：http://127.0.0.1:8765/mcp

运行：
  python3 scripts/mcp_test_http_server.py            # 默认端口 8765
  python3 scripts/mcp_test_http_server.py 9000       # 指定端口
"""

import sys
import json
import random
import datetime
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PROTOCOL_VERSION = "2024-11-05"
SESSION_ID = "test-session-1"

TOOLS = [
    {
        "name": "echo",
        "description": "原样返回传入的 text（HTTP 版）。",
        "inputSchema": {
            "type": "object",
            "properties": {"text": {"type": "string"}},
            "required": ["text"],
        },
    },
    {
        "name": "add",
        "description": "计算 a + b。",
        "inputSchema": {
            "type": "object",
            "properties": {"a": {"type": "number"}, "b": {"type": "number"}},
            "required": ["a", "b"],
        },
    },
    {
        "name": "now",
        "description": "返回当前本地日期时间。",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "reverse",
        "description": "反转字符串。",
        "inputSchema": {
            "type": "object",
            "properties": {"text": {"type": "string"}},
            "required": ["text"],
        },
    },
]


def call_tool(name, args):
    args = args or {}
    if name == "echo":
        return "echo(http): " + str(args.get("text", ""))
    if name == "add":
        return str(float(args["a"]) + float(args["b"]))
    if name == "now":
        return datetime.datetime.now().isoformat(timespec="seconds")
    if name == "reverse":
        return str(args["text"])[::-1]
    if name == "rand":
        return str(random.randint(int(args["min"]), int(args["max"])))
    raise ValueError("未知工具: " + str(name))


class Handler(BaseHTTPRequestHandler):
    def _send(self, obj, status=200, session=None):
        body = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        if session:
            self.send_header("Mcp-Session-Id", session)
        self.end_headers()
        if body:
            self.wfile.write(body)

    def do_POST(self):
        if self.path.rstrip("/") not in ("/mcp", ""):
            self._send({"error": "not found"}, status=404)
            return

        length = int(self.headers.get("Content-Length", 0))
        raw = self.rfile.read(length) if length else b""
        try:
            msg = json.loads(raw.decode("utf-8"))
        except Exception as exc:  # noqa: BLE001
            self._send({"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "parse error: " + str(exc)}})
            return

        method = msg.get("method")
        mid = msg.get("id")

        if method == "initialize":
            self._send(
                {
                    "jsonrpc": "2.0",
                    "id": mid,
                    "result": {
                        "protocolVersion": PROTOCOL_VERSION,
                        "capabilities": {"tools": {}},
                        "serverInfo": {"name": "test-mcp-http", "version": "1.0.0"},
                    },
                },
                session=SESSION_ID,
            )
        elif method in ("notifications/initialized", "notifications/cancelled"):
            self._send({}, status=202)
        elif method == "ping":
            self._send({"jsonrpc": "2.0", "id": mid, "result": {}})
        elif method == "tools/list":
            self._send({"jsonrpc": "2.0", "id": mid, "result": {"tools": TOOLS}})
        elif method == "tools/call":
            params = msg.get("params") or {}
            try:
                text = call_tool(params.get("name"), params.get("arguments"))
                result = {"content": [{"type": "text", "text": text}], "isError": False}
            except Exception as exc:  # noqa: BLE001
                result = {"content": [{"type": "text", "text": "错误: " + str(exc)}], "isError": True}
            self._send({"jsonrpc": "2.0", "id": mid, "result": result})
        elif mid is not None:
            self._send({"jsonrpc": "2.0", "id": mid, "error": {"code": -32601, "message": "Method not found: " + str(method)}})
        else:
            self._send({}, status=202)

    def log_message(self, *args):  # 静默默认日志
        pass


def main():
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8765
    print(f"test-mcp-http listening on http://127.0.0.1:{port}/mcp", file=sys.stderr, flush=True)
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()


if __name__ == "__main__":
    main()
