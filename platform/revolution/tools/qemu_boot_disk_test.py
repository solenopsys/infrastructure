#!/usr/bin/env python3
"""Cold boot Revolution twice from the same Buddy disk."""
import argparse
from pathlib import Path
import shutil
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path)
    parser.add_argument("--firmware", type=Path, default=Path("/usr/share/AAVMF/AAVMF_CODE.fd"))
    parser.add_argument("--detonation", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="revolution-disk-test-") as workspace:
        image = args.image
        if args.detonation:
            image = Path(workspace) / "node.img"
            shutil.copyfile(args.image, image)
        verify(args, image)


def verify(args, image):
    mode = "cache=writeback" if args.detonation else "readonly=on"
    command = [
        "qemu-system-aarch64", "-machine", "virt,gic-version=2", "-cpu", "cortex-a53",
        "-smp", "4", "-m", "256M", "-nographic", "-monitor", "none",
        "-bios", str(args.firmware),
        "-global", "virtio-mmio.force-legacy=off",
        "-drive", f"if=none,id=boot,file={image},format=raw,{mode}",
        "-device", "virtio-blk-device,drive=boot,bootindex=1",
    ]
    markers = ("Revolution: Buddy manifest, kernel and MCB blocks verified",)
    markers += (
        "[detonation] BUDDY SERVICES PASS",
        "[microcore] BUDDY DISK BOOT PASS routines=8",
    ) if args.detonation else (
        "Hello from native hw!",
        "[disk-routine] Second Buddy program started",
        "[microcore] BUDDY DISK BOOT PASS routines=2",
    )
    stages = ("BOOT DISK WRITE+FLUSH PASS", "BOOT DISK RESTART PASS")
    for stage in stages:
        try:
            result = subprocess.run(command, capture_output=True, text=True, timeout=40)
        except subprocess.TimeoutExpired as error:
            print((error.stdout or b"").decode(errors="replace"), end="", flush=True)
            raise
        print(result.stdout, end="", flush=True)
        expected = (*markers, stage) if args.detonation else markers
        if result.returncode or not all(marker in result.stdout for marker in expected):
            raise RuntimeError(f"disk boot failed ({result.returncode})\n{result.stderr}")


if __name__ == "__main__":
    main()
