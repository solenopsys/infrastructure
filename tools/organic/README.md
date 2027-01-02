# Organic

Organic is a monolithic Zig CLI with zRun embedded in the executable. It reads
the section index, loads the selected `.zbc` into the in-process VM, and passes
the old CLI request shape through `__host("")`:

```sh
organic <section> [command] [JSON arguments]
organic --list
organic <section> <command> --help
organic --verbose <section> <command> [JSON arguments]
```

## Content import and built-in adapters

Build the CLI and its Script Z commands from the infrastructure root.

```sh
lang/Z/z build tools/organic commands
tools/organic/out/organic content ast README.md
cd demos/local/docs
mkdir -p out
../../../tools/organic/out/organic content import collection.json
```

[content.sz](commands/content.sz) assembles an ordered collection, resolves Markdown and pre-parsed fragments, and publishes a new root after writing all blocks. See the [reader demo](../../demos/local/docs/README.md) for the collection schema and block format.

Built-in native modules implement [Connector](src/connector.nz). Import the library in a native adapter, expose named methods with `Conn.stateless` or `Conn.table` for an adapter with state, and register its connector in [plugins.nz](src/plugins.nz). Calls go through the existing registry and return JSON. The library itself has no dependency on Organic.

- [markdown.ast](src/adapters/markdown.nz) maps `{source}` to the parser's JSON tree.
- [blocks.putJson](src/adapters/blocks.nz) takes `{dir, store?, value}`, writes a gzip-compressed block and returns its hash and sizes.

Both adapters are linked into Organic. The command runs in zRun without a separate Markdown executable or shared Markdown plugin.

## Local Dev Stands (`organic dev`)

Organic manages local multi-node Solenopsys stands (`gates`, `evolution`, `expansion`, `users`) directly on Linux KVM without Python or Bun at runtime:

```sh
organic dev up tools/organic/dev.json
organic dev status solenopsys-local
organic dev logs solenopsys-local --group gates --limit 50
organic dev metrics solenopsys-local --json
organic dev workload solenopsys-local
organic dev restart solenopsys-local gates-01
organic dev mcp solenopsys-local            # stdio MCP server (read-only by default; add --writable for mutations)
organic dev down solenopsys-local           # stops VMs, preserves persistent RAW disks, state & logs
organic dev purge solenopsys-local --yes    # explicitly removes a stopped stand
```

Build command bytecode from the separate `next-arh` checkout. The TypeScript examples below use its `libs/zrun/host` SDK:

```sh
bun run libs/organic/scripts/build-commands.ts
```

Build the monolithic executable:

```sh
cd tools/organic
zig build -Doptimize=small
```

To install the `code` command and its native plugin alongside Organic, build
the zRun compiler and run the local command builder from the workspace root:

```sh
(cd libs/zRun && zig build)
(cd tools/organic && zig build)
bun tools/organic/scripts/build-code.ts
tools/organic/zig-out/bin/organic code --help
```

The builder compiles `tools/organic/commands/code.ts`, builds the plugin from
`tools/code`, and adds `bl/code` to the existing command index. Set
`ORGANIC_BUILD_DIR` to install into another Organic build directory, or
`ZRUN_COMPILER` to select a different compiler. The index and plugin directory
must be writable. Commands accept ordinary positional arguments or JSON, e.g.
`organic code commit -m "Initial import"` and `organic code status
'{"workdir":"/path/to/repo"}'`. CODE uses the Ptah block socket by default;
see `../code/README.md` for storage and configuration.

Install the Revolution image command bytecode with:

```sh
bun tools/organic/scripts/build-revolution-image.ts
tools/organic/zig-out/bin/organic revolution-image build
```

`revolution-image build` forwards `zig build boot-disk` to the Revolution
project through Organic's `execute` plugin. The raw boot disk is installed at
`platform/revolution/zig-out/revolution.img`. To build and verify it with two
cold boots in QEMU, run `organic revolution-image verify`. To check the HTTP
server separately, run `organic revolution-image http`; it boots the HTTP stack
in QEMU and requests a page on localhost:18080. Pass an alternate workspace
root as JSON, for example
`organic revolution-image build '{"root":"/path/to/infrastructure"}'`.

Running `organic <section>` prints that section's commands and descriptions;
`organic <section> <command> --help` prints command-specific usage. `organic
list` lists all available sections. Organic looks for `organic.json` and
bytecode beside its executable. Set
`ORGANIC_INDEX` or `ORGANIC_BUILD_DIR` to select a local build. The buddy store
defaults to the selected build directory's `organic.buddy`; set
`ORGANIC_BUDDY_PATH` to place it elsewhere. It does not load a command index
from another project or from `/tmp` by default.
`--commands=dir1,dir2` searches those bytecode directories for `<section>.zbc`,
matching the old CLI's configurable command roots.

The TypeScript command bundler and remote registry helper live in
`libs/organic`; the executable does not launch zRun as a subprocess. Its native
`__host` dispatcher exposes built-in synchronous plugins and dynamically
loaded native plugins. Scripts call them through zRun's `plugin.call` command;
Organic does not invoke plugin features on its own.

```ts
import { plugin } from "../../../libs/zrun/host";

const buddy = plugin("buddy");
const stored = buddy.command<{ hash: string }>("put", { data: block });
const restored = buddy.command<{ data: string }>("get", { hash: stored.hash });

const wt = plugin("wt");
const locator = wt.command("parseLocator", { url: "moqt://relay.example/live" });
```

The command bundler exposes the `scb` stub as `from()`. Load the `scb` shared
plugin (see below); each builder call prints its method name and arguments to
the terminal:

```js
const app = from("alpine:3.20");
app.run("apk add nodejs");
app.copy("./src", "/app");
app.workdir("/app");
app.env("NODE_ENV", "production");
app.cmd(["node", "index.js"]);
```

`buddy` supports `put`, `get`, `delete`, and `flush`. `put` accepts a complete
4 KiB–1 MiB block matching BuddyBlocks's supported power-of-two sizes. The `wt`
plugin exposes WT/MoQ locator parsing (including the selected transport and
derived HTTPS URI) to scripts.

zRun scripts can call services through the built-in `nrpc` plugin. Organic
connects to Fujin over QUIC only when the script makes a call:

```ts
import { plugin } from "../../../libs/zrun/host";

const services = plugin("nrpc");
const result = services.command<{ members: unknown[] }>("call", {
	target: "services",
	service: "catalog",
	method: "listMembers",
	args: [],
	deadlineMs: 5000,
});
print(JSON.stringify(result.members));
```

Generated zRun service clients use the same `{target, service, method, args,
deadlineMs, scope, user, auth}` payload. `args` is sent as the JSON NRPC body,
and the service response body is parsed by `plugin().command()`. Configure the
client with `NRPC_ADDRESS` (default `127.0.0.1`), `NRPC_PORT` (default `4434`),
`NRPC_SERVER_NAME` (`localhost`), `NRPC_CA_FILE` (`ca.crt`), `NRPC_ALPN`
(`solenopsys-rpc/1`), `NRPC_IDENTITY` (`organic`), `NRPC_TARGET` (`services`),
`NRPC_SERVICE` (optional default service), and `NRPC_TIMEOUT_MS` (`5000`). A
call-level `deadlineMs` overrides the configured timeout.

## Native plugins

Before executing a command, Organic loads every `*.so` in
`<build-dir>/plugins`. Add more directories or individual shared libraries
with `ORGANIC_PLUGIN_DIR` (a
comma-separated list of directories) or `--plugins=path1,path2`; a path ending
in `.so` loads one library, and any other path is scanned for `.so` files.
The plugin count is not fixed. Each library must export
`organic_plugin_v1()` and implement the version 1 ABI in
`../../libs/plugin-abi/src/root.zig`; the C header is at
`../../libs/plugin-abi/include/organic_plugin.h`. Plugin names must be unique.

`transplit` and `scb` are built in the separate integration checkout.
From this workspace root, set `INTEGRATION_NATIVE` to that checkout's
`integration/native` directory and run:

```sh
organic_bin="$PWD/tools/organic/zig-out/bin/organic"
(cd "$INTEGRATION_NATIVE/libs/transplit" && zig build -Doptimize=fast)
(cd "$INTEGRATION_NATIVE/libs/scb" && zig build -Doptimize=fast)
ORGANIC_PLUGIN_DIR="$INTEGRATION_NATIVE/libs/scb/zig-out/lib,$INTEGRATION_NATIVE/libs/transplit/zig-out/lib" \
  "$organic_bin" ...
```

From a zRun script, invoke it as a JSON command:

```ts
import { plugin } from "../../../libs/zrun/host";

const transplit = plugin("transplit");
const result = transplit.command<{ code: string }>("transpile", {
  source: "const answer: number = 42;",
  loader: "ts", // ts, tsx, js, or jsx
});
console.log(result.code);
```

The native request has the shape
`{"op":"plugin.call","plugin":"transplit","method":"transpile","payload":{"source":"...","loader":"ts"}}`.
Responses are JSON objects; `transpile` returns `{ "code": "..." }`.
The common ABI passes UTF-8 JSON in and returns a plugin-owned response buffer
with a matching release function, keeping allocation ownership on the plugin
side. zRun's asynchronous host-task protocol is not enabled by this CLI yet.
