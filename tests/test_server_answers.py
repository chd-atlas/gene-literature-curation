"""Tests for bin/server-answers. Run: python3 -m unittest tests/test_server_answers.py. Every server is a local stand-in."""
import http.server
import os
import socket
import subprocess
import sys
import threading
import unittest
from pathlib import Path

TOOL = Path(__file__).resolve().parent.parent / "bin" / "server-answers"
# the tool goes through a proxy the environment names, as curator's own calls do; these servers are on this machine
ENV = {k: v for k, v in os.environ.items() if not k.lower().endswith("_proxy")}


def ask(url, *more):
    return subprocess.run([sys.executable, str(TOOL), url, *more], capture_output=True, text=True, env=ENV)


class Stub:
    """A server that answers every GET with one status and keeps the paths it was asked for."""

    def __init__(self, status):
        paths = self.paths = []

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                paths.append(self.path)
                self.send_response(status)
                self.send_header("Content-Length", "0")
                self.end_headers()

            def log_message(self, *args):
                pass

        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.url = f"http://127.0.0.1:{self.server.server_port}/v1"

    def __enter__(self):
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        return self

    def __exit__(self, *args):
        self.server.shutdown()
        self.server.server_close()


class ServerAnswers(unittest.TestCase):
    def test_a_server_that_answers_prints_nothing(self):
        # 401: a gateway that wants a key; 404 and 501: a server with no model list. Each is a server that is up.
        for status in (200, 401, 404, 501):
            with self.subTest(status), Stub(status) as stub:
                done = ask(stub.url)
                self.assertEqual((done.returncode, done.stdout, done.stderr), (0, "", ""))

    def test_it_asks_for_the_model_list_beneath_the_address(self):
        for end in ("", "/"):
            with self.subTest(end), Stub(200) as stub:
                ask(stub.url + end)
                self.assertEqual(stub.paths, ["/v1/models"])

    def test_a_status_that_means_nothing_serves_yet_is_printed(self):
        # 503: llama-server while it loads its model; 502 and 504: a proxy with nothing behind it
        for status in (502, 503, 504):
            with self.subTest(status), Stub(status) as stub:
                done = ask(stub.url)
                self.assertEqual((done.returncode, done.stdout), (0, f"HTTP {status}\n"))

    def test_nothing_listening_is_printed_without_the_address(self):
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            port = s.getsockname()[1]
        done = ask(f"http://127.0.0.1:{port}/v1")
        self.assertEqual((done.returncode, done.stdout), (0, "ConnectionRefusedError\n"))

    def test_a_server_that_accepts_and_never_replies_is_given_up_on(self):
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            s.listen()
            done = ask(f"http://127.0.0.1:{s.getsockname()[1]}/v1", "0.5")
        self.assertEqual((done.returncode, done.stdout), (0, "TimeoutError\n"))

    def test_an_address_that_is_no_http_address_is_printed_without_it(self):
        for url in ("127.0.0.1:8080/v1", "localhost:8080/v1", "http://127.0.0.1:port/v1", "nonsense"):
            with self.subTest(url):
                done = ask(url)
                self.assertEqual(done.returncode, 0, done.stderr)
                self.assertRegex(done.stdout, r"^[A-Za-z]+\n$")

    def test_no_address_is_a_usage_error(self):
        done = subprocess.run([sys.executable, str(TOOL)], capture_output=True, text=True, env=ENV)
        self.assertEqual(done.returncode, 2)
        self.assertIn("usage: server-answers", done.stderr)


if __name__ == "__main__":
    unittest.main()
