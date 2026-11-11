#!/usr/bin/env python3
"""The workflow's hand-in tools, an MCP server over stdio (newline-delimited JSON-RPC). An agent ends its work by calling one:
`commit_message` (developer) or `verdict` (reviewer). The server only checks the form and answers; it keeps no state: the pipeline
hook reads the call from the agent's transcript when the agent stops. Started by Claude Code for the subagent whose file names it
(`mcpServers` of .claude/agents/<name>.md); the agent's `tools:` line names the one it may call."""
import json
import sys

TOOLS = {
    "commit_message": {
        "description": "Your last act: hand in the commit message, one line under 72 characters (it is the commit subject and the "
                       "pull request title). Then stop.",
        "inputSchema": {"type": "object", "properties": {"message": {"type": "string", "maxLength": 72}}, "required": ["message"]},
    },
    "verdict": {
        "description": "Your last act: hand in the review. approve takes no changes; request-changes takes one entry per change "
                       "that must be made before the merge (at most 8, file names relative to the project root). Then stop.",
        "inputSchema": {"type": "object", "properties": {
            "verdict": {"type": "string", "enum": ["approve", "request-changes"]},
            "changes": {"type": "array", "maxItems": 8, "items": {"type": "object", "properties": {
                "file": {"type": "string"}, "change": {"type": "string"}}, "required": ["file", "change"]}}},
            "required": ["verdict"]},
    },
}


def problem(name, args):
    """What is wrong with a call, or None."""
    if name == "commit_message":
        m = args.get("message")
        if not isinstance(m, str) or not m.strip():
            return "give a message"
        if "\n" in m.strip() or len(m.strip()) > 72:
            return "the message is one line of at most 72 characters"
    elif name == "verdict":
        v, ch = args.get("verdict"), args.get("changes") or []
        if v not in ("approve", "request-changes"):
            return "verdict is approve or request-changes"
        if v == "approve" and ch:
            return "an approval takes no changes"
        if v == "request-changes" and not 1 <= len(ch) <= 8:
            return "request-changes takes 1 to 8 changes"
        if any(not isinstance(c, dict) or not str(c.get("file", "")).strip() or not str(c.get("change", "")).strip() for c in ch):
            return "each change names a file and what must change"
    return None


def handle(msg):
    method, params = msg.get("method"), msg.get("params") or {}
    if method == "initialize":
        return {"protocolVersion": params.get("protocolVersion", "2025-06-18"), "capabilities": {"tools": {}},
                "serverInfo": {"name": "wf", "version": "1"}}
    if method == "ping":
        return {}
    if method == "tools/list":
        return {"tools": [{"name": n, **t} for n, t in TOOLS.items()]}
    if method == "tools/call":
        name = params.get("name")
        if name not in TOOLS:
            return {"content": [{"type": "text", "text": f"no tool {name}"}], "isError": True}
        why = problem(name, params.get("arguments") or {})
        if why:
            return {"content": [{"type": "text", "text": why}], "isError": True}
        return {"content": [{"type": "text", "text": "Handed in. Stop now."}]}
    raise LookupError(method)


def main():
    for line in sys.stdin:
        if not line.strip():
            continue
        try:
            msg = json.loads(line)
        except ValueError:
            continue
        if "id" not in msg:   # a notification (initialized, cancelled): no answer
            continue
        try:
            reply = {"jsonrpc": "2.0", "id": msg["id"], "result": handle(msg)}
        except LookupError:
            reply = {"jsonrpc": "2.0", "id": msg["id"], "error": {"code": -32601, "message": "method not found"}}
        sys.stdout.write(json.dumps(reply) + "\n")
        sys.stdout.flush()


if __name__ == "__main__":
    main()
