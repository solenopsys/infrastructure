// Detonation zRun service for Datasheet Search & BuddyBlocks Catalog.
// Compiled to ZRUNBC01 bytecode via transplit + zrun-compile; zero OS code.

interface HostInput {
  phase: string;
  method?: string;
  args?: any[];
  state?: any;
  result?: any;
}

declare function __host(payload: string): string;
declare function print(payload: string): void;

function emit(obj: any): void {
  print(JSON.stringify(obj));
}

function normKey(raw: string): string {
  return String(raw || "").trim().toUpperCase();
}

function handle(): void {
  const input: HostInput = JSON.parse(__host(""));

  if (input.phase === "result") {
    emit({ reply: input.result });
    return;
  }

  const method = input.method || "";
  const args = input.args || [];

  if (method === "put") {
    const rec = args[0];
    if (!rec || !rec.mpn) {
      emit({ error: "invalid_record" });
      return;
    }
    const key = normKey(rec.mpn);
    emit({
      query: {
        entity: "parts",
        op: "insert",
        key: key,
        operationId: "put:" + key,
        value: {
          mpn: rec.mpn,
          manufacturer: rec.manufacturer || "",
          category: rec.category || "",
          description: rec.description || "",
          pdf_sha256: rec.pdf_sha256 || "",
          pdf_size: rec.pdf_size || 0,
        },
      },
      state: { method: "put" },
    });
    return;
  }

  if (method === "putManifest") {
    const sha = String(args[0] || "").trim().toLowerCase();
    const manifest = args[1];
    if (!sha || !manifest || manifest.schema !== "datasheet/v1" || !manifest.meta || manifest.meta.length !== 64) {
      emit({ error: "invalid_manifest" });
      return;
    }
    emit({
      query: {
        entity: "datasheet_meta",
        op: "insert",
        key: sha,
        operationId: "meta1:" + sha,
        value: { schema: manifest.schema, meta: manifest.meta },
      },
      state: { method: "putManifest" },
    });
    return;
  }

  if (method === "get") {
    const key = normKey(args[0]);
    if (!key) {
      emit({ error: "missing_key" });
      return;
    }
    emit({
      query: { entity: "parts", op: "get", key: key },
      state: { method: "get" },
    });
    return;
  }

  if (method === "manifest") {
    const sha = String(args[0] || "").trim().toLowerCase();
    if (!sha) {
      emit({ error: "missing_sha" });
      return;
    }
    emit({
      query: { entity: "datasheet_meta", op: "get", key: sha },
      state: { method: "manifest" },
    });
    return;
  }

  if (method === "search") {
    const q = String(args[0] || "").trim();
    const limit = Number(args[1] || 25);
    const offset = Number(args[2] || 0);
    const mode = String(args[3] || "prefix");

    if (mode === "description" && q.length > 0) {
      emit({
        query: {
          entity: "parts",
          op: "scan",
          filter: { field: "description", contains: q },
          offset: offset,
          limit: limit,
        },
        state: { method: "search" },
      });
      return;
    }

    if (mode === "manufacturer" && q.length > 0) {
      emit({
        query: {
          entity: "parts",
          op: "scan",
          filter: { field: "manufacturer", contains: q },
          offset: offset,
          limit: limit,
        },
        state: { method: "search" },
      });
      return;
    }

    emit({
      query: {
        entity: "parts",
        op: "scan",
        prefix: normKey(q),
        offset: offset,
        limit: limit,
      },
      state: { method: "search" },
    });
    return;
  }

  emit({ error: "unknown_method" });
}

handle();
