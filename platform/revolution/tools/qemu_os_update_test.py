#!/usr/bin/env python3
"""Exercise Organic and the managed KVM launcher against a disposable node."""
import argparse
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time

from os_update import DEFAULTS, ORGANIC, ROOT, qmp


def test(node, port):
    def cli(action, **kwargs):
        out = subprocess.check_output([ORGANIC, "node", "os-" + action,
                                       json.dumps(dict(dir=str(node), **kwargs))], cwd=ROOT, timeout=20)
        result, _ = json.JSONDecoder().raw_decode(out.decode().strip())
        if not result.get("ok"):
            raise RuntimeError(result)
        return result

    def start():
        return subprocess.Popen([sys.executable, Path(__file__).with_name("os_update.py"),
                                 "serve", node, str(port), "--timeout", "24", "--window", "3"],
                                env=dict(os.environ, DETONATION_BARE="1", DETONATION_QEMU_DISK_MIB="512"))

    def wait(stage):
        deadline = time.monotonic() + 65
        status = node / "boot/status.json"
        while time.monotonic() < deadline:
            if supervisor.poll() is not None:
                raise RuntimeError("supervisor exited")
            if status.exists():
                state = json.loads(status.read_bytes())
                if state["supervisor"] == supervisor.pid and state["stage"] == stage:
                    return cli("status")
            time.sleep(0.15)
        raise TimeoutError(stage)

    # An observable change to the actual loaded segment, with the same ABI.
    kernel = DEFAULTS["kernel"].read_bytes()
    assert kernel.count(b"BUDDY DISK BOOT PASS") == 1
    candidate = node / "candidate.elf"
    candidate.write_bytes(kernel.replace(b"BUDDY DISK BOOT PASS", b"TRIAL DISK BOOT PASS"))
    supervisor = start()
    try:
        a = wait("ready")
        identity = (node / "node-0.seed").read_bytes()
        bundle = str(node / "bundle")
        b = cli("pack", bundle=bundle, images={"kernel": str(candidate)})["version"]
        staged = cli("stage", bundle=bundle)
        assert staged["version"] == b and b != a["stable"]
        assert cli("status")["running"] == a["stable"]
        cli("switch", generation=staged["generation"], version=b)
        confirmed = wait("ready")
        assert confirmed["stable"] == b and confirmed["previous"] == a["stable"]
        assert b"TRIAL DISK BOOT PASS" in (node / "boot/console.log").read_bytes()
        supervisor.terminate()
        supervisor.wait(timeout=12)
        supervisor = start()
        after_restart = wait("ready")
        assert after_restart["stable"] == after_restart["running"] == b
        cli("rollback", generation=after_restart["generation"])
        reverted = wait("ready")
        assert reverted["stable"] == a["stable"]
        cli("switch", generation=reverted["generation"], version=b)
        trying = wait("diagnostics")
        assert trying["phase"] == "trying" and trying["running"] == b
        # Pause this trial before confirmation. It cannot answer the health probes.
        for _ in range(40):
            try:
                qmp(node / "boot/qmp.sock", "stop")
                break
            except OSError:
                time.sleep(0.05)
        else:
            raise RuntimeError("missing trial QMP socket")
        restored = wait("ready")
        assert restored["stable"] == restored["running"] == a["stable"]
        assert restored["result"].startswith("rollback:")
        assert identity == (node / "node-0.seed").read_bytes()
        assert b"reopened=true" in (node / "boot/console.log").read_bytes()
        print("PASS: stage, switch, confirm, cold restart, manual and automatic rollback")
    finally:
        if supervisor.poll() is None:
            supervisor.send_signal(signal.SIGTERM)
            supervisor.wait(timeout=12)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=19254)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="revolution-update-") as tmp:
        test(Path(tmp), args.port)
