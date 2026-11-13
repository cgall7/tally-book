#!/usr/bin/env python3
"""Minimal local CLI for the Tally Book MCP helper.

Talks JSON-RPC over stdio to Tally Book.app/Contents/MacOS/tallybook-mcp, so an agent can
read and populate a *running, unlocked* Tally Book environment without wiring a client.

The profile (bearer credential) is created in Tally Book: Settings -> Agent access ->
Create editing connection. This script only reads it; it never opens a vault.

Usage:
  tallybook_cli.py profiles                        # list local connection profiles
  tallybook_cli.py tools                           # list tool names
  tallybook_cli.py status                          # get_status
  tallybook_cli.py accounts                        # list_accounts
  tallybook_cli.py categories                      # list_categories
  tallybook_cli.py call <tool> '<json-args>'       # call a tool (environment_id filled in)
  tallybook_cli.py batch <file.jsonl> [--stop]     # one {"tool":..,"args":{..}} per line
  tallybook_cli.py new-key                         # print a fresh idempotency key

Options: --profile PATH (default: newest profile for the newest environment),
         --raw (print the transport envelope instead of result data).
"""
from __future__ import annotations

import argparse
import json
import os
import select
import subprocess
import sys
import time
import uuid
from pathlib import Path

HELPER = Path("/Users/coling/Documents/ChatGPT/Personal_Finance/dist/Tally Book.app/Contents/MacOS/tallybook-mcp")
CONNECTIONS = Path.home() / "Library/Application Support/Tally Book/Connections"


def find_profiles() -> list[Path]:
    if not CONNECTIONS.is_dir():
        return []
    return sorted(CONNECTIONS.glob("*.json"), key=lambda p: p.stat().st_mtime, reverse=True)


def load_profile(path: Path | None) -> dict:
    if path is None:
        found = find_profiles()
        if not found:
            fail("No connection profile found. In Tally Book: Settings -> Agent access -> Create editing connection.")
        path = found[0]
    data = json.loads(path.read_text())
    for key in ("environmentID", "token", "socketPath"):
        if not data.get(key):
            fail(f"Profile {path} is missing {key}. Re-export it from Tally Book Settings.")
    data["_path"] = str(path)
    return data


def fail(message: str, code: int = 1):
    print(f"error: {message}", file=sys.stderr)
    raise SystemExit(code)


class Client:
    def __init__(self, profile: dict):
        self.profile = profile
        self.proc = subprocess.Popen(
            [str(HELPER), "--config", profile["_path"]],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        )
        self.buffer = b""
        self.seq = 0
        self.request("initialize", {
            "protocolVersion": "2025-11-25", "capabilities": {},
            "clientInfo": {"name": "tallybook-cli", "version": "1.0"},
        })
        self.notify("notifications/initialized")

    def send(self, payload: dict):
        assert self.proc.stdin
        self.proc.stdin.write(json.dumps(payload, separators=(",", ":")).encode() + b"\n")
        self.proc.stdin.flush()

    def notify(self, method: str, params: dict | None = None):
        self.send({"jsonrpc": "2.0", "method": method, "params": params or {}})

    def request(self, method: str, params: dict | None = None) -> dict:
        assert self.proc.stdout
        self.seq += 1
        self.send({"jsonrpc": "2.0", "id": self.seq, "method": method, "params": params or {}})
        deadline = time.monotonic() + 60
        while time.monotonic() < deadline:
            while b"\n" in self.buffer:
                line, self.buffer = self.buffer.split(b"\n", 1)
                if not line.strip():
                    continue
                payload = json.loads(line)
                if payload.get("id") == self.seq:
                    if "error" in payload:
                        fail(f"protocol error for {method}: {payload['error']}")
                    return payload["result"]
            ready, _, _ = select.select([self.proc.stdout], [], [], max(0, deadline - time.monotonic()))
            if not ready:
                break
            chunk = os.read(self.proc.stdout.fileno(), 65536)
            if not chunk:
                fail("helper closed stdout: " + (self.proc.stderr.read().decode() if self.proc.stderr else ""))
            self.buffer += chunk
        fail(f"timed out waiting for {method}")

    def call(self, tool: str, args: dict | None = None) -> tuple[bool, dict]:
        payload = dict(args or {})
        payload["environment_id"] = self.profile["environmentID"]
        result = self.request("tools/call", {"name": tool, "arguments": payload})
        body = result.get("structuredContent")
        if body is None:
            text = "".join(c.get("text", "") for c in result.get("content", []))
            try:
                body = json.loads(text)
            except json.JSONDecodeError:
                body = {"raw": text}
        return (not result.get("isError", False)), body

    def close(self):
        try:
            if self.proc.stdin:
                self.proc.stdin.close()
            self.proc.wait(timeout=10)
        except Exception:
            self.proc.kill()


def emit(success: bool, body: dict, raw: bool):
    out = body if raw else body.get("data", body.get("error", body))
    print(json.dumps(out, indent=2, sort_keys=True))
    return 0 if success else 2


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(add_help=True)
    parser.add_argument("--profile", type=Path)
    parser.add_argument("--raw", action="store_true")
    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("profiles")
    sub.add_parser("tools")
    for name in ("status", "accounts", "categories", "overview", "rules", "goals"):
        sub.add_parser(name)
    call = sub.add_parser("call")
    call.add_argument("tool")
    call.add_argument("args", nargs="?", default="{}")
    batch = sub.add_parser("batch")
    batch.add_argument("file", type=Path)
    batch.add_argument("--stop", action="store_true", help="stop at the first failed call")
    sub.add_parser("new-key")
    ns = parser.parse_args(argv)

    if ns.cmd == "profiles":
        for path in find_profiles():
            data = json.loads(path.read_text())
            mode = oct(path.stat().st_mode & 0o777)
            print(f"{path}  env={data.get('environmentID')}  mode={mode}")
        return 0
    if ns.cmd == "new-key":
        print(uuid.uuid4().hex)
        return 0

    profile = load_profile(ns.profile)
    client = Client(profile)
    simple = {"status": "get_status", "accounts": "list_accounts", "categories": "list_categories",
              "overview": "get_overview", "rules": "list_rules", "goals": "list_goals"}
    try:
        if ns.cmd == "tools":
            result = client.request("tools/list")
            print("\n".join(sorted(t["name"] for t in result.get("tools", []))))
            return 0
        if ns.cmd in simple:
            ok, body = client.call(simple[ns.cmd])
            return emit(ok, body, ns.raw)
        if ns.cmd == "call":
            ok, body = client.call(ns.tool, json.loads(ns.args))
            return emit(ok, body, ns.raw)
        if ns.cmd == "batch":
            failures = 0
            for number, line in enumerate(ns.file.read_text().splitlines(), 1):
                line = line.strip()
                if not line or line.startswith("#"):
                    continue
                entry = json.loads(line)
                ok, body = client.call(entry["tool"], entry.get("args", {}))
                status = "ok" if ok else "FAILED"
                print(f"[{number}] {entry['tool']}: {status}")
                if not ok:
                    failures += 1
                    print(json.dumps(body.get("error", body), indent=2))
                    if ns.stop:
                        break
                else:
                    data = body.get("data", {})
                    if isinstance(data, dict):
                        print(json.dumps({k: v for k, v in data.items() if k in ("id", "revision", "state_revision", "changeID")}, sort_keys=True))
            print(f"\n{failures} failure(s)")
            return 1 if failures else 0
    finally:
        client.close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
