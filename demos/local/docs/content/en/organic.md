Organic runs Script Z commands through the embedded zRun runtime. The `content` command reads the collection manifest and invokes native adapters through the shared Connector interface.

## Parsing a Single File

Run from the root of `infrastructure` after building Organic:

```sh
tools/organic/out/organic content ast README.md
```

The `markdown.ast` adapter returns JSON with AST nodes, headings, and YAML frontmatter.

## Importing a Multi-Locale Collection

```sh
cd demos/local/docs
mkdir -p out
../../../tools/organic/out/organic content import collection.json
```

The `blocks.putJson` adapter compresses JSON and writes each Buddy block under its SHA-256 hash. Each locale gets its own `docs/tree-v1` root block while shared AST fragments are automatically deduplicated across trees.
