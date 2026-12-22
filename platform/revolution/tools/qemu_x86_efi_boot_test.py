#!/usr/bin/env python3
"""Boot x86-64 Revolution through OVMF and probe a separate blank QEMU NVMe disk."""
import argparse
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile
import time


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path)
    parser.add_argument("--firmware", type=Path, default=Path("/usr/share/OVMF/x64/OVMF.4m.fd"))
    parser.add_argument("--disk-bus", choices=("nvme", "sata"), default="nvme")
    args = parser.parse_args()
    for path in (args.image, args.firmware):
        if not path.is_file():
            raise SystemExit(f"qemu-x86-efi-boot-test: file not found: {path}")

    with tempfile.TemporaryDirectory(prefix="revolution-efi-nvme-") as temporary:
        data_disk = Path(temporary) / "blank-data-nvme.raw"
        with data_disk.open("wb") as disk:
            disk.truncate(128 * 1024 * 1024)
        command = [
            "qemu-system-x86_64", "-machine", "q35", "-cpu", "max", "-m", "512M", "-smp", "2",
            "-nographic", "-monitor", "none", "-serial", "stdio", "-no-reboot", "-bios", str(args.firmware),
        ]
        if args.disk_bus == "nvme":
            command += [
                "-drive", f"if=none,id=boot,file={args.image.resolve()},format=raw,readonly=on",
                "-device", "nvme,serial=rev-efi-test,drive=boot",
            ]
        else:
            command += ["-drive", f"if=ide,file={args.image.resolve()},format=raw"]
        command += [
            "-drive", f"if=none,id=data,file={data_disk},format=raw",
            "-device", "nvme,serial=rev-clean-data,drive=data",
        ]
        guest = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        captured = bytearray()
        markers = (
            b"[revolution] BOOT DISK WRITE+FLUSH PASS",
            b"[microcore] BUDDY DISK BOOT PASS routines=2",
        )
        try:
            deadline = time.monotonic() + 60
            while not all(marker in captured for marker in markers):
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise RuntimeError("timed out waiting for the x86 UEFI/NVMe serial markers")
                ready, _, _ = select.select([guest.stdout], [], [], remaining)
                if not ready:
                    continue
                data = os.read(guest.stdout.fileno(), 16384)
                if not data:
                    raise RuntimeError(f"QEMU exited with status {guest.wait()} before the markers")
                captured.extend(data)
                sys.stdout.buffer.write(data)
                sys.stdout.flush()
            print("[qemu-x86-efi-boot-test] UEFI boot + blank NVMe write/flush/read PASS")
        except Exception:
            raise
        finally:
            guest.kill()
            guest.wait()


if __name__ == "__main__":
    main()
