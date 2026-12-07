#!/usr/bin/env python3
"""Boot three Revolution guests on one QEMU Ethernet segment."""
import os
from pathlib import Path
import queue
import socket
import subprocess
import sys
import threading
import tempfile
import time


def main():
    quic = sys.argv[1:2] == ["--quic"]
    if quic and len(sys.argv) == 4:
        kernel, driver = sys.argv[2:]
        hw = pingpong = None
    elif not quic and len(sys.argv) == 5:
        kernel, hw, driver, pingpong = sys.argv[1:]
    else:
        raise SystemExit("usage: qemu_mesh_test.py KERNEL HW DRIVER PINGPONG | --quic KERNEL DRIVER")
    protocol = "QUIC" if quic else "UDP"
    configs = tempfile.TemporaryDirectory(prefix="revolution-mesh-")
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as reservation:
        reservation.bind(("", 0))
        port = reservation.getsockname()[1]

    processes = {}
    logs = {node: [] for node in range(1, 4)}
    events = queue.Queue()
    readers = []

    def read_output(node, output):
        for line in output:
            logs[node].append(line)
            events.put((node, line))
        events.put((node, None))

    try:
        for node in logs:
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
                "-netdev", f"socket,id=net0,mcast=239.44.0.1:{port},localaddr=127.0.0.1",
                "-device", f"virtio-net-device,netdev=net0,mac=52:54:00:44:54:{node:02x}",
                "-device", f"loader,file={driver},addr=0x43000000,force-raw=on",
                "-kernel", kernel,
            ]
            if quic:
                config = Path(configs.name) / f"node-{node}.bin"
                config.write_bytes(b"QMSH0001" + os.urandom(32) + int(time.time()).to_bytes(8, "little"))
                command.extend(["-device", f"loader,file={config},addr=0x4e000000,force-raw=on"])
            else:
                command.extend([
                    "-device", f"loader,file={hw},addr=0x41000000,force-raw=on",
                    "-device", f"loader,file={hw},addr=0x42000000,force-raw=on",
                    "-device", f"loader,file={pingpong},addr=0x44000000,force-raw=on",
                ])
            process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            processes[node] = process
            reader = threading.Thread(target=read_output, args=(node, process.stdout))
            reader.start()
            readers.append(reader)

        pending = set(processes)
        deadline = time.monotonic() + 30
        while pending:
            try:
                node, line = events.get(timeout=max(0, deadline - time.monotonic()))
            except queue.Empty:
                raise RuntimeError(f"{protocol} replies missing on guests {sorted(pending)}") from None
            if line is None:
                raise RuntimeError(f"guest {node} exited before the mesh completed")
            if line.strip() == f"[microcore] {protocol} MESH PASS node={node}":
                pending.discard(node)
                print(line, end="")
        print(f"[qemu-mesh-test] three guests exchanged {protocol} data in all six directions")
        return 0
    except (OSError, RuntimeError) as error:
        print(f"qemu-mesh-test: {error}", file=sys.stderr)
        for node, lines in logs.items():
            print(f"guest {node}:\n{''.join(lines)}", file=sys.stderr)
        return 1
    finally:
        for process in processes.values():
            if process.poll() is None:
                process.terminate()
        for process in processes.values():
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
        for reader in readers:
            reader.join()
        configs.cleanup()


if __name__ == "__main__":
    sys.exit(main())
