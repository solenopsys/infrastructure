"""Additional service checks for the disposable demo profile."""

import json
import os
import subprocess
import sys
import tempfile

from cluster import active, Path, call, here, prepare_client, root


def check(profile, directory):
    if "orders" not in active:
        raise RuntimeError("Full workshop is inactive. Run verify.py for logs.")

    def rpc(*args, **kw):
        return call(directory, profile, *args, **kw)

    def workshop(method, **params):
        request = directory / "command.json"
        request.write_text(
            json.dumps(dict(method=method, auth=profile["auth"], **params))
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
                "workshop",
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

    assert workshop("summary")["orders"] >= 1
    intake = dict(operationId="intake", request={"fields": {"color": "red"}})
    assert workshop("intake", **intake) == workshop("intake", **intake)
    rpc("access", "addTagToUser", "ann", "staff")
    assert rpc("access", "getTagsOfUser", "ann") == ["staff"]
    for service in ["logs", "analytics"]:
        assert rpc(service, "writeBatch", [{"ts": 10, "source": "demo"}]) == 1
        assert rpc(service, "listHot", {})["totalCount"] >= 1
    rpc("assistant", "registerChat", "thread", "Example")
    assert rpc("assistant", "recordChatMessage", "thread")["messagesCount"] == 1
    rpc(
        "auth",
        "createOAuthClient",
        {"clientId": "guest", "redirectUris": [], "grantTypes": [], "trusted": False},
    )
    assert rpc("auth", "getOAuthClient", "guest")["clientId"] == "guest"
    key = rpc("billing", "addEntry", dict(owner="shop", category="resources", amount=3))
    assert rpc("billing", "getEntry", key)["amount"] == 3
    assert rpc("billing", "total", {"owner": "shop"}) == 3
    for service, create, read, record in [
        ("calls", "registerCall", "getCall", {"direction": "inbound"}),
        ("chats", "createRoom", "getRoom", {"name": "test"}),
        ("classifier", "addNode", "getNode", {"name": "root"}),
        ("community", "saveSection", "readSection", {"name": "workshop"}),
        ("dag", "createTrigger", "listTriggers", {"enabled": True}),
        ("finance", "addTransaction", "getTransaction", {"amount": 50}),
        ("galery", "createGalery", "getGalery", {"name": "shop"}),
        ("identity", "createUser", "getUser", {"email": "a@example.org"}),
        (
            "notify",
            "saveTemplate",
            "getTemplate",
            {"id": "hello", "content": {"en": "Hi"}},
        ),
        ("resonus", "savePhoneNumber", "getPhoneNumber", {"number": "demo"}),
        ("reviews", "createReview", "getReview", {"rating": 5}),
        ("sheduller", "createCron", "getCron", {"schedule": "0 5 * * *"}),
        ("staff", "createStaff", "getStaff", {"email": "staff@example.org"}),
        ("webhooks", "createEndpoint", "getEndpoint", {"slug": "workshop"}),
    ]:
        created = rpc(service, create, record)
        key = created["id"] if isinstance(created, dict) else created
        if read.startswith("list"):
            assert rpc(service, read, {})["totalCount"] == 1
        else:
            assert rpc(service, read, key)["id"] == key
    rpc("contexts", "saveContext", {"name": "motor", "language": "en", "data": "model"})
    assert rpc("contexts", "getContext", "motor", "de")["data"] == "model"
    rpc(
        "counters", "upsertCounter", {"id": "visits", "type": "custom", "enabled": True}
    )
    assert len(rpc("counters", "listEnabled")) == 1
    rpc("dashboard", "pinIndicator", {"widgetId": "stats"})
    assert len(rpc("dashboard", "listIndicators")) == 1
    assert rpc("dumps", "listDumps", {})["totalCount"] == 0
    assert rpc("environment", "saveLocale", "ru")["locale"] == "ru"
    inv = rpc(
        "invoices",
        "createInvoice",
        {"owner": "shop", "lines": [{"amount": 3, "sourceEntryId": "a"}]},
    )
    assert inv["total"] == 3
    rpc("invoices", "issueInvoice", inv["id"])
    payment = dict(provider="demo", providerRef="payment")
    assert rpc("invoices", "markPaid", inv["id"], payment)
    assert not rpc("invoices", "markPaid", inv["id"], payment)
    for service, save, read in [
        ("markdown", "saveMd", "readMd"),
        ("scripts", "saveScript", "readScript"),
    ]:
        rpc(service, save, {"path": "doc", "content": "hello"})
        assert rpc(service, read, "doc")["content"] == "hello"
    assert rpc("metering", "claimDay", "2026-01-01", "shop", "ms")
    assert not rpc("metering", "claimDay", "2026-01-01", "shop", "ms")
    rpc(
        "oauth",
        "createState",
        {"state": "one", "expiresAt": "2100000000000", "provider": "apple"},
    )
    assert rpc("oauth", "consumeState", "one")["state"] == "one"
    assert rpc("oauth", "consumeState", "one") is None
    rpc("static", "setMeta", {"id": "abc", "status": "todo"})
    assert rpc("static", "getOneByStatus", "todo")["id"] == "abc"
    ticket = rpc(
        "support",
        "createTicket",
        {"type": "feature", "title": "Demo", "threadId": "thread"},
    )
    assert (
        rpc("support", "vote", ticket["id"])
        == rpc("support", "vote", ticket["id"])
        == 1
    )
    rpc("threads", "registerThread", "abc", "chat")
    mid = rpc(
        "threads",
        "saveMessage",
        {"threadId": "abc", "data": "demo", "user": "ann", "type": "message"},
    )
    assert rpc("threads", "readMessage", "abc", mid)["data"] == "demo"
    assert rpc("usage", "recordUsage", [{"function": "go"}])["inserted"] == 1
    assert rpc("usage", "listUsage", {})["totalCount"] == 1
    rpc("usage", "linkFunctions", "workshop", ["go"])
    rpc("usage", "linkFunctions", "unused", ["none"])
    assert {
        r["solution"]: r["total"] for r in rpc("usage", "getUsageBySolution", {})
    } == {"workshop": 1, "unused": 0}


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        prepare_client(Path(tmp))
        check(json.loads(Path(sys.argv[1]).read_text()), Path(tmp))
