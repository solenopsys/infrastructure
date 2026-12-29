const tokenInput = document.getElementById("token-input");
const authBadge = document.getElementById("auth-badge");
const authOut = document.getElementById("auth-out");
const clusterOut = document.getElementById("cluster-out");
const hashInput = document.getElementById("hash-input");
const blockOut = document.getElementById("block-out");

let activeToken = "";

document.getElementById("auth-btn").addEventListener("click", async () => {
  const token = tokenInput.value.trim();
  const res = await fetch(`api/ping?token=${encodeURIComponent(token)}`);
  const data = await res.json();
  authOut.textContent = JSON.stringify(data, null, 2);
  if (data.ok && data.authorized) {
    activeToken = token;
    authBadge.textContent = "Authorized";
    authBadge.classList.add("ok");
  } else {
    activeToken = "";
    authBadge.textContent = "Denied";
    authBadge.classList.remove("ok");
  }
});

document.getElementById("refresh-btn").addEventListener("click", async () => {
  const res = await fetch("api/cluster");
  const data = await res.json();
  clusterOut.textContent = JSON.stringify({ token_active: Boolean(activeToken), cluster: data }, null, 2);
});

document.getElementById("block-btn").addEventListener("click", async () => {
  const hash = hashInput.value.trim().toLowerCase();
  if (!/^[0-9a-f]{64}$/.test(hash)) {
    blockOut.textContent = "Invalid 64-hex SHA-256 hash";
    return;
  }
  const res = await fetch(`/blocks/${hash}`);
  if (!res.ok) {
    blockOut.textContent = `Block fetch failed: HTTP ${res.status}`;
    return;
  }
  const buf = await res.arrayBuffer();
  const digestBuf = await crypto.subtle.digest("SHA-256", buf);
  const actual = Array.from(new Uint8Array(digestBuf)).map((b) => b.toString(16).padStart(2, "0")).join("");
  const preview = new TextDecoder().decode(new Uint8Array(buf).slice(0, 512)).replace(/\0+$/g, "");
  blockOut.textContent = JSON.stringify({
    requested: hash,
    verified_sha256: actual === hash,
    bytes: buf.byteLength,
    cache: res.headers.get("X-Gate-Cache"),
    source_cluster: res.headers.get("X-Source-Cluster"),
    preview,
  }, null, 2);
});
