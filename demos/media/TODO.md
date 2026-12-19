# TODO

- [ ] Move the Sans-IO TLS 1.3 client from `wt-host` into `wt-core`. Keep system CA loading in the host adapter.
- [ ] Add outbound TCP connections to Revolution and provide DNS resolution for `api.openai.com`.
- [ ] Connect the LLM worker to WT TLS through `LlmTransport`. Supply trusted CA certificates, time and entropy from Revolution.
- [ ] Verify certificate and hostname checks, connection reuse, timeouts and reconnects on freestanding Revolution.
