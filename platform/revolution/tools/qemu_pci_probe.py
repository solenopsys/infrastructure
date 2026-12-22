#!/usr/bin/env python3
"""Boot the Revolution PCI probe on Q35 with QEMU NVMe and a PCIe NIC."""
from pathlib import Path
import subprocess
import sys
import tempfile


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit("usage: qemu_pci_probe.py REVOLUTION_KERNEL")
    kernel = Path(sys.argv[1]).resolve()
    if not kernel.is_file():
        raise SystemExit(f"qemu-pci-probe: kernel does not exist: {kernel}")

    with tempfile.TemporaryDirectory(prefix="revolution-q35-pci-") as temporary:
        nvme_image = Path(temporary) / "nvme.raw"
        with nvme_image.open("wb") as disk:
            disk.truncate(64 * 1024 * 1024)

        command = [
            "qemu-system-x86_64",
            "-machine", "q35",
            "-cpu", "max",
            "-m", "512M",
            "-nographic", "-monitor", "none", "-serial", "stdio",
            "-no-reboot",
            "-device", "isa-debug-exit,iobase=0xf4,iosize=0x04",
            "-drive", f"if=none,id=nvm,file={nvme_image},format=raw",
            "-device", "nvme,serial=rev-q35-probe,drive=nvm",
            "-netdev", "user,id=net0",
            "-device", "virtio-net-pci,netdev=net0",
            "-kernel", str(kernel),
        ]
        try:
            result = subprocess.run(command, capture_output=True, text=True, timeout=20)
        except subprocess.TimeoutExpired as error:
            stdout = error.stdout or ""
            stderr = error.stderr or ""
            if isinstance(stdout, bytes):
                stdout = stdout.decode(errors="replace")
            if isinstance(stderr, bytes):
                stderr = stderr.decode(errors="replace")
            sys.stdout.write(stdout)
            sys.stderr.write(stderr)
            raise SystemExit("qemu-pci-probe: guest did not finish")

        output = result.stdout + result.stderr
        sys.stdout.write(output)
        if (result.returncode != 33 or
                "[pci] Q35 PCIe ENUMERATION PASS" not in output or
                "[nvme] IDENTIFY READ WRITE FLUSH VERIFY PASS" not in output):
            raise SystemExit(f"qemu-pci-probe: QEMU exited with status {result.returncode}")
        print("[qemu-pci-probe] Q35 PCI discovery and NVMe I/O PASS")


if __name__ == "__main__":
    main()
