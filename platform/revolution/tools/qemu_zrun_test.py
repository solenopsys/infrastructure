#!/usr/bin/env python3
"""Compile the HTTP backend and benchmark repeated zRun execution in QEMU."""

import subprocess
import sys
from pathlib import Path


VM_ADDRESS = "0x45000000"
VM_SECOND_ADDRESS = "0x47000000"
DATA_ADDRESS = "0x46000000"


def main() -> None:
    if len(sys.argv) != 4:
        raise SystemExit("usage: qemu_zrun_test.py MICROCORE_KERNEL HW_BLOCK RELOCATION_BLOCK")

    microcore_root = Path(__file__).resolve().parents[1]
    repo_root = microcore_root.parent.parent
    zrun_root = repo_root / "libs/zRun"
    compiler = zrun_root / "zig-out/bin/zrun-compile"
    vm_block = zrun_root / "zig-out/blocks/zrun-vm.mcb"
    source = microcore_root / "programs/http_backend.js"
    packer = microcore_root / "tools/pack_zbd.py"
    kernel = Path(sys.argv[1]).resolve()
    hw_block = Path(sys.argv[2]).resolve()
    relocation_block = Path(sys.argv[3]).resolve()

    if not compiler.is_file() or not vm_block.is_file():
        subprocess.run(["zig", "build", "microcore-vm", "-Doptimize=small"], cwd=zrun_root, check=True)
        subprocess.run(["zig", "build", "-Doptimize=small"], cwd=zrun_root, check=True)

    for required in (compiler, vm_block, source, kernel, hw_block, relocation_block):
        if not required.is_file():
            raise SystemExit(f"qemu-zrun-test: required file is missing: {required}")
    relocation_header = relocation_block.read_bytes()
    if (len(relocation_header) < 48 or
            relocation_header[4:6] != b"\x02\x00" or
            int.from_bytes(relocation_header[6:8], "little") != 4096 or
            int.from_bytes(relocation_header[36:40], "little") == 0):
        raise SystemExit("qemu-zrun-test: relocation probe is not an MCB version 2 block")

    output_dir = microcore_root / "zig-out/blocks"
    output_dir.mkdir(parents=True, exist_ok=True)
    artifact = output_dir / "zrun-test-http-backend.zbc"
    data_block = output_dir / "zrun-test-http-backend.zbd"
    with artifact.open("wb") as output:
        subprocess.run([str(compiler), str(source)], check=True, stdout=output)
    subprocess.run([sys.executable, str(packer), str(artifact), str(data_block)], check=True)

    command = [
        "qemu-system-aarch64",
        "-machine", "virt,gic-version=2",
        "-cpu", "cortex-a53",
        "-smp", "4",
        "-m", "256M",
        "-nographic",
        "-monitor", "none",
        "-serial", "stdio",
        "-device", f"loader,file={hw_block},addr=0x41000000,force-raw=on",
        "-device", f"loader,file={hw_block},addr=0x42000000,force-raw=on",
        "-device", f"loader,file={vm_block},addr={VM_ADDRESS},force-raw=on",
        "-device", f"loader,file={vm_block},addr={VM_SECOND_ADDRESS},force-raw=on",
        "-device", f"loader,file={relocation_block},addr=0x44000000,force-raw=on",
        "-device", f"loader,file={data_block},addr={DATA_ADDRESS},force-raw=on",
        "-kernel", str(kernel),
    ]
    try:
        result = subprocess.run(command, capture_output=True, text=True, timeout=30)
    except subprocess.TimeoutExpired as error:
        if error.stdout:
            sys.stderr.write(error.stdout.decode() if isinstance(error.stdout, bytes) else error.stdout)
        if error.stderr:
            sys.stderr.write(error.stderr.decode() if isinstance(error.stderr, bytes) else error.stderr)
        raise SystemExit("qemu-zrun-test: QEMU timed out")
    if (result.returncode != 0 or
            "[microcore] ZRUN BYTECODE PASS" not in result.stdout or
            "[microcore] ZRUN VM RUNS=10000 PER_SEC=" not in result.stdout or
            "[microcore] ZRUN RELOCATION PASS" not in result.stdout or
            "[microcore] MCB2 RELOCATION PASS" not in result.stdout):
        sys.stderr.write(result.stdout)
        sys.stderr.write(result.stderr)
        raise SystemExit(f"qemu-zrun-test: QEMU failed with status {result.returncode}")
    sys.stdout.write(result.stdout)
    sys.stdout.write(f"[qemu-zrun-test] bytecode artifact: {artifact} ({artifact.stat().st_size} bytes)\n")
    sys.stdout.write(f"[qemu-zrun-test] data block: {data_block} ({data_block.stat().st_size} bytes)\n")
    sys.stdout.write("[qemu-zrun-test] http_backend.js bytecode execution and 10000-run benchmark PASS\n")
    sys.stdout.write("[qemu-zrun-test] MCB v2 relocation at arbitrary address PASS\n")


if __name__ == "__main__":
    main()
