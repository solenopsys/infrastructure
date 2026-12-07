# HTTP/1.1 echo baseline

This small plaintext server is a benchmark harness for the project's Linux
event loop. It uses `libxev`'s epoll backend, keeps HTTP/1.1 connections alive,
echoes a POST body, and echoes the request target for bodyless requests. Request
bodies up to 64 KiB are supported.

Build and run from the repository root:

```sh
zig build bench-echo -Doptimize=ReleaseFast
./zig-out/bin/http1-echo-bench
```

It listens on `127.0.0.1:8088`. `tcp-close.lua` sends a 15-byte POST body and
requests `Connection: close`, so every completed request uses a fresh TCP
connection:

```sh
wrk -t4 -c10 -d10s --latency -s bench/tcp-close.lua http://127.0.0.1:8088/
```

Fresh-TCP loopback result (2026-10-10): Zig 0.17.0, ReleaseFast, C-based
`wrk` 4.2.0, 4 load threads, 10 open-at-a-time connections, 10 seconds, 15-byte
POST body. The echo server honors `Connection: close` and closes each socket:

- 24,602 completed request/response cycles in 10.06 seconds
- 2,446 requests/second
- 206 μs median latency; 5.36 ms at p99; 7.14 ms maximum

Each cycle opened and closed TCP. This is a loopback result, where connection
churn and the local ephemeral-port range affect the measured rate; it is not a
remote-network ingress result.

This measures a minimal echo path and loopback networking on one local machine;
it is not an ingress, TLS, io_uring, or cross-machine throughput result.
