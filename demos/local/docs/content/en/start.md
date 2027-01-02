The local demo uses Organic to import Markdown into content-addressed blocks and serves the SPA statically. You need Bun and the built Z compiler from the infrastructure repository.

## Running Locally

Run these commands from the repository root:

```sh
cd demos/local/docs
bun install
bun start
```

Open [the local site](http://localhost:4173). After the build completes, all generated assets and blocks live inside `dist`.

## Adding a Page

Create a Markdown file such as `content/en/example.md`. Level-2 headings automatically populate the right-hand table of contents.

```md
## Example

My first block-addressed document.
```

Register the page inside the `children` array of the desired locale root in `collection.json`:

```json
{
  "id": "example.md",
  "title": "Example",
  "parts": ["content/en/example.md"]
}
```

## Re-importing Content

```sh
bun run import
```

Refresh the tab or emit a live `docs.root.updated` signal to switch to the newly published root. See [Block Format](format.md) for how multi-part articles and multi-locale trees work.
