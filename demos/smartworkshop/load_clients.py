"""Drive typed row tables through Organic, with one QUIC session per RPC group."""

import random, subprocess, time, tempfile, json
from cluster import here, Path, call, deploy, prepare_client
from verify import client, node
from load import disk_stats


def customer(i):
    return [f"c{i:05}", f"N{i:05}"]


def contact(i):
    return [f"t{i:05}", customer(i * 3 // 10)[0], "tel", f"{i:05}"]


def run(state):
    report = {}

    def record(stage):
        s = disk_stats(state)
        report[stage] = s
        print(stage, s, flush=True)
        (state / "report.json").write_text(json.dumps(report, indent=2))

    prepare_client(state)
    with node(state, 768) as profile:
        deploy(state, profile, "clients")
        assert call(state, profile, "clients", "migrate") == dict(version=1, applied=1)
        api = client(profile, state, "clients")
        record("empty")
        assert (
            report["empty"]["row_snapshots"] == 2
            and report["empty"]["indexed_snapshots"] == 2
        )
        for method, size, make, batch in [
            ("insertClients", 30000, customer, 128),
            ("insertContacts", 100000, contact, 96),
        ]:
            start = time.monotonic()
            group = batch * 16
            for i in range(0, size, group):
                reqs = []
                for j in range(i, min(size, i + group), batch):
                    rows = [make(k) for k in range(j, min(size, j + batch))]
                    reqs.append(
                        dict(
                            method=method,
                            args=[rows, {"$nrpc": {"operationId": method + str(j)}}],
                        )
                    )
                result = api("batch", reqs)
                assert result == [len(r["args"][0]) for r in reqs], (i, result)
                if i % (group * 5) == 0 or i + group >= size:
                    print(
                        method,
                        min(size, i + group),
                        round(time.monotonic() - start, 2),
                        flush=True,
                    )
            report[method + "Seconds"] = round(time.monotonic() - start, 3)
            record(method)
        assert api("countClients") == 30000
        assert api("countContacts") == 100000
        assert api("listClients", dict(offset=29999, limit=2)) == [
            dict(id="c29999", name="N29999")
        ]
        rng = random.Random(57)
        sample = rng.sample(range(1000, 30000), 32)
        for start in range(0, 32, 8):
            ids = sample[start : start + 8]
            assert api(
                "batch", [dict(method="getClient", args=[customer(i)[0]]) for i in ids]
            ) == [dict(id=customer(i)[0], name=customer(i)[1]) for i in ids]
            assert api(
                "batch",
                [
                    dict(method="updateClient", args=[customer(i)[0], "changed"])
                    for i in ids
                ],
            ) == [dict(id=customer(i)[0], name="changed") for i in ids]
        report["lookup"] = api("explainContacts", "c29999")
        print("indexed lookup", report["lookup"])
        assert (
            report["lookup"]["used_index"]
            and report["lookup"]["index_entries"] == 3
            and report["lookup"]["rows_returned"] == 3
        )
        for n in sample[:6]:
            cid = customer(n)[0]
            matches = [
                dict(zip(["id", "clientId", "type", "value"], contact(i)))
                for i in range((n * 10 + 2) // 3, ((n + 1) * 10 + 2) // 3)
            ]
            assert api("listContacts", cid) == matches
            assert api("joinContacts", cid) == [
                dict(parent=dict(id=cid, name="changed"), row=r) for r in matches
            ]
        record("beforeDelete")
        for i in range(0, 120, 10):
            assert (
                api("deleteClients", [customer(k)[0] for k in range(i, i + 10)]) == 10
            )
        assert api("countClients") == 29880
        assert api("countContacts") == 99600
        assert api("getContact", "t00399") is None
        assert api("getContact", "t00400")["clientId"] == "c00120"
        record("cascade")
    with node(state, 768) as profile:
        api = client(profile, state, "clients")
        assert call(state, profile, "clients", "migrate") == dict(version=1, applied=0)
        assert api("countClients") == 29880
        assert api("countContacts") == 99600
        assert api("getClient", customer(sample[-1])[0])["name"] == "changed"
        assert api("listContacts", "c00001") == []
        assert len(api("listContacts", "c29999")) == 3
        record("reopened")
        print("CLIENTS DISK PASS")


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Assertions required")
    subprocess.run(["bun", "build.ts"], cwd=here, check=True)
    state = Path(tempfile.mkdtemp(prefix="clients-", dir=here / "zig-out"))
    print(state, flush=True)
    run(state)
