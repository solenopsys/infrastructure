"""Publish a trusted service using the existing Organic WT client."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import time

from compile_service import ROOT, compile_service

organic = ROOT / "tools/organic/zig-out/bin/organic"
compiler = os.getenv("ZRUN_COMPILER", ROOT / "libs/zRun/zig-out/bin/zrun-compile")


def prepare_client(directory):
    source = directory / "call.js"
    source.write_text('var req = JSON.parse(JSON.parse(__host("")).cli.param);\n'
                      'print(__host(JSON.stringify({op:"plugin.call",plugin:"nrpc",method:"call",payload:req})));\n')
    (directory / "organic.json").write_text('{"artifacts":{"test/detonation":{}}}')
    artifacts = directory / "artifacts/test"
    artifacts.mkdir(parents=True)
    with (artifacts / "detonation.zbc").open("wb") as output:
        subprocess.run([compiler, source], stdout=output, check=True)


def call(directory, profile, service, method, *args, denied=False, error=None):
    path = directory / "request.json"
    path.write_text(json.dumps(dict(service=service, method=method, args=args,
                                    auth="bad" if denied else profile["auth"])))
    env = dict(os.environ, ORGANIC_BUILD_DIR=str(directory), NRPC_ADDRESS=profile["address"],
               NRPC_PORT=str(profile["port"]), NRPC_CA_FILE=profile["ca_file"], NRPC_TIMEOUT_MS="12000")
    deadline = time.monotonic() + 50
    while True:
        result = subprocess.run([organic, "detonation", "call", "@" + str(path)],
                                env=env, capture_output=True, text=True, timeout=18)
        if error and f"code={error}" in result.stderr:
            print("Organic", method, error, "PASS", flush=True)
            return
        if denied and "code=unauthorized" in result.stderr:
            print("Organic denied", method, flush=True)
            return
        if result.returncode == 0 and result.stdout.strip():
            assert not denied and not error, "Unauthorized request accepted"
            reply = json.loads(result.stdout)
            if service != "cluster" or reply["totals"]["fresh_nodes"] == 3:
                print("Organic", service, method, "PASS", flush=True)
                return reply
        if time.monotonic() >= deadline or (result.returncode and "CONNECTION_CLOSE" not in result.stderr and "timeout" not in result.stderr.lower()):
            raise RuntimeError(f"{service}.{method}: {result.stderr[-850:]}")
        time.sleep(1)


def deploy(directory, profile, name, source, replicas):
    if not re.fullmatch(r"[a-zA-Z0-9_-]{1,64}", name) or name in {"mosaic", "ptah", "config", "cluster", "hw"}:
        raise ValueError("Invalid or reserved service name")
    code = compile_service(source)
    block = code.ljust(4096, b"\0")
    digest = hashlib.sha256(block).hexdigest()
    put = call(directory, profile, "mosaic", "put", base64.b64encode(block).decode(), str(replicas))
    if put["hash"] != digest:
        raise ValueError("Unexpected Mosaic hash")
    descriptor = {"hash": digest, "length": len(code)}
    call(directory, profile, "config", "set", "/services/" + name, descriptor)
    print(name, digest, len(code), flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("profile", type=Path)
    parser.add_argument("name")
    parser.add_argument("source", type=Path)
    parser.add_argument("--replicas", type=int, default=3)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        prepare_client(Path(tmp))
        deploy(Path(tmp), json.loads(args.profile.read_text()), args.name, args.source, args.replicas)
