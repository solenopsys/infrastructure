"""SQL service checks using Organic's generated client and a private disk."""

from cluster import here, prepare_client, deploy, call, Path
from verify import client, node
import tempfile, subprocess


def check(state, profile):
    def rpc(m, *args, **kw):
        return call(state, profile, "clients", m, *args, **kw)

    for service in ["logs", "clients"]:
        deploy(state, profile, service)
        print(call(state, profile, service, "migrate"))
    assert set(call(state, profile, "config", "get", "/services")) == {
        "logs",
        "clients",
    }
    assert rpc("migrate") == dict(version=1, applied=0)
    api = client(profile, state, "clients")
    assert api(
        "createClient", dict(id=" a ", name=" Zed "), operationId="test"
    ) == dict(id="a", name="Zed")
    rpc(
        "createClient",
        {"id": "a", "name": "other"},
        {"$nrpc": {"operationId": "test"}},
        error="conflict",
    )
    rpc("createClient", {"id": "blank", "name": " "}, error="invalid_arguments")
    rpc("getClient", "a", denied=True)
    assert api("getClient", "missing") is None
    assert api("updateClient", "missing", second="other") is None
    rpc("createClient", dict(id="a", name="Other"), error="conflict")
    assert api("createClient", dict(id="b", name="Ann")) == dict(id="b", name="Ann")
    assert api("getClient", "a") == dict(id="a", name="Zed")
    assert api("listClients") == [dict(id="b", name="Ann"), dict(id="a", name="Zed")]
    assert api("updateClient", "a", second=" Bob ") == dict(id="a", name="Bob")
    contact = dict(id="t", clientId="a", type="email", value="a@example.org")
    assert api("createContact", contact) == contact
    assert api("getContact", "t") == contact
    assert api("listContacts", "a") == [contact]
    assert api("joinContacts", "a") == [
        dict(parent=dict(id="a", name="Bob"), row=contact)
    ]
    assert api("explainContacts", "a")["used_index"]
    assert api("updateContact", "t", second=dict(value="new")) == dict(
        contact, value="new"
    )
    assert api("updateContact", "t", second=dict(type="phone")) == dict(
        contact, type="phone", value="new"
    )
    assert api(
        "updateContact", "t", second=dict(type="other", value="changed")
    ) == dict(contact, type="other", value="changed")
    rpc("updateContact", "t", {"clientId": "b"}, error="invalid_arguments")
    assert api("deleteContact", "t")
    assert not api("deleteContact", "t")
    assert api("createContact", contact) == contact
    assert api("deleteClient", "a")
    assert api("getContact", "t") is None
    assert api("getClient", "a") is None
    assert api("countClients") == 1
    assert api("countContacts") == 0
    rpc("createContact", contact, error="conflict")
    rpc("insertClients", [["c", "Cc"], ["b", "Bb"]], error="conflict")
    assert api("getClient", "c") is None
    assert api(
        "createClient", dict(id=" a ", name=" Zed "), operationId="test"
    ) == dict(id="a", name="Zed")
    assert api("getClient", "a") is None
    assert call(state, profile, "logs", "inspectLogs") == dict(totalCount=0)
    print("CLIENTS CRUD PASS")


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Assertions required")
    subprocess.run(["bun", "build.ts"], cwd=here, check=True)
    with tempfile.TemporaryDirectory(dir=here / "zig-out") as tmp:
        state = Path(tmp)
        prepare_client(state)
        with node(state, 768) as p:
            check(state, p)
        with node(state, 768) as p:
            assert call(state, p, "clients", "migrate") == dict(version=1, applied=0)
            assert client(p, state, "clients")("listClients") == [
                dict(id="b", name="Ann")
            ]
            print("CLIENTS RESTART PASS")
