import hmac
import json
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
from datetime import datetime
from pathlib import Path

from uranio_server import calendar_events, make_server


class ServerTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.ics = Path(self.tmp.name) / "cal" / "uranio.ics"
        self.server = make_server(self.tmp.name, port=0, host="127.0.0.1", ics=self.ics)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.base = f"http://127.0.0.1:{self.server.server_port}"
        self.code = self.server.RequestHandlerClass.store.code

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.tmp.cleanup()

    def call(self, path, method="GET", body=None, paired=False, headers=None):
        headers = dict(headers or {})
        if paired:
            headers["X-Uranio-Code"] = self.code
        request = urllib.request.Request(self.base + path, data=body, method=method, headers=headers)
        try:
            with urllib.request.urlopen(request, timeout=5) as response:
                return response.status, response.read()
        except urllib.error.HTTPError as error:
            return error.code, error.read()

    def state(self):
        return json.loads(self.call("/api/local/state")[1])

    def test_needs_code(self):
        self.assertEqual(self.call("/api/ping")[0], 401)
        self.assertEqual(self.call("/api/sync", "POST", b"{}")[0], 401)
        self.assertEqual(self.call("/api/upload?kind=fotos&name=a", "PUT", b"x")[0], 401)
        self.assertEqual(self.call("/api/ping", paired=True)[0], 200)

    def test_sync_keeps_missing_lists(self):
        self.call("/api/sync", "POST", json.dumps({"tasks": [{"title": "a"}], "events": [{"title": "e"}]}).encode(), True)
        self.call("/api/sync", "POST", json.dumps({"tasks": []}).encode(), True)
        state = self.state()
        self.assertEqual(state["tasks"], [])
        self.assertEqual(state["events"], [{"title": "e"}])

    def test_upload_never_overwrites_or_escapes(self):
        for body in (b"one", b"two"):
            self.call("/api/upload?kind=archivos&name=..%2F..%2Fnota.txt", "PUT", body, True)
        names = sorted(f["name"] for f in self.state()["archivos"])
        self.assertEqual(names, ["nota (2).txt", "nota.txt"])
        self.assertEqual(self.call("/local/file?kind=archivos&name=..%2F.codigo")[0], 404)
        self.assertEqual(self.call("/local/file?kind=archivos&name=nota.txt")[1], b"one")

    def test_send_to_iphone(self):
        self.assertEqual(self.call("/api/local/send?name=a.txt", "PUT", b"hola")[0], 403)
        self.call("/api/local/send?name=a.txt", "PUT", b"hola", headers={"X-Uranio-Local": "1"})
        self.assertEqual(json.loads(self.call("/api/outbox", paired=True)[1]), [{"name": "a.txt", "size": 4}])
        self.assertEqual(self.call("/api/outbox/file?name=a.txt", paired=True)[1], b"hola")

    def test_foreign_host_cannot_read_dashboard(self):
        self.assertEqual(self.call("/api/local/state", headers={"Host": "evil.example"})[0], 403)

    def test_hello_proves_code_without_receiving_it(self):
        proof = json.loads(self.call("/api/hello?nonce=abc")[1])["proof"]
        self.assertEqual(proof, hmac.new(self.code.encode(), b"uranio:abc", "sha256").hexdigest())

    def test_sync_writes_calendar_for_the_notch(self):
        body = {"exams": [{"date": "2999-01-01", "time": "09:00", "subject": "X"}],
                "schedule": [{"day": d, "start": "23:58", "end": "23:59", "subject": "Mate"} for d in range(1, 8)]}
        self.call("/api/sync", "POST", json.dumps(body).encode(), True)
        self.assertIn("SUMMARY:Mate", self.ics.read_text())

    def test_calendar_skips_classes_on_exam_days_and_bad_data(self):
        now = datetime(2030, 3, 4, 6, 0)  # lunes
        state = {"schedule": [{"day": 1, "start": "7:00", "end": "7:50", "subject": "A"},
                              {"day": 2, "start": "7:00", "end": "7:50", "subject": "B"}],
                 "exams": [{"date": "2030-03-05", "time": "09:00", "subject": "C"}, {"date": "mal"}],
                 "tasks": [{"title": "D", "due": "2030-03-04T12:00:00"}, {"title": "E", "due": "nunca"}]}
        titles = [title for _, _, title in calendar_events(state, now)]
        self.assertEqual(titles, ["A", "Entrega: D", "Examen: C", "A", "B"])  # el martes de examen no hay B; el siguiente sí


if __name__ == "__main__":
    unittest.main()
