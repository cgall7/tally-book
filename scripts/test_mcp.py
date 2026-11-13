#!/usr/bin/env python3
"""Exercise the packaged MCP stdio process without touching a financial store."""
import argparse
import json
import os
from pathlib import Path
import select
import subprocess
import tempfile
import time


def run(executable):
    results = []
    with tempfile.TemporaryDirectory(prefix="tallybook-mcp-protocol-") as tmp:
        config = Path(tmp) / "profile.json"
        config.write_text(json.dumps({"socketPath": str(Path(tmp) / "absent.sock"), "environmentID": "protocol-fixture", "token": "fictional-test-token-01234567890123456789"}))
        config.chmod(0o600)
        process = subprocess.Popen([str(executable), "--config", str(config)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        buffer = b""
        sequence = 0

        def send(payload):
            process.stdin.write(json.dumps(payload, separators=(",", ":")).encode() + b"\n")
            process.stdin.flush()

        def request(method, params=None):
            nonlocal sequence, buffer
            sequence += 1
            send({"jsonrpc": "2.0", "id": sequence, "method": method, "params": params or {}})
            deadline = time.monotonic() + 15
            while time.monotonic() < deadline:
                while b"\n" in buffer:
                    line, buffer = buffer.split(b"\n", 1)
                    if not line.strip():
                        continue
                    payload = json.loads(line)  # stdout pollution deliberately fails the test
                    if payload.get("id") == sequence:
                        if "error" in payload:
                            raise AssertionError(f"Unexpected protocol error for {method}: {payload['error']}")
                        return payload["result"]
                ready, _, _ = select.select([process.stdout], [], [], max(0, deadline - time.monotonic()))
                if not ready:
                    break
                chunk = os.read(process.stdout.fileno(), 65536)
                if not chunk:
                    raise AssertionError("MCP process closed stdout unexpectedly: " + process.stderr.read().decode())
                buffer += chunk
            raise AssertionError(f"Timed out waiting for {method}")

        def check(name, condition):
            assert condition, name
            results.append({"name": name, "status": "passed"})

        try:
            initialized = request("initialize", {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "tallybook-test", "version": "1.0"}})
            check("initialization", initialized["serverInfo"]["name"] == "tallybook")
            send({"jsonrpc": "2.0", "method": "notifications/initialized"})
            discovered = request("tools/list")
            tools = {tool["name"]: tool for tool in discovered["tools"]}
            check("tool discovery", {"get_overview", "search_transactions", "update_transaction", "commit_import", "undo_change"} <= tools.keys())
            check("explicit environment required", all("environment_id" in tool["inputSchema"]["required"] for tool in tools.values()))
            check("exact decimal string schema", tools["create_transaction"]["inputSchema"]["properties"]["amount"]["type"] == "string")
            check("revision required for edits", "expected_revision" in tools["update_transaction"]["inputSchema"]["required"])
            check("payee tools discovered", {"list_payees", "create_payee", "update_payee", "delete_payee"} <= tools.keys())
            check("payee creation accepts a descriptor", "descriptor" in tools["create_payee"]["inputSchema"]["properties"] and "idempotency_key" in tools["create_payee"]["inputSchema"]["required"])
            check("payee deletion needs the state revision", "expected_state_revision" in tools["delete_payee"]["inputSchema"]["required"])
            check("no arbitrary execution tools", not any(word in tools for word in ["run_sql", "run_code", "execute", "shell"]))
            result = request("tools/call", {"name": "get_overview", "arguments": {"environment_id": "wrong-environment"}})
            check("environment mismatch rejected", result.get("isError") is True and "ENVIRONMENT_MISMATCH" in json.dumps(result))
            result = request("tools/call", {"name": "get_overview", "arguments": {"environment_id": "protocol-fixture"}})
            check("closed app gives actionable error", result.get("isError") is True and "APP_NOT_RUNNING" in json.dumps(result))
            result = request("tools/call", {"name": "update_transaction", "arguments": {"environment_id": "protocol-fixture", "transaction_id": "record", "idempotency_key": "request"}})
            check("missing revision rejected", result.get("isError") is True and "expected_revision" in json.dumps(result))
            result = request("tools/call", {"name": "create_transaction", "arguments": {"environment_id": "protocol-fixture", "account_id": "account", "date": "2026-10-29", "merchant": "Test", "amount": 0.1, "kind": "expense", "idempotency_key": "request"}})
            check("floating point financial input rejected", result.get("isError") is True and "Wrong type for amount" in json.dumps(result))
            result = request("tools/call", {"name": "search_transactions", "arguments": {"environment_id": "protocol-fixture", "limit": 101}})
            check("result size bound enforced", result.get("isError") is True and "limit" in json.dumps(result))
            result = request("tools/call", {"name": "shell", "arguments": {"environment_id": "protocol-fixture"}})
            check("unknown tool rejected", result.get("isError") is True and "UNKNOWN_TOOL" in json.dumps(result))
            process.stdin.close()
            process.wait(timeout=10)
            check("graceful stdin shutdown", process.returncode == 0)
            stderr = process.stderr.read().decode()
            check("credential absent from diagnostics", "fictional-test-token" not in stderr)
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
    return results


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--executable", type=Path, default=Path(__file__).resolve().parents[1] / ".build/debug/tallybook-mcp")
    parser.add_argument("--output", type=Path)
    arguments = parser.parse_args()
    report = {"suite": "MCP stdio protocol", "results": run(arguments.executable.resolve())}
    text = json.dumps(report, indent=2)
    if arguments.output:
        arguments.output.parent.mkdir(parents=True, exist_ok=True)
        arguments.output.write_text(text + "\n")
    print(text)
