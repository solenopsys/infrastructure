#!/usr/bin/env python3
"""Local HTTP gateway for a CODE index and Mosaic block graph."""
import argparse
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import re
import sys
from urllib.parse import parse_qs, urlparse

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / 'demos/datasheets/tools'))
from blocks import get, rpc

HASH = re.compile(r'^sha256:[0-9a-f]{64}$')

def read_block(profile, ref):
    if not HASH.fullmatch(ref): raise ValueError('invalid block address')
    return next(get(profile, [ref[7:]]))

def read_object(profile, ref, expected):
    obj = json.loads(read_block(profile, ref).rstrip(b'\0'))
    if obj.get('type') != expected or obj.get('v') != 1: raise ValueError('unexpected block type')
    return obj

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--profile', required=True, type=Path)
    parser.add_argument('--port', type=int, default=8082)
    args = parser.parse_args()
    profile = json.loads(args.profile.read_text())
    dist = ROOT / 'demos/code/web/dist'
    class Handler(BaseHTTPRequestHandler):
        def send(self, body, mime='application/json; charset=utf-8', status=200):
            if not isinstance(body, bytes): body = json.dumps(body, ensure_ascii=False).encode()
            self.send_response(status); self.send_header('Content-Type', mime); self.send_header('Content-Length', str(len(body))); self.end_headers(); self.wfile.write(body)
        def do_GET(self):
            url = urlparse(self.path); q = parse_qs(url.query)
            try:
                if url.path == '/api/commits':
                    repo = q.get('repo', ['demo'])[0]; limit = min(100, max(1, int(q.get('limit', ['30'])[0]))); offset = max(0, int(q.get('offset', ['0'])[0]))
                    rows, total = rpc(profile, [('code', 'commits', [repo, limit, offset]), ('code', 'count', [repo, limit, offset])])
                    self.send({'items': rows, 'total': total}); return
                if url.path == '/api/tree':
                    self.send(read_object(profile, q.get('hash', [''])[0], 'tree')); return
                if url.path == '/api/file':
                    file = read_object(profile, q.get('hash', [''])[0], 'file')
                    if file['size'] > 4 * 1024 * 1024: raise ValueError('file exceeds preview limit')
                    chunks = []
                    for chunk in file['chunks']:
                        block = read_block(profile, chunk['hash']); length = chunk['bytes']
                        if length < 0 or length > len(block) or any(block[length:]): raise ValueError('invalid chunk')
                        chunks.append(block[:length])
                    raw = b''.join(chunks)
                    if len(raw) != file['size'] or 'sha256:' + hashlib.sha256(raw).hexdigest() != file['digest']: raise ValueError('file digest mismatch')
                    self.send({'content': raw.decode('utf-8', errors='replace'), 'size': len(raw)}); return
                asset = {
                    '/': ('index.html', 'text/html; charset=utf-8'),
                    '/index.html': ('index.html', 'text/html; charset=utf-8'),
                    '/main.js': ('main.js', 'application/javascript; charset=utf-8'),
                    '/styles.css': ('styles.css', 'text/css; charset=utf-8'),
                    '/converged-core.wasm': ('converged-core.wasm', 'application/wasm'),
                    '/web-tree-sitter.wasm': ('web-tree-sitter.wasm', 'application/wasm'),
                }.get(url.path)
                if asset:
                    self.send((dist / asset[0]).read_bytes(), asset[1]); return
                if url.path.startswith('/grammars/'):
                    name = url.path[len('/grammars/'):]
                    if re.fullmatch(r'(nz|sz|xz|cz)\.(wasm|scm)', name):
                        mime = 'application/wasm' if name.endswith('.wasm') else 'text/plain; charset=utf-8'
                        self.send((dist / 'grammars' / name).read_bytes(), mime); return
                self.send({'error':'not_found'}, status=404)
            except (ValueError, KeyError) as exc: self.send({'error':str(exc)}, status=400)
            except Exception as exc: self.send({'error':str(exc)}, status=500)
    print(f'Code UI: http://127.0.0.1:{args.port}', flush=True)
    ThreadingHTTPServer(('127.0.0.1', args.port), Handler).serve_forever()
if __name__ == '__main__': main()
