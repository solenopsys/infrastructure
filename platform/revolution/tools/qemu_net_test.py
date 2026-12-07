#!/usr/bin/env python3
"""Boot Microcore with virtio-net and verify a host-to-guest UDP echo."""

import queue
import socket
import subprocess
import sys
import threading
import time


HOST_PORT = 19007
GUEST_PORT = 19007
PAYLOAD = b"microcore-udp-pingpong-v1"


def main():
    if len(sys.argv) != 5:
        raise SystemExit("usage: qemu_net_test.py KERNEL HW_BLOCK DRIVER_BLOCK PINGPONG_BLOCK")
    kernel, hw, driver, pingpong = sys.argv[1:]
    command = [
        "qemu-system-aarch64",
        "-machine", "virt,gic-version=2",
        "-cpu", "cortex-a53",
        "-smp", "4",
        "-m", "256M",
        "-nographic",
        "-monitor", "none",
        "-serial", "stdio",
        "-global", "virtio-mmio.force-legacy=off",
        "-netdev", f"user,id=net0,hostfwd=udp:127.0.0.1:{HOST_PORT}-:{GUEST_PORT}",
        "-device", "virtio-net-device,netdev=net0",
        "-device", f"loader,file={hw},addr=0x41000000,force-raw=on",
        "-device", f"loader,file={hw},addr=0x42000000,force-raw=on",
        "-device", f"loader,file={driver},addr=0x43000000,force-raw=on",
        "-device", f"loader,file={pingpong},addr=0x44000000,force-raw=on",
        "-kernel", kernel,
    ]
    process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1)
    lines = queue.Queue()
    log = []

    def read_output():
        for line in process.stdout:
            log.append(line)
            lines.put(line)

    threading.Thread(target=read_output, daemon=True).start()
    try:
        deadline = time.monotonic() + 20
        ready = False
        while time.monotonic() < deadline:
            try:
                line = lines.get(timeout=0.25)
            except queue.Empty:
                if process.poll() is not None:
                    break
                continue
            if "UDP READY port=19007" in line:
                ready = True
                break
            if "VIRTIO NET INIT FAIL" in line or "NET DRIVER BLOCK FAIL" in line:
                break
        if not ready:
            raise RuntimeError("guest did not bring up virtio-net")

        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as client:
            client.settimeout(0.5)
            deadline = time.monotonic() + 8
            reply = None
            while time.monotonic() < deadline:
                client.sendto(PAYLOAD, ("127.0.0.1", HOST_PORT))
                try:
                    reply, _ = client.recvfrom(2048)
                    break
                except socket.timeout:
                    continue
        if reply != PAYLOAD:
            raise RuntimeError(f"UDP payload mismatch: {reply!r}")

        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            raise RuntimeError("guest did not finish after the echoed packet")
        if process.returncode != 0:
            raise RuntimeError(f"QEMU exited with status {process.returncode}")
        output = "".join(log)
        if "UDP PINGPONG PASS" not in output:
            raise RuntimeError("guest did not report UDP PINGPONG PASS")
        print(output, end="")
        print(f"[qemu-net-test] UDP echo PASS bytes={len(PAYLOAD)}")
    except Exception as error:
        process.kill()
        process.wait()
        print("".join(log), end="", file=sys.stderr)
        raise SystemExit(f"qemu-net-test: {error}")


if __name__ == "__main__":
    main()
