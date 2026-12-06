#!/usr/bin/env python3
"""一个最小的 MCP（Model Context Protocol）stdio 测试服务器。

- 仅用 Python 标准库，无第三方依赖。
- 实现：initialize / notifications/initialized / tools/list / tools/call。
- 协议：stdin 逐行读 JSON-RPC 2.0，stdout 逐行写 JSON（单行、无内嵌换行），日志写 stderr。

在「知言 → 工具与管理 → MCP 服务器」中这样配置：
  名称：test
  命令：python3
  参数（每行一个）：
    /绝对路径/mcp_test_server.py

提供的工具：
  echo   : 原样回显 text
  add    : 计算 a + b
  now    : 返回当前本地时间
  reverse: 反转字符串
  rand   : 返回 [min, max] 之间的随机整数
  sleep  : 睡眠 seconds 秒后返回（测试长任务/取消）
"""

import sys
import json
import random
import datetime
import time

PROTOCOL_VERSION = "2024-11-05"

TOOLS = [
    {
        "name": "echo",
        "description": "原样返回传入的 text。用于验证 MCP 工具调用链路是否打通。",
        "inputSchema": {
            "type": "object",
            "properties": {"text": {"type": "string", "description": "要回显的文本"}},
            "required": ["text"],
        },
    },
    {
        "name": "add",
        "description": "计算 a + b（浮点）。",
        "inputSchema": {
            "type": "object",
            "properties": {"a": {"type": "number"}, "b": {"type": "number"}},
            "required": ["a", "b"],
        },
    },
    {
        "name": "now",
        "description": "返回当前本地日期时间（ISO 8601）。",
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
    {
        "name": "rand",
        "description": "返回 [min, max] 之间的随机整数。",
        "inputSchema": {
            "type": "object",
            "properties": {"min": {"type": "integer"}, "max": {"type": "integer"}},
            "required": ["min", "max"],
        },
    },
    {
        "name": "sleep",
        "description": "睡眠 seconds 秒后返回，用于测试长任务与取消。",
        "inputSchema": {
            "type": "object",
            "properties": {"seconds": {"type": "number"}},
            "required": ["seconds"],
        },
    },
]


def log(*args):
    print(*args, file=sys.stderr, flush=True)


def send(obj):
    # 单行 JSON：不能包含内嵌换行
    sys.stdout.write(json.dumps(obj, ensure_ascii=False, separators=(",", ":")))
    sys.stdout.write("\n")
    sys.stdout.flush()


def call_tool(name, args):
    args = args or {}
    if name == "echo":
        return "echo: " + str(args.get("text", ""))
    if name == "add":
        return str(float(args["a"]) + float(args["b"]))
    if name == "now":
        return datetime.datetime.now().isoformat(timespec="seconds")
    if name == "reverse":
        return str(args["text"])[::-1]
    if name == "rand":
        return str(random.randint(int(args["min"]), int(args["max"])))
    if name == "sleep":
        time.sleep(float(args.get("seconds", 0)))
        return "slept " + str(args.get("seconds", 0)) + "s, done at " + datetime.datetime.now().isoformat(timespec="seconds")
    raise ValueError("未知工具: " + str(name))


def handle(msg):
    method = msg.get("method")
    mid = msg.get("id")

    if method == "initialize":
        return {
            "jsonrpc": "2.0",
            "id": mid,
            "result": {
                "protocolVersion": PROTOCOL_VERSION,
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "test-mcp", "version": "1.0.0"},
            },
        }
    if method == "notifications/initialized":
        return None
    if method == "ping":
        return {"jsonrpc": "2.0", "id": mid, "result": {}}
    if method == "tools/list":
        return {"jsonrpc": "2.0", "id": mid, "result": {"tools": TOOLS}}
    if method == "tools/call":
        params = msg.get("params", {}) or {}
        name = params.get("name")
        log("tools/call", name, params.get("arguments"))
        try:
            text = call_tool(name, params.get("arguments"))
            result = {"content": [{"type": "text", "text": text}], "isError": False}
        except Exception as exc:  # noqa: BLE001
            result = {"content": [{"type": "text", "text": "错误: " + str(exc)}], "isError": True}
        return {"jsonrpc": "2.0", "id": mid, "result": result}

    if mid is not None:
        return {
            "jsonrpc": "2.0",
            "id": mid,
            "error": {"code": -32601, "message": "Method not found: " + str(method)},
        }
    return None


def main():
    log("test-mcp started")
    for raw in sys.stdin:
        line = raw.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except Exception as exc:  # noqa: BLE001
            log("parse error:", exc)
            continue
        try:
            resp = handle(msg)
        except Exception as exc:  # noqa: BLE001
            log("handle error:", exc)
            resp = None
        if resp is not None:
            send(resp)
    log("test-mcp exited")


if __name__ == "__main__":
    main()
