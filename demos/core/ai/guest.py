"""Local serial client for the CASE RutineSet on a Revolution microvm."""

import os
import select
import shutil
import signal
import struct
import subprocess
import tempfile
import time
from contextlib import contextmanager
from pathlib import Path

from blocks import HERE, STORE, assemble

ARCH = os.environ.get("CASE_ARCH", "x86_64")
TIMEOUT = 90 if ARCH == "x86_64" else 1200
EMBED, ADD, ROUTE, DROP, PING = range(1, 6)
NONE = 0xFFFFFFFF


class Guest:
    def __init__(self, process):
        self.proc = process
        self.failed = False
        self.log = bytearray()
        while not self.log.endswith(b"CASE READY\n"):
            self.log.extend(self.read(1))
            if (
                b"CASE BAD BLOCK" in self.log
                or b"panic:" in self.log
                or len(self.log) > 16384
            ):
                raise RuntimeError(self.log.decode(errors="replace"))

    def read(self, size):
        end = time.monotonic() + TIMEOUT
        data = bytearray()
        while len(data) < size:
            if not select.select(
                [self.proc.stdout], [], [], max(0, end - time.monotonic())
            )[0]:
                raise TimeoutError(
                    "Revolution timeout: " + self.log.decode(errors="replace")
                )
            part = os.read(self.proc.stdout.fileno(), size - len(data))
            if not part:
                raise RuntimeError(
                    "Revolution exited: " + self.log.decode(errors="replace")
                )
            data.extend(part)
        return data

    def call(self, op, text="", context=1, index=0):
        # The freestanding UART polls for input. Park this single-client VM
        # between calls, so an idle HTTP server consumes no guest CPU.
        if self.failed or self.proc.poll() is not None:
            raise RuntimeError("Restart the disconnected guest")
        self.proc.send_signal(signal.SIGCONT)
        try:
            return self.exchange(op, text, context, index)
        except (OSError, RuntimeError):
            # A partial frame must never be mistaken for the next reply.
            self.failed = True
            raise
        finally:
            self.proc.send_signal(signal.SIGSTOP)

    def exchange(self, op, text, context, index):
        raw = text.encode()
        if len(raw) > 4096:
            raise ValueError("Text exceeds 4096 UTF-8 bytes")
        self.proc.stdin.write(struct.pack("<HHII", op, len(raw), context, index) + raw)
        self.proc.stdin.flush()
        status, idx, score = struct.unpack("<IIf", self.read(12))
        if status in (1, 2, 3):
            raise ValueError(
                {
                    1: "Bad request",
                    2: "Token absent from CASE vocabulary",
                    3: "Example limit reached",
                }[status]
            )
        if op == ROUTE and status in (0, 5):
            return idx, score, status == 0
        if status:
            raise RuntimeError(f"Guest error {status}, detail {idx}")
        if op == EMBED:
            return idx, struct.unpack("<384f", self.read(1536))
        return idx, score


@contextmanager
def boot(store=STORE):
    with tempfile.TemporaryDirectory(dir=HERE / "zig-out") as folder:
        image = Path(folder) / "model.img"
        assemble(store, image)
        # Use the same virt boards and boot hart counts as Revolution.
        if ARCH == "x86_64":
            board = [
                "-machine",
                "microvm",
                "-accel",
                "kvm",
                "-cpu",
                "host",
                "-smp",
                "1",
            ]
            base = 0
        elif ARCH == "aarch64":
            board = [
                "-machine",
                "virt,gic-version=2",
                "-cpu",
                "cortex-a53",
                "-smp",
                "4",
            ]
            base = 0x40000000
        elif ARCH == "riscv64":
            board = ["-machine", "virt", "-cpu", "sifive-u54", "-smp", "4"]
            base = 0x80000000
        else:
            raise ValueError(f"Unsupported CASE_ARCH: {ARCH}")
        kernel = "case-kernel" if ARCH == "x86_64" else f"case-kernel-{ARCH}"
        name = f"qemu-system-{ARCH}"
        emulator = shutil.which(name)
        if not emulator and ARCH == "riscv64":
            # Support an unpacked QEMU + OpenSBI without a system installation.
            emulator = shutil.which(name, path=str(HERE / "zig-out/rvtools/usr/bin"))
        if not emulator:
            raise FileNotFoundError(f"Install {name} to run CASE_ARCH={ARCH}")
        kernel_path = HERE / "zig-out/z" / kernel
        if not kernel_path.exists():
            kernel_path = HERE / "zig-out/bin" / kernel
        cmd = [
            emulator,
            *board,
            "-m",
            "768M",
            "-display",
            "none",
            "-monitor",
            "none",
            "-serial",
            "stdio",
            "-no-reboot",
            "-device",
            f"loader,file={image},addr={base + 192 * (1 << 20):#x},force-raw=on",
            "-kernel",
            str(kernel_path),
        ]
        with subprocess.Popen(
            cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE
        ) as proc:
            try:
                guest = Guest(proc)
                image.unlink()
                guest.call(PING)
                yield guest
            finally:
                proc.send_signal(signal.SIGCONT)
                proc.terminate()
                try:
                    proc.wait(5)
                except subprocess.TimeoutExpired:
                    proc.kill()
