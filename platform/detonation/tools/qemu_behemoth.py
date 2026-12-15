"""Isolate the guests and shuttle only the serialized request and reply."""
from contextlib import contextmanager
from pathlib import Path
import socket
import subprocess
import sys
import tempfile

CONTROL = 112 << 20
DISK = 113 << 20


def receive(channel, size):
    data = bytearray()
    while len(data) < size:
        part = channel.recv(size - len(data))
        if not part:
            raise RuntimeError("guest disconnected")
        data.extend(part)
    return data


def expect(channel, marker):
    line = bytearray()
    while not line.endswith(b"\n") and len(line) < 128:
        line.extend(receive(channel, 1))
    if line.strip() != marker.encode():
        raise RuntimeError((marker, line))


@contextmanager
def guest(ram, mode, image=b""):
    with ram.open("wb") as f:
        f.truncate(128 << 20)
        f.seek(CONTROL)
        f.write(bytes([mode]))
        f.seek(DISK)
        f.write(image)
    cmd = ["qemu-system-aarch64", "-machine", "virt,memory-backend=ram",
           "-object", f"memory-backend-file,id=ram,size=128M,mem-path={ram},share=on",
           "-cpu", "cortex-a53", "-m", "128M", "-nographic", "-monitor", "none",
           "-kernel", sys.argv[1]]
    host, serial = socket.socketpair()
    with host, serial, subprocess.Popen(cmd, stdin=serial, stdout=serial) as vm:
        serial.close()
        host.settimeout(15)
        try:
            yield host
        finally:
            vm.kill()
            vm.wait()


def boot(directory, mode, expected, image=b""):
    ram = directory / "worker"
    with guest(ram, mode, image) as vm:
        expect(vm, expected)
    with ram.open("rb") as f:
        f.seek(DISK)
        return f.read(4 << 20)


with tempfile.TemporaryDirectory() as path:
    folder = Path(path)
    base = boot(folder, 0, "PASS")
    for stage, marker in enumerate(["BEFORE", "TORN", "AFTER"], 1):
        interrupted = boot(folder, stage, marker, base)
        replayed = boot(folder, 5 if stage == 3 else 4, "PASS", interrupted)
        boot(folder, 5, "PASS", replayed)
        print(f"Behemoth QEMU {marker} recovery PASS")
    for coordinator, worker, size in [(6, 8, 4152), (9, 10, 56)]:
        with guest(folder / "coordinator", coordinator) as source:
            expect(source, "SEND")
            request = receive(source, size)
            if coordinator == 6:
                with guest(folder / "worker", 7) as interrupted:
                    expect(interrupted, "READY")
                    interrupted.sendall(request)
                    expect(interrupted, "INTERRUPTED")
            with guest(folder / "worker", worker) as target:
                expect(target, "READY")
                target.sendall(request)
                result = receive(target, 72)
                expect(target, "PASS")
            source.sendall(result)
            expect(source, "PASS")
            print(f"Behemoth QEMU branch PASS, {len(request)+len(result)} payload bytes")
