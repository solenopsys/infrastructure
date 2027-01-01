#!/usr/bin/env python3
"""Local boot supervisor and Organic command adapter for one Revolution KVM node."""
import argparse
import fcntl
import http.client
import json
import os
from pathlib import Path
import signal
import socket
import subprocess
import sys
import time
from uuid import UUID, uuid4

from boot import signature
from boot.index import Index
from boot.store import ROLES, Store, check_hash, encode, publish, require, sync_dir

ROOT = Path(__file__).resolve().parents[3]
DET = ROOT / "platform/detonation/zig-out/z"
REV = ROOT / "platform/revolution/zig-out/z"
ORGANIC = ROOT / "tools/organic/zig-out/z/organic"
DEFAULTS = dict(zip(ROLES, [DET / "detonation-kernel", REV / "disk-owner.mcb",
                            REV / "virtio-blk.mcb", REV / "virtio-net.mcb", REV / "hw.mcb"]))


def connect(path, timeout=3):
    sock = socket.socket(socket.AF_UNIX)
    try:
        sock.settimeout(timeout)
        sock.connect(str(path))
        return sock
    except BaseException:
        sock.close()
        raise


def qmp(path, command):
    with connect(path) as sock, sock.makefile("rb") as stream:
        require("QMP" in json.loads(stream.readline()), "missing QMP greeting")
        for op in ("qmp_capabilities", command):
            sock.sendall(encode({"execute": op}) + b"\n")
            while True:
                message = json.loads(stream.readline())
                if "event" not in message:
                    require("return" in message, f"QMP {op} failed")
                    break
        return message["return"]


class Supervisor:
    def __init__(self, node, args):
        self.node = node
        self.args = args
        self.store = Store(node / "boot")
        self.root = self.store.root
        self.index = Index(self.store)
        self.qmp = self.root / "qmp.sock"
        self.vm = None
        self.running = None

    def status(self, stage, error=None):
        state = self.index.state
        result = dict(stage=stage, running=self.running, error=error, supervisor=os.getpid(),
                      **{k: state[k] for k in ("phase", "generation", "attempt", "result")})
        for key in ("stable", "previous", "trial"):
            try:
                result[key] = self.index.version(key)
            except (OSError, ValueError):
                result[key] = None
        publish(self.root / "status.json", encode(result))
        print(json.dumps(result), flush=True)

    def launch(self, version):
        images = self.root / "current"
        images.mkdir(exist_ok=True)
        self.store.resolve(version, images)
        self.qmp.unlink(missing_ok=True)
        cmd = [self.args.launcher.resolve(), *(images / role for role in ROLES),
               ROOT / "rutines/wt/src/tls/test_certs.nz", DET / "eth-bridge", self.node,
               str(self.args.port), "--managed"]
        self.uuid = str(UUID(self.index.state["attempt"]) if self.index.state["attempt"] else uuid4())
        env = dict(os.environ, DETONATION_KVM_NODES="1", REVOLUTION_SUPERVISOR_PID=str(os.getpid()),
                   REVOLUTION_BOOT_UUID=self.uuid)
        with (self.root / "console.log").open("ab") as log:
            self.vm = subprocess.Popen(cmd, cwd=self.node, env=env, stdin=subprocess.DEVNULL,
                                       stdout=log, stderr=subprocess.STDOUT)
        self.running = version

    def stop(self):
        if self.vm and self.vm.poll() is None:
            try:
                qmp(self.qmp, "quit")
                self.vm.wait(timeout=5)
            except (OSError, ValueError, subprocess.TimeoutExpired):
                self.vm.kill()
                self.vm.wait()
        self.vm = None
        self.running = None

    def rpc(self, method, deadline):
        timeout = min(15 if method == "bootstrap-detonation" else 3, max(0.1, deadline - time.monotonic()))
        try:
            result = subprocess.run([ORGANIC, "node", method, json.dumps({"dir": str(self.node)})],
                                    cwd=ROOT, capture_output=True, timeout=timeout, check=True)
        except subprocess.TimeoutExpired as error:
            raise ValueError(f"{method} timed out") from error
        # Older Organic renders a trailing null after the command result.
        obj, _ = json.JSONDecoder().raw_decode(result.stdout.decode().strip())
        require(isinstance(obj, dict) and obj.get("ok") is True, f"{method} failed")
        return obj

    def diagnose(self, trial):
        deadline = time.monotonic() + self.args.timeout
        healthy_since = None
        restored = False
        problem = "no response"
        self.status("diagnostics")
        time.sleep(0.8)  # Avoid opening a QUIC session before the virtual NIC is up.
        while time.monotonic() < deadline:
            require(self.vm.poll() is None, f"VM exited ({self.vm.returncode})")
            try:
                require(qmp(self.qmp, "query-status")["running"], "VM is not running")
                require(qmp(self.qmp, "query-uuid")["UUID"] == self.uuid, "wrong VM instance")
                info = self.rpc("rvs1-status", deadline)
                profile = json.loads((self.node / "management.json").read_bytes())
                require(info["authority_pubkey"] == profile["authority_pubkey"], "wrong node")
                if profile["bare_mode"] and not restored:
                    self.rpc("bootstrap-detonation", deadline)
                    restored = True
                    continue
                running = {r["id"] for r in info["sets"] if r["running"]}
                required = {1, 2, 12, 26}
                if profile["bare_mode"]:
                    required.update((11, 25))
                require(info["cluster_ready"] and info["scripts_ready"] and required <= running,
                        f"services unavailable, running {sorted(running)}")
                connection = http.client.HTTPConnection("127.0.0.1", self.args.port, timeout=2)
                try:
                    connection.request("GET", "/hw")
                    response = connection.getresponse()
                    require(response.status == 200 and response.read(1), "HTTP probe failed")
                finally:
                    connection.close()
                healthy_since = healthy_since or time.monotonic()
                if not trial or time.monotonic() - healthy_since >= self.args.window:
                    require(self.vm.poll() is None and time.monotonic() < deadline, "trial expired")
                    return
            except (ValueError, OSError, http.client.HTTPException, subprocess.SubprocessError) as error:
                problem = str(error)
                if healthy_since is not None:
                    raise ValueError(f"health lost: {problem}") from error
            time.sleep(0.5)
        raise ValueError(f"diagnostic timeout: {problem}")

    def boot(self):
        while True:
            version, attempt = self.index.select()
            generation = self.index.state["generation"]
            self.status("starting")
            try:
                self.launch(version)
                self.diagnose(attempt)
                if attempt:
                    self.index.confirm(version, attempt, generation)
            except (ValueError, OSError, KeyError, TypeError, subprocess.SubprocessError) as error:
                self.stop()
                if not attempt:
                    self.status("failed", str(error))
                    raise
                # A failed publication might already be visible. Re-open before deciding.
                if self.index.read()["phase"] == "trying":
                    self.index.reject(str(error))
                self.status("recovering", str(error))
                continue
            self.status("ready")
            return

    def switch(self, request):
        version = self.index.version("previous") if request["op"] == "os-rollback" else request["version"]
        require(version, "no previous release")
        require(request.get("generation") == self.index.state["generation"], "stale generation")
        require(version != self.index.version("stable"), "release already stable")
        self.store.resolve(version)
        self.store.resolve(self.index.version("stable"))
        # Freeze vCPUs before publishing the requested restart. QEMU drains its
        # block backend on stop. Applications must quiesce before this request.
        try:
            qmp(self.qmp, "stop")
            # The managed single-node launcher always uses this raw backend.
            # Wait for host writeback before committing the restart request.
            with (self.node / "node-0.raw").open("rb") as disk:
                os.fsync(disk.fileno())
            state = self.index.arm(version, request["generation"])
        except (ValueError, OSError):
            if self.index.read()["phase"] == "stable":
                qmp(self.qmp, "cont")
                raise
            state = self.index.state
        self.status("restarting")
        return dict(ok=True, version=version, attempt=state["attempt"], generation=state["generation"])

    def serve(self):
        with (self.root / "owner.lock").open("a") as lock, socket.socket(socket.AF_UNIX) as server:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            sock = self.root / "control.sock"
            sock.unlink(missing_ok=True)
            server.bind(str(sock))
            server.listen(1)
            server.settimeout(0.5)
            publisher = signature.publisher(self.args.publisher) if self.args.publisher else None
            provisioned = self.root / "provisioned"
            if not any(p.exists() for p in self.index.slots):
                require(not provisioned.exists(), "OS index missing, recovery required")
                self.index.initialize(self.store.stage(DEFAULTS), publisher)
            elif publisher:
                require(self.index.read().get("publisher") == publisher, "publisher differs from provisioned key")
            if not provisioned.exists():
                publish(provisioned, b"RVOS2")
                sync_dir(self.node)
            try:
                self.boot()
                while self.vm.poll() is None:
                    try:
                        client, _ = server.accept()
                    except TimeoutError:
                        continue
                    with client:
                        client.settimeout(2)
                        try:
                            with client.makefile("rb") as stream:
                                request = json.loads(stream.readline(2048))
                            require(isinstance(request, dict) and request.get("op") in
                                    ("os-switch", "os-rollback"), "invalid operation")
                            reply = self.switch(request)
                        except (OSError, ValueError, KeyError, TypeError) as error:
                            reply = dict(ok=False, error=str(error))
                        try:
                            client.sendall(encode(reply))
                        except OSError:
                            pass
                    if self.index.state["phase"] == "armed":
                        self.stop()
                        self.boot()
                raise RuntimeError("stable VM exited")
            finally:
                self.stop()
                sock.unlink(missing_ok=True)
                if hasattr(self.index, "state") and sys.exc_info()[0] in (None, SystemExit, KeyboardInterrupt):
                    self.status("stopped")


def command(op, request):
    if op == "os-pack":
        bundle = Store(request["bundle"])
        version = bundle.stage({**DEFAULTS, **request.get("images", {})})
        if request.get("sign_key"):
            publish(bundle.root / (version + ".sig"), signature.sign(version, request["sign_key"]))
        publish(bundle.root / "version", version.encode())
        return dict(ok=True, version=version)
    root = Path(request["dir"]).resolve() / "boot"
    require(root.is_dir(), "node has no managed boot store")
    store = Store(root)
    index = Index(store)
    state = index.read()
    if op == "os-status":
        try:
            status = json.loads((root / "status.json").read_bytes())
        except FileNotFoundError:
            status = dict(stage="starting", running=None)
        if status.get("generation") != state["generation"]:
            status.update({k: state[k] for k in ("generation", "attempt", "phase", "result")})
            status.update({k: index.version(k) for k in ("stable", "previous", "trial")})
        with (root / "owner.lock").open() as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                status.update(stage="failed" if status.get("stage") == "failed" else "offline",
                              running=None, supervisor=None)
            except BlockingIOError:
                pass
        return dict(ok=True, **status)
    if op == "os-stage":
        require(state["phase"] == "stable", "trial in progress")
        require(("bundle" in request) != ("images" in request), "supply either bundle or images")
        if "bundle" in request:
            path = Path(request["bundle"])
            version = check_hash((path / "version").read_text().strip())
            require((path / "blocks").is_dir(), "missing bundle blocks")
            store.resolve(version, source=Store(path))
        else:
            require(not store.publisher, "this node requires a signed bundle")
            version = store.stage(request["images"], index.version("stable"))
        return dict(ok=True, version=version, generation=state["generation"])
    require(op in ("os-switch", "os-rollback"), "unknown command")
    require(state["phase"] == "stable", "trial in progress")
    require(type(request.get("generation")) is int and request["generation"] == state["generation"],
            "missing or stale generation")
    message = dict(op=op, generation=request["generation"])
    if op == "os-switch":
        message["version"] = check_hash(request["version"])
    with connect(root / "control.sock", 10) as sock:
        sock.sendall(encode(message) + b"\n")
        with sock.makefile("rb") as stream:
            return json.loads(stream.read(4096))


def shutdown(signum, _frame):
    # infra down signals both the process group and the supervisor itself.
    signal.signal(signum, signal.SIG_IGN)
    raise SystemExit(0)


if __name__ == "__main__":
    os.umask(0o077)
    if sys.argv[1:2] == ["serve"]:
        parser = argparse.ArgumentParser()
        parser.add_argument("node", type=Path)
        parser.add_argument("port", type=int)
        parser.add_argument("--launcher", type=Path, default=DET / "detonation-kvm")
        parser.add_argument("--publisher", type=Path, help="pin an Ed25519 public PEM on first boot")
        parser.add_argument("--timeout", type=int, default=60)
        parser.add_argument("--window", type=int, default=10)
        args = parser.parse_args(sys.argv[2:])
        require(0 < args.port < 65536 and 0 < args.window < args.timeout, "invalid port or timeout")
        signal.signal(signal.SIGTERM, shutdown)
        Supervisor(args.node.resolve(), args).serve()
    else:
        try:
            result = command(sys.argv[1], json.loads(sys.argv[2]))
        except (ValueError, KeyError, OSError, TypeError, IndexError, ImportError) as exc:
            result = dict(ok=False, error=str(exc))
        print(json.dumps(result))
        sys.exit(0 if result["ok"] else 1)
