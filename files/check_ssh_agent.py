#!/usr/bin/env python3
"""Terraform external data source: verify local ssh-agent has private_vm_public_key_path loaded."""
import json
import os
import subprocess
import sys


def out(loaded: bool, message: str) -> None:
    print(json.dumps({"loaded": "true" if loaded else "false", "message": message}))
    sys.exit(0)


def key_core(line: str) -> str:
    parts = line.strip().split()
    if len(parts) >= 2:
        return f"{parts[0]} {parts[1]}"
    return ""


def main() -> None:
    try:
        query = json.load(sys.stdin)
    except Exception as exc:
        out(False, f"Invalid JSON input: {exc}")

    pub_path = os.path.expanduser(query.get("public_key_path", "").strip())
    if not pub_path or not os.path.isfile(pub_path):
        out(False, f"Public key file not found: {pub_path}")

    with open(pub_path, "r", encoding="utf-8") as fh:
        target = key_core(fh.readline())
    if not target:
        out(False, f"Invalid SSH public key format in: {pub_path}")

    if not os.environ.get("SSH_AUTH_SOCK"):
        out(False, "ssh-agent is not running (SSH_AUTH_SOCK is unset).")

    proc = subprocess.run(
        ["ssh-add", "-L"],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        err = (proc.stderr or proc.stdout).strip() or "ssh-add -L failed"
        out(False, f"ssh-agent has no usable identities ({err}).")

    loaded_keys = {key_core(line) for line in proc.stdout.splitlines() if line.strip()}
    if target not in loaded_keys:
        out(
            False,
            f"ssh-agent is running, but key matching {pub_path} is NOT loaded.",
        )

    out(True, f"ssh-agent has key matching {pub_path} loaded.")


if __name__ == "__main__":
    main()
