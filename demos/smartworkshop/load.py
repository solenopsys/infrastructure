"""Exercise a private disk-backed node with dynamic traffic through Organic."""

import hashlib
import json
import random
import struct
import subprocess
import tempfile
import time
from collections import Counter
from cluster import Path, here, prepare_client, deploy, call
from verify import node, client


def disk_stats(state):
    # Read both Revolution Volume superblocks and walk only the committed tail.
    with (state / "node-0.raw").open("rb") as f:
        base = 8192 + 64 * 1024 * 1024
        f.seek(base)
        heads = []
        for i in range(2):
            page = f.read(4096)
            if (
                page[:8] == b"DTVK0001"
                and hashlib.sha256(page[:64]).digest() == page[64:96]
            ):
                heads.append(struct.unpack_from("<QQQ", page, 8))
        assert heads, "Missing Behemoth head"
        generation, op, tail = max(heads)
        kinds = Counter()
        while f.tell() < base + tail:
            header = f.read(4096)
            size = struct.unpack_from("<I", header, 32)[0]
            assert 4096 <= size <= 1048576 and size & (size - 1) == 0
            block = f.read(size)
            assert (
                block[:4] == b"BHM1" and hashlib.sha256(block).digest() == header[:32]
            )
            kinds[block[4]] += 1
        assert f.tell() == base + tail
        return dict(
            generation=generation,
            op=op,
            tail=tail,
            blocks=sum(kinds.values()),
            schemas=kinds[4],
            columns=kinds[6],
            tables=kinds[9],
            row_snapshots=kinds[8],
            indexed_snapshots=kinds[14],
            groups=kinds[10],
        )


def verify(logs, rows, cold):
    ordered = sorted(rows, key=lambda e: -e["ts"])
    method = "listCold" if cold else "listHot"
    assert logs(method, {}) == dict(totalCount=len(rows), items=ordered[:100])
    for offset in [0, len(rows) // 2, len(rows) - 9, len(rows) + 1]:
        page = logs(method, dict(limit=15, offset=offset))
        assert page == dict(
            totalCount=len(rows), items=ordered[offset : offset + 15]
        ), (offset, page)
    start, end = ordered[-3000]["ts"], ordered[3000]["ts"]
    selected = [
        e
        for e in ordered
        if start <= e["ts"] <= end
        and e["level"] >= 2
        and e["source"] == "s3"
        and e["message"].startswith("evt-")
    ]
    query = dict(
        source="s3",
        from_ts=start,
        to_ts=end,
        filter=dict(level=dict(gte=2), message=dict(startsWith="evt-")),
        offset=7,
        limit=12,
    )
    assert logs(method, query) == dict(totalCount=len(selected), items=selected[7:19])
    assert logs("inspectLogs", dict(level={"in": [2, 3]})) == dict(
        totalCount=0 if cold else sum(e["level"] >= 2 for e in rows)
    )
    levels = Counter(str(e["level"]) for e in rows)
    stats = dict(
        totalHot=0 if cold else len(rows),
        totalCold=len(rows) if cold else 0,
        byLevel=levels,
        bySource=Counter(e["source"] for e in rows),
        errors=levels["3"],
        warnings=levels["2"],
    )
    assert logs("getStatistic") == stats
    print("checked", method, len(rows), "filtered", len(selected), flush=True)


def run(state, total=32768):
    seed = time.time_ns()
    rng = random.Random(seed)
    start = seed // 1000000 - total
    indices = list(range(total))
    rng.shuffle(indices)
    rows = [
        dict(
            ts=start + i,
            source="s" + str(rng.randrange(8)),
            level=rng.randrange(4),
            code=rng.randrange(1000),
            message="evt-" + str(i),
        )
        for i in indices
    ]
    report = dict(seed=seed, rows=total)
    prepare_client(state)
    with node(state) as profile:
        deploy(state, profile, "logs")
        report["before"] = disk_stats(state)
        assert call(state, profile, "logs", "migrate") == dict(version=3, applied=3)
        report["empty"] = disk_stats(state)
        print(report, flush=True)
        assert report["empty"]["tables"] == report["before"]["tables"] + 1
        assert report["empty"]["schemas"] == report["before"]["schemas"] + 1
        assert report["empty"]["columns"] == 0
        logs = client(profile, state)
        assert logs("listHot", {}) == dict(items=[], totalCount=0)
        report["samples"] = []
        began = time.monotonic()
        for i in range(0, total, 64):
            batch = rows[i : i + 64]
            assert logs("writeBatch", batch, operationId="batch-" + str(i)) == len(
                batch
            )
            if i == 0 or (i + 64) % 2048 == 0:
                progress = i + len(batch)
                assert logs("inspectLogs") == dict(totalCount=progress)
                if progress in [20480, total]:
                    report["samples"].append({"rows": progress, **disk_stats(state)})
                print(
                    progress,
                    "committed",
                    round(time.monotonic() - began, 2),
                    "s",
                    flush=True,
                )
        report["seconds"] = round(time.monotonic() - began, 3)
        verify(logs, rows, False)
    report["written"] = disk_stats(state)
    print(report, flush=True)
    for key in ["columns", "groups", "tail"]:
        assert report["written"][key] > report["empty"][key]
    with node(state) as profile:
        assert call(state, profile, "logs", "migrate") == dict(version=3, applied=0)
        logs = client(profile, state)
        assert logs("writeBatch", rows[:64], operationId="batch-0") == 64
        verify(logs, rows, False)
        assert logs("archiveHotToCold") == total
        assert logs("archiveHotToCold") == 0
        verify(logs, rows, True)
    report["archived"] = disk_stats(state)
    assert report["archived"]["columns"] == report["written"]["columns"]
    with node(state) as profile:
        logs = client(profile, state)
        verify(logs, rows, True)
        assert logs("write", rows[0]) is None
        assert logs("listHot", {}) == dict(items=[rows[0]], totalCount=1)
    report["final"] = disk_stats(state)
    (state / "report.json").write_text(json.dumps(report, indent=2))
    print("LOGS DISK PASS", report)


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Assertions must be enabled")
    subprocess.run(["bun", "build.ts"], cwd=here, check=True)
    state = Path(tempfile.mkdtemp(prefix="load-", dir=here / "zig-out"))
    print(state, flush=True)
    run(state)
