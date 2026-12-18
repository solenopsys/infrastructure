"""Deploy compiled services on disposable Detonation disks through Organic."""

import base64
import hashlib
import sys
from pathlib import Path

here = Path(__file__).resolve().parent
root = here.parents[1]
tools = root / "platform/detonation/tools"
sys.path.insert(0, str(tools))
from deploy_service import call, prepare_client


def deploy(directory, profile, name, artifact=None):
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
