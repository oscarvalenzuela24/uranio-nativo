#!/usr/bin/env python3
"""Uranio en la PC: recibe lo que manda el iPhone y sirve el dashboard.

Solo biblioteca estándar. El iPhone se identifica con un código; el dashboard
solo se abre desde esta misma PC.
"""
import argparse
import hmac
import io
import json
import os
import secrets
import socket
import subprocess
import tempfile
import threading
import time
from datetime import date, datetime, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, quote, urlsplit

PORT = 8787
MAX_JSON = 5 * 1024 * 1024
MAX_FILE = 4 * 1024**3
KINDS = ("fotos", "archivos", "para-iphone")
# Solo estos se muestran dentro del navegador; el resto se descarga.
INLINE = {".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".png": "image/png",
          ".gif": "image/gif", ".webp": "image/webp"}
HTML = Path(__file__).with_name("dashboard.html")


def clean_name(name):
    name = Path(name.replace("\\", "/")).name
    name = "".join(c for c in name if c.isprintable()).lstrip(".")
    stem, suffix = os.path.splitext(name)
    return (stem[:120] + suffix[:20]) or "archivo"


class Store:
    def __init__(self, root, ics=None):
        self.root = Path(root)
        self.ics = Path(ics) if ics else None
        for folder in (self.root, *(self.root / k for k in KINDS)):
            folder.mkdir(parents=True, exist_ok=True)
        self.lock = threading.Lock()
        code_file = self.root / ".codigo"
        if not code_file.exists():
            alphabet = "abcdefghjkmnpqrstuvwxyz23456789"
            fd = os.open(code_file, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            with os.fdopen(fd, "w") as f:
                f.write("".join(secrets.choice(alphabet) for _ in range(12)))
        self.code = code_file.read_text().strip()
        self.state_file = self.root / ".estado.json"

    def state(self):
        try:
            return json.loads(self.state_file.read_text())
        except (OSError, ValueError):
            return {}

    def merge(self, data):
        """Cada lista que llega sustituye a la anterior; las ausentes se conservan."""
        with self.lock:
            state = self.state()
            for key in ("tasks", "events", "reminders", "schedule", "exams", "grades", "absences"):
                if isinstance(data.get(key), list):
                    state[key] = [x for x in data[key] if isinstance(x, dict)]
            state["syncedAt"] = int(time.time())
            tmp = self.state_file.with_suffix(".tmp")
            tmp.write_text(json.dumps(state))
            os.chmod(tmp, 0o600)
            os.replace(tmp, self.state_file)
        self.export_calendar()

    def export_calendar(self):
        """Deja el calendario donde lo lee el dynamic notch."""
        if not self.ics:
            return
        with self.lock:
            self.ics.parent.mkdir(parents=True, exist_ok=True)
            tmp = self.ics.with_suffix(".tmp")
            tmp.write_text(calendar_ics(self.state(), datetime.now()), newline="")
            os.chmod(tmp, 0o600)
            os.replace(tmp, self.ics)

    def listing(self, kind):
        files = [p for p in (self.root / kind).iterdir()
                 if p.is_file() and not p.name.startswith(".")]
        files.sort(key=lambda p: p.stat().st_mtime, reverse=True)
        return [{"name": p.name, "size": p.stat().st_size} for p in files]

    def find(self, kind, name):
        if kind not in KINDS or not name or name != Path(name).name or name.startswith("."):
            return None
        path = self.root / kind / name
        return path if path.is_file() else None

    def save(self, kind, name, stream, length):
        folder = self.root / kind
        fd, tmp = tempfile.mkstemp(dir=folder, prefix=".parcial-")
        try:
            with os.fdopen(fd, "wb") as out:
                left = length
                while left:
                    chunk = stream.read(min(left, 1 << 20))
                    if not chunk:
                        raise ConnectionError("subida incompleta")
                    out.write(chunk)
                    left -= len(chunk)
            with self.lock:
                stem, suffix = os.path.splitext(clean_name(name))
                target, n = folder / (stem + suffix), 2
                while target.exists():
                    target, n = folder / f"{stem} ({n}){suffix}", n + 1
                os.replace(tmp, target)
            return target.name
        finally:
            if os.path.exists(tmp):
                os.unlink(tmp)


def local_time(text):
    """Fecha ISO del iPhone -> hora local sin zona."""
    moment = datetime.fromisoformat(text.replace("Z", "+00:00"))
    return moment.astimezone().replace(tzinfo=None) if moment.tzinfo else moment


def calendar_events(state, now):
    """(inicio, fin, título) de los próximos 14 días: clases, exámenes, entregas y calendario."""
    found = []

    def add(make):
        try:  # un dato roto no debe dejar al notch sin los demás
            start, end, title = make()
        except (KeyError, TypeError, ValueError, AttributeError):
            return
        if end > now and start < now + timedelta(days=14):
            found.append((start, end, " ".join(str(title).split())[:80]))

    def at(day, hhmm):
        hour, minute = hhmm.split(":")
        return datetime(day.year, day.month, day.day, int(hour), int(minute))

    exam_days = {x.get("date") for x in state.get("exams", [])}
    for offset in range(14):
        day = now.date() + timedelta(days=offset)
        if day.isoformat() in exam_days:
            continue  # en día de examen no hay horario regular
        for block in state.get("schedule", []):
            if block.get("day") == day.isoweekday() and not block.get("isBreak"):
                add(lambda: (at(day, block["start"]), at(day, block["end"]),
                             " · ".join(filter(None, [block["subject"], block.get("room")]))))

    for exam in state.get("exams", []):
        def one(exam=exam):
            start = at(date.fromisoformat(exam["date"]), exam["time"])
            return start, start + timedelta(hours=1), f"Examen: {exam['subject']}"
        add(one)

    for task in state.get("tasks", []):
        if not task.get("done") and task.get("due"):
            def one(task=task):
                due = local_time(task["due"])
                return due, due + timedelta(minutes=15), f"Entrega: {task['title']}"
            add(one)

    for event in state.get("events", []):
        if not event.get("allDay"):
            add(lambda: (local_time(event["start"]), local_time(event["end"]), event["title"]))
    return sorted(found)


def calendar_ics(state, now):
    stamp = "%Y%m%dT%H%M%S"  # hora local flotante, como la lee el notch
    lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Uranio//ES"]
    for index, (start, end, title) in enumerate(calendar_events(state, now)):
        lines += ["BEGIN:VEVENT", f"UID:uranio-{index}-{start.strftime(stamp)}",
                  f"SUMMARY:{title}", f"DTSTART:{start.strftime(stamp)}",
                  f"DTEND:{end.strftime(stamp)}", "END:VEVENT"]
    return "\r\n".join(lines + ["END:VCALENDAR", ""])


def qr_svg(text):
    try:
        import qrcode
        import qrcode.image.svg
    except ImportError:
        return None
    out = io.BytesIO()
    qrcode.make(text, image_factory=qrcode.image.svg.SvgPathImage, box_size=20, border=2).save(out)
    return out.getvalue()


def lan_address():
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        try:
            s.connect(("10.255.255.255", 1))  # no envía nada: solo elige interfaz
            return s.getsockname()[0]
        except OSError:
            return "127.0.0.1"


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    timeout = 120
    store: Store

    def log_message(self, *args):
        pass

    # ── respuestas ───────────────────────────────────────────────
    def reply(self, status, body, ctype="application/json", headers=()):
        if status >= 400:
            self.close_connection = True
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Cache-Control", "no-store")
        for key, value in headers:
            self.send_header(key, value)
        self.end_headers()
        self.wfile.write(body)

    def json(self, obj, status=200):
        self.reply(status, json.dumps(obj).encode())

    def file(self, path):
        if path is None:
            return self.json({"error": "no existe"}, 404)
        ctype = INLINE.get(path.suffix.lower())
        self.send_response(200)
        self.send_header("Content-Type", ctype or "application/octet-stream")
        self.send_header("Content-Length", str(path.stat().st_size))
        self.send_header("X-Content-Type-Options", "nosniff")
        if not ctype:
            self.send_header("Content-Disposition",
                             f"attachment; filename*=UTF-8''{quote(path.name)}")
        self.end_headers()
        with path.open("rb") as f:
            while chunk := f.read(1 << 20):
                self.wfile.write(chunk)

    # ── permisos ─────────────────────────────────────────────────
    def local(self):
        # La cabecera Host evita que una web ajena llegue aquí con DNS rebinding.
        host = urlsplit("//" + self.headers.get("Host", "")).hostname
        return self.client_address[0] == "127.0.0.1" and host in ("127.0.0.1", "localhost")

    def paired(self):
        sent = self.headers.get("X-Uranio-Code", "").strip().lower()
        return hmac.compare_digest(sent.encode(), self.store.code.encode())

    def length(self, limit):
        try:
            n = int(self.headers.get("Content-Length", ""))
        except ValueError:
            return None
        return n if 0 <= n <= limit else None

    # ── rutas ────────────────────────────────────────────────────
    def do_GET(self):
        url = urlsplit(self.path)
        query = {k: v[0] for k, v in parse_qs(url.query).items()}
        path = url.path
        if path == "/api/hello":
            # Prueba que esta PC conoce el código, sin que nadie tenga que enviarlo.
            proof = hmac.new(self.store.code.encode(), f"uranio:{query.get('nonce', '')}".encode(), "sha256")
            return self.json({"proof": proof.hexdigest()})
        if path in ("/", "/api/local/state", "/local/file", "/local/qr.svg"):
            if not self.local():
                return self.json({"error": "solo desde la PC"}, 403)
            if path == "/":
                csp = ("default-src 'self'; style-src 'unsafe-inline'; "
                       "script-src 'unsafe-inline'")
                return self.reply(200, HTML.read_bytes(), "text/html; charset=utf-8",
                                  [("Content-Security-Policy", csp)])
            if path == "/local/qr.svg":
                svg = qr_svg(f"uranio://pair?host={lan_address()}:{self.server.server_port}&code={self.store.code}")
                if svg is None:
                    return self.json({"error": "falta python3-qrcode"}, 404)
                return self.reply(200, svg, "image/svg+xml")
            if path == "/local/file":
                return self.file(self.store.find(query.get("kind"), query.get("name")))
            return self.json({
                **self.store.state(),
                "fotos": self.store.listing("fotos"),
                "archivos": self.store.listing("archivos"),
                "outbox": self.store.listing("para-iphone"),
                "code": self.store.code,
                "address": f"{lan_address()}:{self.server.server_port}",
            })
        if path in ("/api/ping", "/api/outbox", "/api/outbox/file"):
            if not self.paired():
                return self.json({"error": "código incorrecto"}, 401)
            if path == "/api/ping":
                return self.json({"ok": True})
            if path == "/api/outbox":
                return self.json(self.store.listing("para-iphone"))
            return self.file(self.store.find("para-iphone", query.get("name")))
        self.json({"error": "no existe"}, 404)

    def do_POST(self):
        url = urlsplit(self.path)
        if url.path == "/api/local/open":
            kind = parse_qs(url.query).get("kind", [""])[0]
            if not self.local() or self.headers.get("X-Uranio-Local") != "1" or kind not in KINDS:
                return self.json({"error": "solo desde la PC"}, 403)
            # Solo carpetas: abrir un archivo recibido podría ejecutarlo.
            subprocess.Popen(["xdg-open", str(self.store.root / kind)])
            return self.json({"ok": True})
        if url.path != "/api/sync":
            return self.json({"error": "no existe"}, 404)
        if not self.paired():
            return self.json({"error": "código incorrecto"}, 401)
        length = self.length(MAX_JSON)
        if length is None:
            return self.json({"error": "tamaño no válido"}, 413)
        try:
            data = json.loads(self.rfile.read(length))
            if not isinstance(data, dict):
                raise ValueError
        except ValueError:
            return self.json({"error": "JSON no válido"}, 400)
        self.store.merge(data)
        self.json({"ok": True})

    def do_PUT(self):
        url = urlsplit(self.path)
        query = {k: v[0] for k, v in parse_qs(url.query).items()}
        if url.path == "/api/upload":
            if not self.paired():
                return self.json({"error": "código incorrecto"}, 401)
            kind = query.get("kind")
            if kind not in ("fotos", "archivos"):
                return self.json({"error": "tipo no válido"}, 400)
        elif url.path == "/api/local/send":
            # La cabecera propia impide que otra web suba archivos desde tu navegador.
            if not self.local() or self.headers.get("X-Uranio-Local") != "1":
                return self.json({"error": "solo desde la PC"}, 403)
            kind = "para-iphone"
        else:
            return self.json({"error": "no existe"}, 404)
        length = self.length(MAX_FILE)
        if length is None:
            return self.json({"error": "tamaño no válido"}, 413)
        name = self.store.save(kind, query.get("name", ""), self.rfile, length)
        self.json({"ok": True, "name": name})


def make_server(root, port=PORT, host="0.0.0.0", ics=None):
    handler = type("BoundHandler", (Handler,), {"store": Store(root, ics)})
    return ThreadingHTTPServer((host, port), handler)


def start(root=None, port=PORT):
    """Servidor listo para usarse: la app de escritorio y `main` lo arrancan igual."""
    root = Path(root or os.environ.get("URANIO_DIR", "~/Uranio")).expanduser()
    ics = os.environ.get("URANIO_ICS", "~/.calendars/uranio.ics")
    server = make_server(root, port, ics=Path(ics).expanduser())
    store = server.RequestHandlerClass.store

    def keep_calendar():
        while True:  # la ventana de 14 días avanza aunque el iPhone no vuelva
            store.export_calendar()
            time.sleep(3600)

    threading.Thread(target=keep_calendar, daemon=True).start()
    return server


def main():
    parser = argparse.ArgumentParser(description="Dashboard de Uranio en la PC")
    parser.add_argument("--port", type=int, default=PORT)
    parser.add_argument("--dir")
    args = parser.parse_args()
    server = start(args.dir, args.port)
    store = server.RequestHandlerClass.store
    print(f"Dashboard:  http://127.0.0.1:{args.port}")
    print(f"En el iPhone → PC:  {lan_address()}:{args.port}   código: {store.code}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
