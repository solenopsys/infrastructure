"""One writer. The OS index selects immutable BootBlocks, never loose build paths."""
import json
from uuid import uuid4

from .store import check_hash, digest, encode, publish, require


class Index:
    def __init__(self, store):
        self.store = store
        self.slots = [store.root / f"os.{i}" for i in range(2)]

    def read(self):
        copies = []
        for i, slot in enumerate(self.slots):
            try:
                data = slot.read_bytes()
            except FileNotFoundError:
                continue
            if len(data) != 4096 or data[:64] != digest(data[64:]).encode():
                continue
            item = json.loads(data[64:].rstrip(b"\0"))
            require(item["format"] == "RVOS2" and item["phase"] in ("stable", "armed", "trying"),
                    "invalid OS index")
            copies.append((item["generation"], i, item))
        require(copies, "no valid OS index, recovery required")
        _, self.active, self.state = max(copies)
        self.store.publisher = self.state.get("publisher")
        self.store.original = self.state.get("original")
        return self.state

    def write(self, state):
        item = dict(state, generation=state["generation"] + 1)
        body = encode(item).ljust(4032, b"\0")
        require(len(body) == 4032, "OS index overflow")
        raw = digest(body).encode() + body
        # First commit to the inactive slot. Mirror before handing control to
        # a trial so losing either copy cannot resurrect an armed attempt.
        for i in (1 - self.active, self.active):
            publish(self.slots[i], raw)
            require(self.slots[i].read_bytes() == raw, "OS index readback failed")
        self.state = item
        return item

    def initialize(self, version, publisher=None):
        require(not any(p.exists() for p in self.slots), "OS index already exists")
        self.store.resolve(version)
        self.active = 1
        self.store.publisher = publisher
        self.store.original = version
        return self.write(dict(format="RVOS2", phase="stable", generation=0,
                               publisher=publisher, original=version,
                               stable=self.store.boot_block(version, True), previous=None,
                               trial=None, attempt=None, result="imported"))

    def version(self, field):
        key = self.state[field]
        return self.store.version(key, field != "trial") if key else None

    def arm(self, version, generation):
        s = self.state
        require(s["phase"] == "stable" and s["generation"] == generation, "busy or stale generation")
        require(check_hash(version) != self.version("stable"), "release already stable")
        self.store.resolve(version)
        return self.write(dict(s, phase="armed", trial=self.store.boot_block(version, False),
                               attempt=uuid4().hex, result="pending"))

    def select(self):
        """Only called at a new boot, with the previous VM stopped."""
        s = self.read()
        if s["phase"] == "trying":
            self.reject("interrupted trial")
        elif s["phase"] == "armed":
            try:
                version = self.version("trial")
                self.store.resolve(version)
            except (ValueError, OSError) as error:
                self.reject(str(error))
            else:
                self.write(dict(s, phase="trying"))
                return version, s["attempt"]
        try:
            version = self.version("stable")
            self.store.resolve(version)
        except (ValueError, OSError):
            previous = self.state["previous"]
            if not previous:
                raise
            version = self.version("previous")
            self.store.resolve(version)
            self.write(dict(self.state, stable=previous, previous=None, result="damaged stable release"))
        return version, None

    def reject(self, reason):
        require(self.state["phase"] in ("armed", "trying"), "no trial")
        return self.write(dict(self.state, phase="stable", trial=None, attempt=None,
                               result="rollback: " + reason[:240]))

    def confirm(self, version, attempt, generation):
        s = self.state
        require(s["phase"] == "trying" and s["attempt"] == attempt and s["generation"] == generation
                and self.version("trial") == version, "stale boot confirmation")
        self.store.resolve(version)
        return self.write(dict(s, phase="stable", stable=self.store.boot_block(version, True),
                               previous=s["stable"], trial=None, attempt=None, result="confirmed"))
