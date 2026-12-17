import React, { useEffect, useState } from "react";

interface PartRecord {
  mpn: string;
  manufacturer: string;
  category: string;
  description: string;
  pdf_sha256: string;
  pdf_size: number;
}

interface SearchItem {
  key: string;
  value: PartRecord;
}

interface ClusterInfo {
  node: number;
  nodes_online: number;
  total_parts: number;
  mosaic_blocks_by_node?: number[];
}

function formatBytes(n: number): string {
  if (!n) return "—";
  if (n < 1024) return `${n} B`;
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(1)} KB`;
  return `${(n / (1024 * 1024)).toFixed(2)} MB`;
}

export function App() {
  const [query, setQuery] = useState("");
  const [mode, setMode] = useState<"prefix" | "description" | "manufacturer">("prefix");
  const [items, setItems] = useState<SearchItem[]>([]);
  const [total, setTotal] = useState(0);
  const [elapsedMs, setElapsedMs] = useState<number | null>(null);
  const [loading, setLoading] = useState(false);
  const [selected, setSelected] = useState<PartRecord | null>(null);
  const [cluster, setCluster] = useState<ClusterInfo | null>(null);
  const [error, setError] = useState<string | null>(null);

  async function runSearch(q: string, m: string) {
    setLoading(true);
    setError(null);
    const t0 = performance.now();
    try {
      const params = new URLSearchParams({ q, mode: m, limit: "30", offset: "0" });
      const res = await fetch(`/api/search?${params.toString()}`);
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const data = await res.json();
      setItems(data.items || []);
      setTotal(data.total || 0);
      setElapsedMs(Math.round((performance.now() - t0) * 10) / 10);
    } catch (e: any) {
      setError(e?.message || "Search failed");
    } finally {
      setLoading(false);
    }
  }

  useEffect(() => {
    fetch("/api/cluster")
      .then((r) => (r.ok ? r.json() : null))
      .then((d) => d && setCluster(d))
      .catch(() => {});
    runSearch("", "prefix");
  }, []);

  function onSubmit(e: React.FormEvent) {
    e.preventDefault();
    runSearch(query, mode);
  }

  const pdfUrl = selected?.pdf_sha256 ? `/api/datasheet/${selected.pdf_sha256}.pdf` : null;

  return (
    <div className="app">
      <div className="header">
        <div className="title">
          <h1>Solenopsys Datasheets</h1>
          <p>Detonation 3-Node Cluster · BuddyBlocks (LZ4) · Behemoth Index · zRun Service</p>
        </div>
        {cluster && (
          <div className="cluster-badge">
            <span className="dot" />
            <span>
              Node <strong>#{cluster.node}</strong> · {cluster.nodes_online}/3 online
              {cluster.mosaic_blocks_by_node
                ? ` · Mosaic [${cluster.mosaic_blocks_by_node.join(" / ")}]`
                : ""}
            </span>
          </div>
        )}
      </div>

      <form className="search-bar" onSubmit={onSubmit}>
        <input
          type="text"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          placeholder="Search MPN prefix (e.g. STM32, LM358, 25SVPF) or keyword..."
          autoFocus
        />
        <select value={mode} onChange={(e) => setMode(e.target.value as any)}>
          <option value="prefix">MPN Prefix (Behemoth Index)</option>
          <option value="description">Description</option>
          <option value="manufacturer">Manufacturer</option>
        </select>
        <button className="primary" type="submit" disabled={loading}>
          {loading ? "Searching..." : "Search"}
        </button>
      </form>

      <div className="meta-row">
        <span>
          Showing {items.length} of {total} matches
          {elapsedMs !== null ? ` · ${elapsedMs} ms` : ""}
        </span>
        {error && <span style={{ color: "#f87171" }}>{error}</span>}
      </div>

      <div className={`grid ${selected ? "with-preview" : ""}`}>
        <div className="table-wrap">
          <table>
            <thead>
              <tr>
                <th>MPN</th>
                <th>Manufacturer</th>
                <th>Category</th>
                <th>Description</th>
                <th>PDF</th>
              </tr>
            </thead>
            <tbody>
              {items.map(({ key, value }) => (
                <tr
                  key={key}
                  className={`clickable ${selected?.mpn === value.mpn ? "selected" : ""}`}
                  onClick={() => setSelected(value)}
                >
                  <td className="mpn">{value.mpn}</td>
                  <td>{value.manufacturer}</td>
                  <td>
                    <span className="pill">{value.category || "—"}</span>
                  </td>
                  <td>{value.description}</td>
                  <td>{formatBytes(value.pdf_size)}</td>
                </tr>
              ))}
              {items.length === 0 && !loading && (
                <tr>
                  <td colSpan={5} style={{ textAlign: "center", color: "#8b9bb4", padding: 28 }}>
                    No matching datasheets
                  </td>
                </tr>
              )}
            </tbody>
          </table>
        </div>

        {selected && pdfUrl && (
          <div className="preview">
            <div className="preview-head">
              <div>
                <strong className="mpn">{selected.mpn}</strong>{" "}
                <span style={{ color: "#8b9bb4", fontSize: 12 }}>
                  ({formatBytes(selected.pdf_size)}, LZ4 → BuddyBlocks)
                </span>
              </div>
              <div style={{ display: "flex", gap: 6 }}>
                <a href={pdfUrl} target="_blank" rel="noreferrer">
                  Open PDF
                </a>
                <button type="button" onClick={() => setSelected(null)}>
                  Close
                </button>
              </div>
            </div>
            <iframe title={selected.mpn} src={pdfUrl} />
          </div>
        )}
      </div>
    </div>
  );
}
