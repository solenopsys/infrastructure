#!/usr/bin/env python3
"""Cold boot Revolution twice from the same Buddy disk."""
import argparse
import os
import select
from pathlib import Path
import shutil
import subprocess
import tempfile
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path)
    parser.add_argument("--firmware", type=Path, default=Path("/usr/share/AAVMF/AAVMF_CODE.fd"))
    parser.add_argument("--probe-storage", action="store_true")
    parser.add_argument("--expect", action="append", default=[])
    parser.add_argument("--native-set", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="revolution-disk-test-") as workspace:
        image = args.image
        if args.probe_storage:
            image = Path(workspace) / "node.img"
            shutil.copyfile(args.image, image)
        verify(args, image)


def verify(args, image):
    mode = "cache=writeback" if args.probe_storage else "readonly=on"
    command = [
        "qemu-system-aarch64", "-machine", "virt,gic-version=2", "-cpu", "cortex-a53",
        "-smp", "4", "-m", "256M", "-nographic", "-monitor", "none",
        "-bios", str(args.firmware),
        "-global", "virtio-mmio.force-legacy=off",
        "-drive", f"if=none,id=boot,file={image},format=raw,{mode}",
        "-device", "virtio-blk-device,drive=boot,bootindex=1",
    ]
    if args.native_set:
        verify_native_set(command)
        return
    markers = ("Revolution: Buddy manifest, kernel and MCB blocks verified", *args.expect)
    stages = ("BOOT DISK WRITE+FLUSH PASS", "BOOT DISK RESTART PASS")
    for stage in stages:
        try:
            result = subprocess.run(command, capture_output=True, text=True, timeout=40)
        except subprocess.TimeoutExpired as error:
            print((error.stdout or b"").decode(errors="replace"), end="", flush=True)
            raise
        print(result.stdout, end="", flush=True)
        expected = (*markers, stage) if args.probe_storage else markers
        if result.returncode or not all(marker in result.stdout for marker in expected):
            raise RuntimeError(f"disk boot failed ({result.returncode})\n{result.stderr}")


def verify_native_set(command):
    marker = b"[revolution] NATIVE RUTINESET LIFECYCLE PASS"
    captured = bytearray()
    with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as guest:
        try:
            deadline = time.monotonic() + 40
            while marker not in captured:
                ready, _, _ = select.select([guest.stdout], [], [], max(0, deadline - time.monotonic()))
                if time.monotonic() >= deadline or not ready:
                    raise RuntimeError("timed out waiting for the native RutineSet")
                data = os.read(guest.stdout.fileno(), 16384)
                if not data:
                    raise RuntimeError("guest exited before the native RutineSet passed")
                captured.extend(data)
        finally:
            guest.kill()
            guest.wait()
            print(captured.decode(errors="replace"), end="", flush=True)


if __name__ == "__main__":
    main()
