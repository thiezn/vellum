#!/usr/bin/env python3
"""Minimal stdio client for Xcode's MCP server (`xcrun mcpbridge`).

For sessions in which the Xcode tools are not registered natively.
  Tools/xcode-mcp.py list
  Tools/xcode-mcp.py call BuildProject '{"workspaceIdentifier":"windowtab-..."}' [NAME JSON ...]
  Tools/xcode-mcp.py doc "search query" [Framework ...]
"""
import json, queue, subprocess, sys, threading

p = subprocess.Popen(["xcrun", "mcpbridge"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)
q = queue.Queue()
threading.Thread(target=lambda: [q.put(l) for l in p.stdout], daemon=True).start()
n = 0


def send(m):
    p.stdin.write(json.dumps(m) + "\n")
    p.stdin.flush()


def req(method, params, timeout=900):
    global n
    n += 1
    send({"jsonrpc": "2.0", "id": n, "method": method, "params": params})
    while True:
        m = json.loads(q.get(timeout=timeout))
        if m.get("id") == n and "method" not in m:
            return m


def show(r):
    if "error" in r:
        print("ERROR", r["error"])
    for c in r.get("result", {}).get("content", []):
        t = c.get("text", f"<{c.get('type')}>")
        try:
            print(json.dumps(json.loads(t), indent=1, ensure_ascii=False))
        except ValueError:
            print(t)


try:
    req("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "vellum-tools", "version": "1"}}, 60)
    send({"jsonrpc": "2.0", "method": "notifications/initialized"})
    cmd, a = sys.argv[1], sys.argv[2:]
    if cmd == "list":
        for t in req("tools/list", {})["result"]["tools"]:
            print(t["name"], json.dumps(t["inputSchema"].get("properties", {})))
    elif cmd == "doc":
        args = {"query": a[0]}
        if a[1:]:
            args["frameworks"] = a[1:]
        r = req("tools/call", {"name": "DocumentationSearch", "arguments": args})
        for d in json.loads(r["result"]["content"][0]["text"])["documents"]:
            print(f"## {d['title']}  {d['uri']}\n{d['contents']}\n")
    else:
        for k in range(0, len(a), 2):
            print("==", a[k])
            show(req("tools/call", {"name": a[k], "arguments": json.loads(a[k + 1])}))
finally:
    p.kill()
