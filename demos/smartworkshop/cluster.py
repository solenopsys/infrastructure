"""Deploy compiled services on disposable Detonation disks through Organic."""

import base64
import hashlib
import json
import re
import sys
from pathlib import Path

here = Path(__file__).resolve().parent
root = here.parents[1]
tools = root / "platform/detonation/tools"
sys.path.insert(0, str(tools))
from deploy_service import call, prepare_client


active = json.loads((here / "active.json").read_text())


if (
    not isinstance(active, list)
    or any(
        not isinstance(name, str)
        or not re.fullmatch("[a-z]+", name)
        or len(list((here / "modules").glob("*/" + name + "/service.ts"))) != 1
        or len(list((here / "modules").glob("*/" + name + "/command.ts"))) != 1
        for name in active
    )
    or len(set(active)) != len(active)
):
    raise ValueError("Invalid service list in active.json")


def deploy(directory, profile, name, artifact=None):
    if name not in active or (
        artifact and not re.fullmatch(name + r"-v[0-9]+", artifact)
    ):
        raise ValueError(f"Inactive service {name}")
    code = (here / "zig-out" / ((artifact or name) + ".zbc")).read_bytes()
    block = code.ljust(max(4096, 1 << (len(code) - 1).bit_length()), b"\0")
    result = call(
        directory, profile, "mosaic", "put", base64.b64encode(block).decode(), "1"
    )
    assert result["hash"] == hashlib.sha256(block).hexdigest()
    call(
        directory,
        profile,
        "config",
        "set",
        "/services/" + name,
        {"hash": result["hash"], "length": len(code)},
    )


if __name__ == "__main__":
    import argparse
    import tempfile

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("profile", type=Path)
    args = parser.parse_args()
    profile = json.loads(args.profile.read_text())
    with tempfile.TemporaryDirectory() as tmp:
        directory = Path(tmp)
        prepare_client(directory)
        for name in active:
            deploy(directory, profile, name)
            print(name, call(directory, profile, name, "migrate"))
