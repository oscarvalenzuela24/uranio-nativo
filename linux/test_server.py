import json
import tempfile
import threading
import unittest
import urllib.error
import urllib.request

from uranio_server import make_server


class ServerTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.server = make_server(self.tmp.name, port=0, host="127.0.0.1")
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


if __name__ == "__main__":
    unittest.main()
