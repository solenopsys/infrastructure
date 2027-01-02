Organic builds documentation bottom-up: leaf AST fragments first, then document manifests, and finally one `docs/tree-v1` root block per locale.

## Multi-Locale Documentation Roots

`root.json` stores the default `root` hash along with `roots[locale]` pointers for every published language. Each locale tree defines ordered sections, nested `children`, and `document` block hashes.

## Document Block

The `parts` array lists AST fragment hashes in reading order. Reusing the same fragment in another document or language preserves its exact SHA-256 address.

## AST Fragment

The native Markdown parser converts Markdown into compact JSON nodes. Element 0 is the tag name, element 1 holds attributes, and the remaining elements hold text or child nodes.

```json
{"nodes":[["p",{},"This is a ",["strong",{},"block"],"."]]}
```

## Integrity Verification

Every Buddy block is padded to a power-of-two size (4 KiB to 1 MiB). Before decoding, the browser verifies the SHA-256 digest of the entire block and caches verified blocks in Memory and browser Cache API.
