"""Acceptance checks run via the real Organic CLI, using a fresh demo profile."""

import base64
import hashlib
import json
import os
import sys
import tempfile

from cluster import active, Path, call, deploy, here, prepare_client


def scenario(profile, directory, restart=False):
    if "orders" not in active:
        raise RuntimeError("Full workshop is inactive. Run verify.py for logs.")

    def rpc(service, method, *args, **kw):
        return call(directory, profile, service, method, *args, **kw)

    if restart:
        assert rpc("orders", "listOrders", {"status": "completed"})["totalCount"] == 1
        assert rpc("telemetry", "listCold", {})["totalCount"] == 2
        assert rpc("files", "get", "f")["name"] == "part.bin"
        assert rpc("orders", "getOrder", "previous")["quantity"] == 1
        assert rpc("contexts", "getContext", "motor", "en")["data"] == "model"
        for name in names:
            assert rpc(name, "migrate")["applied"] == 0
        return

    deploy(directory, profile, "orders", "orders-v1")
    rpc(
        "orders",
        "createOrder",
        {
            "id": "previous",
            "modelName": "v1",
            "productionMethod": "generic",
            "status": "draft",
        },
    )
    for name in names:
        deploy(directory, profile, name)
        assert rpc(name, "migrate")["applied"] >= 1
        assert rpc(name, "migrate")["applied"] == 0
    assert rpc("orders", "getOrder", "previous")["quantity"] == 1
    rpc("orders", "listOrders", {}, denied=True)
    rpc("orders", "unknown", error="unknown_method")
    rpc("struct", "saveJson", "models/motor", {"material": "PLA"})
    assert rpc("struct", "readJson", "models/motor")["material"] == "PLA"
    assert len(rpc("struct", "readJsonBatch", ["models/motor", "absent"])) == 2
    assert rpc("struct", "listJson", {})["totalCount"] == 1
    rpc("struct", "deleteJson", "models/motor")
    client = rpc("clients", "createClient", dict(id="c", name="Workshop"))
    rpc(
        "clients",
        "createContact",
        dict(id="c1", clientId=client["id"], type="email", value="test@example.org"),
    )
    assert rpc("clients", "listContacts", "c")[0]["id"] == "c1"
    # Repeated chunk and short tail. The complete file exceeds one MiB.
    first = os.urandom(524288)
    chunks = [first, first, b"end"]
    original = b"".join(chunks)
    digest = hashlib.sha256(original).hexdigest()
    rpc(
        "files",
        "save",
        dict(
            id="f", name="part.bin", hash=digest, fileSize=len(original), chunksCount=3
        ),
    )
    for idx in [2, 1, 0]:
        data = chunks[idx]
        padded = data.ljust(max(4096, 1 << (len(data) - 1).bit_length()), b"\0")
        address = rpc("mosaic", "put", base64.b64encode(padded).decode(), "1")["hash"]
        assert address == hashlib.sha256(padded).hexdigest()
        key = rpc("store", "save", dict(cacheKey=address, sizeBytes=len(data)))
        assert rpc("store", "exists", key)
        rpc(
            "files",
            "saveChunk",
            dict(fileId="f", chunkNumber=idx, chunkSize=len(data), hash=key),
        )
    assert len(rpc("files", "getChunks", "f")) == 3
    assert rpc("store", "list", {})["totalCount"] == 2
    assert rpc("store", "storeStatistic")["totalChunks"] == 2
    assert rpc("files", "get", "f")["hash"] == digest
    restored = b""
    for key in rpc("files", "materialize", "f")["blocks"]:
        ref = rpc("store", "get", key)
        restored += base64.b64decode(rpc("mosaic", "get", ref["cacheKey"])["data"])[
            : ref["sizeBytes"]
        ]
    assert restored == original
    shared = rpc("files", "getChunks", "f")[0]["hash"]
    rpc("store", "delete", shared)
    assert rpc("store", "exists", shared)
    rpc("files", "save", dict(id="tmp", name="discard"))
    rpc("files", "delete", "tmp")
    rid = rpc("requests", "createRequest", dict(fields={}, files={"model": "f"}))
    rpc(
        "events",
        "publish",
        dict(entityId=rid, type="request.created", service="requests"),
    )
    assert rpc("events", "listEvents", 0, 10)[0]["entityId"] == rid
    rpc("requests", "updateStatus", rid, "accepted", "operator")
    assert rpc("requests", "getRequest", rid)["status"] == "accepted"
    assert rpc("requests", "listRequests", {})["totalCount"] == 1
    assert len(rpc("requests", "listProcessing", rid)) == 2
    machine = dict(kind="printer", deviceId="d1")
    eid = rpc("equipment", "registerEquipment", machine)
    rpc("equipment", "registerEquipment", machine, error="conflict")
    assert rpc("equipment", "listEquipment", {"deviceId": "d1"})["totalCount"] == 1
    item = dict(
        modelName="motor", productionMethod="fdm", requestId=rid, equipmentId=eid
    )
    opts = {"$nrpc": {"operationId": "order-1", "time": "2026-01-02T03:04:05Z"}}
    oid = rpc("orders", "createOrder", item, opts)
    rpc("orders", "patchOrder", oid, {"quantity": 2})
    rpc("orders", "updateStatus", oid, "queued")
    assert (
        rpc("orders", "listOrders", {"status": "queued", "requestId": rid})[
            "totalCount"
        ]
        == 1
    )
    assert rpc("orders", "inspectOrders", {"quantity": {"gte": 2}})["totalCount"] == 1
    rpc(
        "equipment",
        "createScheduleSlot",
        dict(orderId=oid, equipmentId=eid, startAt="2026-02-01", endAt="2026-02-02"),
    )
    assert (
        rpc("equipment", "listSchedule", {"equipmentId": eid})["items"][0]["orderId"]
        == oid
    )
    rpc("equipment", "updateState", eid, {"status": "running"})
    rpc(
        "equipment",
        "addLog",
        dict(equipmentId=eid, eventType="job_start", description=oid),
    )
    assert rpc("equipment", "listLogs", {"equipmentId": eid})["totalCount"] == 1
    rpc("orders", "updateStatus", oid, "in_progress")
    assert (
        rpc(
            "telemetry",
            "writeBatch",
            [
                dict(ts=i, param="temperature", device_id="d1", value=20 + i)
                for i in [1, 2]
            ],
        )
        == 2
    )
    assert (
        rpc("telemetry", "listHot", {"device_id": "d1", "from_ts": 2})["totalCount"]
        == 1
    )
    assert rpc("telemetry", "archiveHotToCold") == 2
    assert rpc("telemetry", "archiveHotToCold") == 0
    assert rpc("telemetry", "listCold", {})["totalCount"] == 2
    assert rpc("telemetry", "getStatistic")["byDevice"]["d1"] == 2
    rpc("orders", "updateStatus", oid, "completed")
    assert rpc("orders", "createOrder", item, opts) == oid
    assert rpc("orders", "getOrder", oid)["status"] == "completed"
    rpc("orders", "createOrder", dict(item, quantity=5), opts, error="conflict")


names = active
if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        prepare_client(Path(tmp))
        scenario(
            json.loads(Path(sys.argv[1]).read_text()),
            Path(tmp),
            "--restart" in sys.argv,
        )
