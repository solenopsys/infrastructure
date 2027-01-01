"""Loopback HTTP adapter. All embedding computation and nearest-neighbour search run in Revolution."""

import argparse
import json
import signal
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

from blocks import HERE
from guest import ADD, ARCH, DROP, EMBED, NONE, PING, ROUTE, boot


def language(text):
    # Keep the reporting rules of case/src/router.zig. They don't filter examples.
    for code, words in (
        ("ru", "открой покажи чат переписк удали измени"),
        ("de", "öffne zeige chat unterhaltung lösche bearbeite"),
        ("es", "abre muestra chat conversación elimina edita"),
        ("fr", "ouvre affiche discussion conversation supprime modifie"),
        ("it", "apri mostra conversazione elimina modifica"),
        ("pt", "abra mostre conversa exclua edite"),
    ):
        if any(w in text for w in words.split()):
            return code
    return "en"


def field(obj, name, kind=str):
    if not isinstance(obj, dict) or not isinstance(obj.get(name), kind):
        raise TypeError(f"Invalid {name}")
    if kind is str and not obj[name]:
        raise ValueError(f"Empty {name}")
    return obj[name]


class Case:
    def __init__(self, guest):
        self.guest = guest
        self.contexts = {}
        self.next_id = 1

    def create(self, doc):
        key = field(doc, "key")
        if key in self.contexts:
            return 409, {"error": "context key already exists"}
        sections = field(doc, "sections", list)
        entries = []
        commands = 0
        for section in sections:
            name = field(section, "id")
            for command in field(section, "commands", list):
                command_id = field(command, "id")
                commands += 1
                for phrases in field(command, "examples", dict).values():
                    if not isinstance(phrases, list):
                        raise TypeError("Language examples must be arrays")
                    for text in phrases:
                        if not isinstance(text, str) or len(text.encode()) > 4096:
                            raise ValueError("Invalid example")
                        entries.append((name, command_id, text))
        if len(entries) + sum(len(c[1]) for c in self.contexts.values()) > 8192:
            raise ValueError("Maximum 8192 vectors")
        ctx = self.next_id
        self.next_id += 1
        start = time.monotonic()
        try:
            for i, (_, _, phrase) in enumerate(entries):
                self.guest.call(ADD, phrase, ctx, i)
        except ValueError:
            self.guest.call(DROP, context=ctx)
            raise
        self.contexts[key] = (ctx, [(s, c) for s, c, _ in entries], commands)
        return 200, {
            "key": key,
            "sections": len(sections),
            "commands": commands,
            "vectors": len(entries),
            "enc_ms": round((time.monotonic() - start) * 1000, 2),
        }

    def request(self, method, path, doc):
        if method == "GET" and path == "/healthz":
            nodes, _ = self.guest.call(PING)
            return 200, {
                "ok": nodes == 1938,
                "runtime": "Revolution",
                "arch": ARCH,
                "nodes": nodes,
            }
        if method == "GET" and path == "/stats":
            return 200, {
                "contexts": len(self.contexts),
                "vectors": sum(len(c[1]) for c in self.contexts.values()),
                "commands": sum(c[2] for c in self.contexts.values()),
                "th_execute": 0.80,
                "th_unknown": 0.65,
                "margin": 0.0,
            }
        if method == "POST" and path == "/contexts":
            return self.create(doc)
        if method == "POST" and path == "/embed":
            count, vector = self.guest.call(EMBED, field(doc, "text"))
            return 200, {"tokens": count, "vector": vector}
        if method == "POST" and path == "/route":
            key = field(doc, "context")
            if key not in self.contexts:
                return 404, {"error": "context not found"}
            text = field(doc, "text")
            lang = field(doc, "language") if "language" in doc else language(text)
            ctx, entries, _ = self.contexts[key]
            idx, score, execute = self.guest.call(ROUTE, text, ctx)
            section, command = (None, None) if idx == NONE else entries[idx]
            return 200, {
                "decision": "EXECUTE" if execute else "UNKNOWN",
                "reason": "confident_match"
                if execute
                else ("no_examples" if idx == NONE else "nearest_match"),
                "language": lang,
                "section": section,
                "command": command if execute else None,
                "score": round(score, 4),
                "surface_weight": None,
                "surface_log_gap": None,
            }
        return 404, {"error": "not found"}


class Handler(BaseHTTPRequestHandler):
    timeout = 15

    def handle_request(self):
        try:
            doc = None
            if self.command == "POST":
                size = int(self.headers.get("Content-Length", 0))
                if not 0 < size <= 2 * 1024**2:
                    raise ValueError("Expected 1 byte to 2 MiB of JSON")
                doc = json.loads(self.rfile.read(size))
            status, result = self.server.case.request(
                self.command, self.path.split("?")[0], doc
            )
        except (ValueError, TypeError, RecursionError) as e:
            status, result = 400, {"error": str(e)}
        except (RuntimeError, OSError) as e:
            status, result = 503, {"error": str(e)}
        data = json.dumps(result).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    do_GET = do_POST = handle_request


def server(guest, port=0):
    http = HTTPServer(("127.0.0.1", port), Handler)
    http.case = Case(guest)
    return http


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=18000)
    parser.add_argument(
        "--example", action="store_true", help="Load example.json as workshop"
    )
    args = parser.parse_args()
    signal.signal(signal.SIGTERM, signal.default_int_handler)
    try:
        with boot() as guest, server(guest, args.port) as http:
            if args.example:
                http.case.create(json.loads((HERE / "example.json").read_bytes()))
            print(guest.log.decode(), end="")
            print(f"http://127.0.0.1:{http.server_port}", flush=True)
            http.serve_forever()
    except KeyboardInterrupt:
        pass
