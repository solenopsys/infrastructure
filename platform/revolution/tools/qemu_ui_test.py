#!/usr/bin/env python3
"""Boot Revolution OS in QEMU with virtio-gpu-device and run the 2-button Converged UI probe."""

import subprocess
import sys
from pathlib import Path


def main() -> None:
    if len(sys.argv) < 3:
        raise SystemExit("usage: qemu_ui_test.py KERNEL UI_BLOCK [--window]")

    kernel = Path(sys.argv[1]).resolve()
    ui_block = Path(sys.argv[2]).resolve()
    show_window = "--window" in sys.argv[3:]

    for required in (kernel, ui_block):
        if not required.is_file():
            raise SystemExit(f"qemu-ui-test: required file is missing: {required}")

    command = [
        "qemu-system-aarch64",
        "-machine", "virt,gic-version=2",
        "-cpu", "cortex-a53",
        "-smp", "4",
        "-m", "256M",
        "-monitor", "none",
        "-serial", "stdio",
        "-global", "virtio-mmio.force-legacy=off",
        "-device", "virtio-mouse-device",
        "-device", f"loader,file={ui_block},addr=0x41000000,force-raw=on",
        "-device", f"loader,file={ui_block},addr=0x42000000,force-raw=on",
        "-kernel", str(kernel),
    ]
    if show_window:
        command.extend(["-device", "virtio-gpu-device"])
    else:
        command.extend(["-nographic"])

    proc = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    output_lines: list[str] = []
    passed = False
    try:
        assert proc.stdout is not None
        for line in proc.stdout:
            output_lines.append(line)
            sys.stdout.write(line)
            sys.stdout.flush()
            if "[ui] 2-BTN PASS" in line:
                passed = True
                break
            if "[ui] FAIL" in line or "NATIVE PROGRAM FAIL" in line:
                break
    finally:
        proc.terminate()
        try:
            _, err = proc.communicate(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            _, err = proc.communicate()

    if not passed:
        sys.stderr.write(err)
        raise SystemExit("qemu-ui-test: did not observe PASS marker")

    print("[qemu-ui-test] Revolution OS baremetal AArch64 2-button UI PASS")


if __name__ == "__main__":
    main()
