"""Build, start, exercise and restart an isolated KVM node."""

import json
import os
import signal
import subprocess
import tempfile
import time
from contextlib import contextmanager

from cluster import Path, here, prepare_client, root
from cluster import call, deploy


@contextmanager
def node(state, kv_mib=128):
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
                f"-Dkv-mib={kv_mib}",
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


def client(profile, directory, service="logs"):
    def logs(method, arg=None, **params):
        request = directory / "command.json"
        request.write_text(
            json.dumps(dict(method=method, arg=arg, auth=profile["auth"], **params))
        )
        env = dict(
            os.environ,
            ORGANIC_BUILD_DIR=str(here / "zig-out"),
            NRPC_ADDRESS=profile["address"],
            NRPC_PORT=str(profile["port"]),
            NRPC_CA_FILE=profile["ca_file"],
        )
        data = subprocess.run(
            [
                root / "tools/organic/zig-out/bin/organic",
                service,
                method,
                "@" + str(request),
            ],
            capture_output=True,
            env=env,
            timeout=30,
        )
        if data.returncode:
            raise RuntimeError(data.stderr[-550:])
        return json.loads(data.stdout)

    return logs


def check(profile, directory, restart=False):
    def rpc(*args, **kw):
        return call(directory, profile, "logs", *args, **kw)

    logs = client(profile, directory)
    if restart:
        assert set(call(directory, profile, "config", "get", "/services")) == {"logs"}
    ts = 1780000000123
    first = dict(ts=ts, source="api", level=3, code=503, message="retry later")
    zero = dict(first, ts=0, level=0, code=0, message="ok")
    warn = dict(first, ts=ts + 1, source="worker", level=2)
    if not restart:
        deploy(directory, profile, "logs", "logs-v1")
        assert rpc("migrate") == dict(version=1, applied=1)
        rpc("write", zero)
        assert rpc("archiveHotToCold") == 1
        rpc("write", first)
        deploy(directory, profile, "logs")
        assert rpc("migrate") == dict(version=3, applied=2)
        assert logs("listCold", {})["items"] == [zero]
        assert logs("listHot", {})["items"] == [first]
        rpc("listHot", {}, denied=True)
        rpc("unknown", error="unknown_method")
        rpc("writeBatch", [warn, {}], error="invalid_arguments")
        assert logs("writeBatch", []) == 0
        assert logs("writeBatch", [warn], operationId="batch") == 1
        assert logs("writeBatch", [warn], operationId="batch") == 1
        assert logs("listHot", dict(limit=1, offset=1)) == dict(
            totalCount=2, items=[first]
        )
        assert logs("listHot", dict(from_ts=ts, to_ts=ts))["items"] == [first]
        assert logs("listCold", dict(level=0, code=0, to_ts=0))["items"] == [zero]
        assert logs("describeSelection", "logs.entry")["revision"] == "logs-v1"
        assert logs(
            "inspectLogs",
            dict(
                source={"in": ["worker"]},
                message=dict(startsWith="retry"),
                ts=dict(gt=ts),
            ),
        ) == dict(totalCount=1)
        assert logs("getStatistic") == dict(
            totalHot=2,
            totalCold=1,
            errors=1,
            warnings=1,
            byLevel={"0": 1, "2": 1, "3": 1},
            bySource={"api": 2, "worker": 1},
        )
        assert logs("archiveHotToCold") == 2
        assert logs("archiveHotToCold") == 0
        assert logs("inspectLogs") == dict(totalCount=0)
        assert (
            logs("write", dict(source="api", message="clock", level=1, code=100))
            is None
        )
    assert rpc("migrate") == dict(version=3, applied=0)
    assert logs("writeBatch", [warn], operationId="batch") == 1
    rpc("writeBatch", [zero], {"$nrpc": {"operationId": "batch"}}, error="conflict")
    assert logs("listCold", {}) == dict(totalCount=3, items=[warn, first, zero])
    assert logs("listHot", {})["items"][0]["ts"] > 1000000000000
    assert logs("getStatistic", ["title"]) == dict(
        totalHot=1, totalCold=3, errors=1, warnings=1, byLevel={}, bySource={}
    )

    if restart:
        # Total serialized rows exceed the commit buffer. Archive by updating
        # the boundary and verify that repeated timestamps retain batch order.
        for i in range(4):
            batch = [
                dict(source="device", level=1, code=i * 8 + j, message="x" * 120)
                for j in range(8)
            ]
            assert logs("writeBatch", batch) == 8
        page = logs("listHot", dict(source="device", limit=8))
        assert page["totalCount"] == 32
        assert [e["code"] for e in page["items"]] == list(range(24, 32))
        assert len({e["ts"] for e in page["items"]}) == 1
        assert logs("archiveHotToCold") == 33
        assert logs("listCold", dict(limit=1))["totalCount"] == 36
        assert logs("inspectLogs") == dict(totalCount=0)
        print("LOGS MULTI-BATCH ARCHIVE PASS")


def upgrade_v2(state, profile):
    def rpc(method, *args):
        return call(state, profile, "logs", method, *args)

    cold = dict(source="api", ts=0, level=0, code=0, message="before")
    hot = dict(cold, ts=1780000000123, message="after")
    deploy(state, profile, "logs", "logs-v1")
    rpc("write", cold)
    assert rpc("archiveHotToCold") == 1
    deploy(state, profile, "logs", "logs-v2")
    assert rpc("migrate") == dict(version=2, applied=1)
    rpc("write", hot)
    deploy(state, profile, "logs")
    assert rpc("migrate") == dict(version=3, applied=1)
    assert rpc("listHot", {}) == dict(items=[hot], totalCount=1)
    assert rpc("listCold", {}) == dict(items=[cold], totalCount=1)
    print("LOGS V2 UPGRADE PASS")


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Assertions must be enabled")
    subprocess.run(["bun", "build.ts", "--test-migrations"], cwd=here, check=True)
    with tempfile.TemporaryDirectory(prefix="smartworkshop-") as tmp:
        state = Path(tmp)
        prepare_client(state)
        with node(state) as profile:
            check(profile, state)
        with node(state) as profile:
            check(profile, state, restart=True)
        print("LOGS ORGANIC RESTART PASS")
    with tempfile.TemporaryDirectory(prefix="upgrade-") as tmp:
        state = Path(tmp)
        prepare_client(state)
        with node(state) as profile:
            upgrade_v2(state, profile)

    with tempfile.TemporaryDirectory(prefix="fresh-") as tmp:
        state = Path(tmp)
        prepare_client(state)
        with node(state) as profile:
            deploy(state, profile, "logs")

            def rpc(method, *args, **kw):
                return call(state, profile, "logs", method, *args, **kw)

            event = dict(level=1, source="s", message="initial", code=1)
            rpc("write", event, error="not_found")
            rpc("listHot", {}, error="not_found")
            assert rpc("migrate") == dict(version=3, applied=3)
            assert rpc("getStatistic") == dict(
                totalHot=0, totalCold=0, byLevel={}, bySource={}, errors=0, warnings=0
            )
            rpc("listHot", dict(limit=101), error="invalid_arguments")
            assert rpc("inspectLogs") == dict(totalCount=0)
            print("LOGS EXPLICIT MIGRATION PASS")
