import React, { useEffect, useMemo, useState, useSyncExternalStore } from "react";
import { createInfinity } from "../../../../platform/converged/core/src/infinity";
import { createInfinityView } from "../../../../platform/converged/core/src/react";
import { createRegistry, defineSurface } from "../../../../platform/converged/core/src/surface";

const InfinityView = createInfinityView(React);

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
  const table = useMemo(() => createInfinity<SearchItem>({
    id: "datasheets.parts", key: row => row.key, pageSize: 30,
    columns: [
      { id: "mpn", title: "MPN", value: row => row.value.mpn },
      { id: "manufacturer", title: "Manufacturer", value: row => row.value.manufacturer },
      { id: "category", title: "Category", value: row => row.value.category || "—" },
      { id: "description", title: "Description", value: row => row.value.description },
      { id: "pdf", title: "PDF", value: row => formatBytes(row.value.pdf_size) },
    ],
    async load({offset, limit, filters}) {
      const params = new URLSearchParams({q: filters.q || "", mode: filters.mode || "prefix", limit: String(limit), offset: String(offset)});
      const res = await fetch(`/api/search?${params}`);
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const data = await res.json();
      return {items: data.items || [], total: data.total || 0};
    },
  }), []);
  const surface = useMemo(() => {
    const definition = defineSurface({id: "datasheets", title: "Datasheets", components: {InfinityView}, projections: {parts: table}});
    const registry = createRegistry();
    registry.register(definition);
    return registry.get(definition.id) as typeof definition;
  }, [table]);
  const {items, total, loading, error} = useSyncExternalStore(table.state.subscribe, table.state.get, table.state.get);
  const [selected, setSelected] = useState<PartRecord | null>(null);
  const [cluster, setCluster] = useState<ClusterInfo | null>(null);

  useEffect(() => {
    fetch("/api/cluster")
      .then((r) => (r.ok ? r.json() : null))
      .then((d) => d && setCluster(d))
      .catch(() => {});
    void table.refresh();
    return () => table.dispose();
  }, []);

  function onSubmit(e: React.FormEvent) {
    e.preventDefault();
    void table.setFilters({ q: query, mode });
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

      <form className="search-bar rounded" onSubmit={onSubmit}>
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

        </span>
        {error && <span style={{ color: "#f87171" }}>{error}</span>}
      </div>

      <div className={`grid ${selected ? "with-preview" : ""}`}>
        <surface.components.InfinityView controller={surface.projections.parts} selectedKey={items.find(row => row.value === selected)?.key} onSelect={row => setSelected(row.value)} />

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
