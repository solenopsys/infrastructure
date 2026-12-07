#!/usr/bin/env python3
"""Run Microcore HTTP with a separately compiled zRun JavaScript backend."""

import queue
import concurrent.futures
import struct
import socket
import subprocess
import sys
import threading
import time
from pathlib import Path

HOST_PORT = 18080
REQUEST = b"GET / HTTP/1.1\r\nHost: microcore\r\nConnection: close\r\n\r\n"
BENCH_REQUEST = b"GET / HTTP/1.1\r\nHost: microcore\r\n\r\n"
EXPECTED_BODY = b"Hello from zRun HTTP backend!\n42\n"


def build_backend(root: Path):
    repo_root = root.parent.parent
    zrun_root = repo_root / "libs/zRun"
    compiler = zrun_root / "zig-out/bin/zrun-compile"
    vm_block = zrun_root / "zig-out/blocks/zrun-vm.mcb"
    if not compiler.is_file() or not vm_block.is_file():
        subprocess.run(["zig", "build", "-Doptimize=small"], cwd=zrun_root, check=True)
        subprocess.run(["zig", "build", "microcore-vm", "-Doptimize=small"], cwd=zrun_root, check=True)
    output = root / "zig-out/blocks"
    output.mkdir(parents=True, exist_ok=True)
    artifact = output / "http-backend.zbc"
    data_block = output / "http-backend.zbd"
    with artifact.open("wb") as stream:
        subprocess.run([str(compiler), str(root / "programs/http_backend.js")], stdout=stream, check=True)
    subprocess.run([sys.executable, str(root / "tools/pack_zbd.py"), str(artifact), str(data_block), "1024"], check=True)
    return vm_block, data_block


def command_for(root: Path, arch: str, kernel: str, hw: str, driver: str, tcp: str, http: str, router: str, handler: str, vm: Path | None, zbd: Path | None):
    if arch == "riscv64":
        return [
            "qemu-system-riscv64", "-machine", "virt", "-cpu", "sifive-u54", "-smp", "4", "-m", "256M",
            "-nographic", "-monitor", "none", "-serial", "stdio", "-no-reboot",
            "-global", "virtio-mmio.force-legacy=off",
            "-netdev", f"user,id=net0,hostfwd=tcp:127.0.0.1:{HOST_PORT}-:80", "-device", "virtio-net-device,netdev=net0",
            "-device", f"loader,file={hw},addr=0x82000000,force-raw=on",
            "-device", f"loader,file={hw},addr=0x83000000,force-raw=on",
            "-device", f"loader,file={driver},addr=0x84000000,force-raw=on",
            "-device", f"loader,file={tcp},addr=0x86000000,force-raw=on",
            "-device", f"loader,file={http},addr=0x87000000,force-raw=on",
            "-device", f"loader,file={router},addr=0x87800000,force-raw=on",
            "-device", f"loader,file={handler},addr=0x88000000,force-raw=on",
            "-kernel", kernel,
        ]
    if arch == "x86_64":
        command = [
            "qemu-system-x86_64", "-machine", "microvm", "-accel", "kvm", "-cpu", "host", "-smp", "1", "-m", "256M",
            "-nographic", "-monitor", "none", "-serial", "stdio", "-no-reboot",
            "-global", "virtio-mmio.force-legacy=off",
            "-netdev", f"user,id=net0,hostfwd=tcp:127.0.0.1:{HOST_PORT}-:80", "-device", "virtio-net-device,netdev=net0",
            f"-device", f"loader,file={hw},addr=0x02000000,force-raw=on",
            f"-device", f"loader,file={hw},addr=0x03000000,force-raw=on",
            f"-device", f"loader,file={driver},addr=0x04000000,force-raw=on",
            f"-device", f"loader,file={tcp},addr=0x06000000,force-raw=on",
            f"-device", f"loader,file={http},addr=0x07000000,force-raw=on",
            f"-device", f"loader,file={router},addr=0x08000000,force-raw=on",
            f"-device", f"loader,file={handler},addr=0x09000000,force-raw=on",
        ]
        if vm is not None and zbd is not None:
            command.extend(("-device", f"loader,file={vm},addr=0x0a000000,force-raw=on"))
            command.extend(("-device", f"loader,file={zbd},addr=0x0b000000,force-raw=on"))
        command.extend(("-kernel", kernel))
        return command
    command = [
        "qemu-system-aarch64", "-machine", "virt,gic-version=2", "-cpu", "cortex-a53", "-smp", "4", "-m", "256M",
        "-nographic", "-monitor", "none", "-serial", "stdio", "-global", "virtio-mmio.force-legacy=off",
        "-netdev", f"user,id=net0,hostfwd=tcp:127.0.0.1:{HOST_PORT}-:80", "-device", "virtio-net-device,netdev=net0",
        "-device", f"loader,file={hw},addr=0x41000000,force-raw=on",
        "-device", f"loader,file={hw},addr=0x42000000,force-raw=on",
        "-device", f"loader,file={driver},addr=0x43000000,force-raw=on",
        "-device", f"loader,file={tcp},addr=0x45000000,force-raw=on",
        "-device", f"loader,file={http},addr=0x46000000,force-raw=on",
        "-device", f"loader,file={router},addr=0x47000000,force-raw=on",
        "-device", f"loader,file={handler},addr=0x48000000,force-raw=on",
    ]
    if vm is not None and zbd is not None:
        command.extend(("-device", f"loader,file={vm},addr=0x4c000000,force-raw=on"))
        command.extend(("-device", f"loader,file={zbd},addr=0x4d000000,force-raw=on"))
    command.extend(("-kernel", kernel))
    return command


def main():
    serve = "--serve" in sys.argv
    large = "--large" in sys.argv
    static = "--static" in sys.argv
    benchmark = "--bench" in sys.argv
    persistent = "--persistent" in sys.argv
    request_count = int(next((arg.split("=", 1)[1] for arg in sys.argv[1:] if arg.startswith("--requests=")), "5000"))
    benchmark_concurrency = int(next((arg.split("=", 1)[1] for arg in sys.argv[1:] if arg.startswith("--concurrency=")), "8"))
    arch = next((arg.split("=", 1)[1] for arg in sys.argv[1:] if arg.startswith("--arch=")), "aarch64")
    args = [arg for arg in sys.argv[1:] if arg not in ("--serve", "--large", "--static", "--bench", "--persistent") and not arg.startswith(("--arch=", "--requests=", "--concurrency="))]
    if len(args) != 7:
        raise SystemExit("usage: qemu_http_test.py [--serve] KERNEL HW_BLOCK DRIVER_BLOCK TCP_STACK HTTP_SERVER ROUTER ZRUN_HANDLER")
    kernel, hw, driver, tcp, http, router, handler = args
    root = Path(__file__).resolve().parents[1]
    if arch not in ("aarch64", "x86_64", "riscv64"):
        raise SystemExit(f"unsupported architecture: {arch}")
    vm, zbd = (None, None) if large or static else build_backend(root)
    command = command_for(root, arch, kernel, hw, driver, tcp, http, router, handler, vm, zbd)
    if serve:
        raise SystemExit(subprocess.run(command).returncode)

    process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1)
    lines = queue.Queue()
    log = []

    def read_output():
        for line in process.stdout:
            log.append(line)
            lines.put(line)

    output_thread = threading.Thread(target=read_output, daemon=True)
    output_thread.start()
    try:
        deadline = time.monotonic() + 25
        ready = False
        while time.monotonic() < deadline:
            try:
                line = lines.get(timeout=0.25)
            except queue.Empty:
                if process.poll() is not None:
                    break
                continue
            if "HTTP READY port=80" in line:
                ready = True
                break
            if "VIRTIO NET INIT FAIL" in line or "TCP STACK BLOCK FAIL" in line or "ZRUN HTTP HANDLER BLOCK FAIL" in line:
                break
        if not ready:
            raise RuntimeError("guest did not bring up HTTP server")

        def exchange(client, seed=0, fragmented=False, slow=False, keep_alive=False):
            client.settimeout(30)
            if slow:
                client.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 16384)
            request = BENCH_REQUEST if keep_alive else REQUEST
            if large:
                request = request.replace(b"Host: microcore", f"Host: microcore\r\nX-Probe-Seed: {seed}".encode())
            if fragmented:
                client.sendall(request[:7])
                time.sleep(0.05)
                client.sendall(request[7:])
            else:
                client.sendall(request)
            if slow:
                time.sleep(0.25)
            response = bytearray()
            if keep_alive:
                while b"\r\n\r\n" not in response:
                    try:
                        part = client.recv(65536)
                    except TimeoutError as error:
                        raise RuntimeError(f"response timeout: seed={seed}, received={len(response)}, slow={slow}") from error
                    if not part:
                        raise RuntimeError("persistent HTTP connection closed before response headers")
                    response.extend(part)
                raw_head, body = bytes(response).split(b"\r\n\r\n", 1)
                length = next(int(line.split(b":", 1)[1]) for line in raw_head.split(b"\r\n") if line.lower().startswith(b"content-length:"))
                while len(body) < length:
                    part = client.recv(65536)
                    if not part:
                        raise RuntimeError("persistent HTTP connection closed before response body completed")
                    body += part
                response = bytearray(raw_head + b"\r\n\r\n" + body[:length])
            else:
                while True:
                    try:
                        part = client.recv(65536)
                    except TimeoutError as error:
                        raise RuntimeError(f"response timeout: seed={seed}, received={len(response)}, slow={slow}") from error
                    if not part:
                        break
                    response.extend(part)
                raw_head, body = bytes(response).split(b"\r\n\r\n", 1)
            head = raw_head
            if not head.startswith(b"HTTP/1.1 200 OK\r\n"):
                raise RuntimeError(f"HTTP status mismatch: {head!r}")
            length = next(int(line.split(b":", 1)[1]) for line in head.split(b"\r\n") if line.lower().startswith(b"content-length:"))
            expected = bytes((i % 251) ^ seed for i in range(1024 * 1024)) if large else (b"OK\n" if static else EXPECTED_BODY)
            if length != len(body) or body != expected:
                raise RuntimeError(f"body mismatch: seed={seed}, received={len(body)}, declared={length}")
            return len(response)

        responses = []
        benchmark_rps = None
        if benchmark:
            if request_count < 1:
                raise RuntimeError("benchmark request count must be positive")
            if benchmark_concurrency < 1 or benchmark_concurrency > 8:
                raise RuntimeError("benchmark concurrency must be between 1 and 8")

            def run_batch(count):
                if benchmark and persistent:
                    with socket.create_connection(("127.0.0.1", HOST_PORT), timeout=5) as client:
                        for index in range(count):
                            try:
                                exchange(client, keep_alive=True)
                            except Exception as error:
                                raise RuntimeError(f"keep-alive request {index + 1}/{count} failed: {error}") from error
                else:
                    for _ in range(count):
                        with socket.create_connection(("127.0.0.1", HOST_PORT), timeout=5) as client:
                            exchange(client)
                return count

            concurrency = benchmark_concurrency
            counts = [request_count // concurrency] * concurrency
            for i in range(request_count % concurrency):
                counts[i] += 1
            started = time.perf_counter()
            with concurrent.futures.ThreadPoolExecutor(max_workers=concurrency) as pool:
                for result in pool.map(run_batch, counts):
                    responses.append(result)
            elapsed = time.perf_counter() - started
            benchmark_rps = request_count / elapsed
            print(f"[http-bench] requests={request_count} concurrency={concurrency} persistent_connections={str(persistent).lower()} seconds={elapsed:.3f} requests_per_second={benchmark_rps:.1f}")
            time.sleep(0.1)
        elif not large:
            for _ in range(32):
                with socket.create_connection(("127.0.0.1", HOST_PORT), timeout=5) as client:
                    responses.append(exchange(client))
            with socket.create_connection(("127.0.0.1", HOST_PORT), timeout=5) as client:
                responses.append(exchange(client, fragmented=True))

        # Establish all eight connections before sending any request. One idle
        # connection must not prevent the other seven from completing.
        clients = [socket.create_connection(("127.0.0.1", HOST_PORT), timeout=5) for _ in range(8)]
        try:
            with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
                futures = [pool.submit(exchange, client, seed=i + 1, slow=(i == 1)) for i, client in enumerate(clients[1:], 1)]
                for future in futures[1:]:
                    responses.append(future.result(timeout=45))
                responses.append(exchange(clients[0], seed=1))
                responses.append(futures[0].result(timeout=45))
        finally:
            for client in clients:
                client.close()

        clients = [socket.create_connection(("127.0.0.1", HOST_PORT), timeout=5) for _ in range(8)]
        try:
            with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
                futures = [pool.submit(exchange, client, seed=31 + i) for i, client in enumerate(clients)]
                for future in futures:
                    responses.append(future.result(timeout=45))
        finally:
            for client in clients:
                client.close()

        # Force RST before a complete request, then during a response. Repeat
        # enough times to catch receive-buffer or connection-slot leaks.
        for iteration in range(12):
            with socket.create_connection(("127.0.0.1", HOST_PORT), timeout=5) as client:
                client.settimeout(30)
                if iteration % 2:
                    client.sendall(REQUEST)
                    remaining = 8192 if large else 1
                    while remaining > 0:
                        part = client.recv(remaining)
                        if not part:
                            raise RuntimeError("response ended before interruption")
                        remaining -= len(part)
                else:
                    client.sendall(b"GET /")
                    time.sleep(0.01)
                client.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
            time.sleep(0.05)
        with socket.create_connection(("127.0.0.1", HOST_PORT), timeout=5) as client:
            responses.append(exchange(client, seed=99))

        deadline = time.monotonic() + 5
        while time.monotonic() < deadline and process.poll() is None:
            if any("ZRUN HTTP PASS" in line for line in log):
                break
            try:
                lines.get(timeout=0.25)
            except queue.Empty:
                pass
        output = "".join(log)
        if "ZRUN HTTP PASS" not in output:
            raise RuntimeError("guest did not report successful zRun-backed HTTP responses")
        if "MESSAGE ROUTER PASS zero-copy=1" not in output:
            raise RuntimeError("guest did not verify zero-copy message routing")
        process.terminate()
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
        print(output, end="")
        workload = "1 MiB block" if large else ("small static" if static else "JS-backed")
        print(f"[qemu-http-test] {workload} HTTP PASS responses={len(responses)} concurrent_clients=8 aborts=12")
    except Exception as error:
        if process.poll() is None:
            process.terminate()
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
        output_thread.join(timeout=2)
        print("".join(log), end="", file=sys.stderr)
        raise SystemExit(f"qemu-http-test: {error}")


if __name__ == "__main__":
    main()
