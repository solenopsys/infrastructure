# Organic CLI UI

Commands stay in TypeScript/zRun and build JSON view models. They call
`plugin("cli-ui").command("render", { model })`; Organic CLI handles this
built-in capability and renders each model immediately to the terminal, so
progress is visible while the command is still running. It is compiled into the
Organic executable and is not loaded as an Organic `.so` plugin.

Supported models:

```json
{"view":"text","text":"A message"}
{"view":"json","value":{"arbitrary":"JSON"}}
{"view":"summary","title":"Conversion complete","fields":[{"label":"Blocks","value":81}]}
{"view":"list","title":"Images","items":["alpine",{"label":"debian","detail":"12 paths"}]}
{"view":"progress","title":"Downloading","current":42,"total":100,"detail":"42 MiB / 100 MiB"}
{"view":"table","title":"Layers","columns":["Layer","Size"],"rows":[[1,"3 MiB"]]}
```

Component renderers live under `src/components`. Organic CLI includes this
renderer from this library at build time. Command selection, operation flow,
and view-model creation remain in TypeScript/zRun.
