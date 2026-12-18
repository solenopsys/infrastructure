"""Build, start, exercise and restart an isolated KVM node."""

import json
import os
import signal
import subprocess
import tempfile
import time
from contextlib import contextmanager

from cluster import Path, here, prepare_client, root
from scenario import scenario
from smoke import check


@contextmanager
def node(state):
    profile = state / "management.json"
    profile.unlink(missing_ok=True)
    log_path = state / "boot.log"
    with log_path.open("w") as log:
        proc = subprocess.Popen(
            [
                "zig",
                "build",
                "qemu-node-kvm",
                "-Dkvm-x86=true",
                "-Dvsr-kv=true",
                f"-Dnode-dir={state}",
            ],
            cwd=root / "platform/detonation",
            start_new_session=True,
            env=dict(os.environ, DETONATION_KVM_NODES="1"),
            stdout=log,
            stderr=subprocess.STDOUT,
        )
        try:
            deadline = time.monotonic() + 300
            while time.monotonic() < deadline and proc.poll() is None:
                if (
                    profile.exists()
                    and "network application routines ready" in log_path.read_text()
                ):
                    yield json.loads(profile.read_text())
                    return
                time.sleep(0.25)
            raise RuntimeError(log_path.read_text()[-2400:])
        except Exception:
            print(log_path.read_text()[-900:])
            raise
        finally:
            if proc.poll() is None:
                os.killpg(proc.pid, signal.SIGINT)
                try:
                    proc.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    os.killpg(proc.pid, signal.SIGKILL)
                    proc.wait()


if __name__ == "__main__":
    subprocess.run(["bun", "build.ts"], cwd=here, check=True)
    with tempfile.TemporaryDirectory(prefix="smartworkshop-") as tmp:
        state = Path(tmp)
        prepare_client(state)
        with node(state) as profile:
            scenario(profile, state)
            check(profile, state)
        with node(state) as profile:
            scenario(profile, state, restart=True)
        print("SMARTWORKSHOP RESTART PASS")
