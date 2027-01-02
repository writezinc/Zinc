"""Real local TLS/WSS tests of the optional native runtime. No Discord access."""
import base64
import ctypes
import hashlib
import http.server
import json
import os
from pathlib import Path
import socket
import ssl
import struct
import subprocess
import sys
import threading
import time


def exact(stream, size):
    data = b""
    while len(data) < size:
        chunk = stream.recv(size - len(data))
        if not chunk:
            raise EOFError("socket closed")
        data += chunk
    return data


def send_frame(stream, data, opcode=1, final=True):
    header = bytes([(0x80 if final else 0) | opcode])
    n = len(data)
    if n < 126:
        header += bytes([n])
    elif n <= 65535:
        header += b"\x7e" + struct.pack("!H", n)
    else:
        header += b"\x7f" + struct.pack("!Q", n)
    stream.sendall(header + data)


def read_frame(stream):
    a, b = exact(stream, 2)
    assert b & 128, "client WebSocket frames must be masked"
    n = b & 127
    if n == 126:
        n = struct.unpack("!H", exact(stream, 2))[0]
    if n == 127:
        n = struct.unpack("!Q", exact(stream, 8))[0]
    assert n <= 4096
    mask = exact(stream, 4)
    data = exact(stream, n)
    return a & 15, bytes(c ^ mask[i % 4] for i, c in enumerate(data))


class WSS:
    def __init__(self, context, handler, bad_accept=False, bad_upgrade=False):
        self.server = socket.socket()
        self.server.bind(("127.0.0.1", 0))
        self.server.listen()
        self.server.settimeout(5)
        self.url = f"wss://localhost:{self.server.getsockname()[1]}/?v=10&encoding=json"
        self.errors = []
        self.bad_accept = bad_accept
        self.bad_upgrade = bad_upgrade
        self.thread = threading.Thread(target=self.serve, args=(context, handler), daemon=True)
        self.thread.start()

    def serve(self, context, handler):
        try:
            for current in ([handler] if callable(handler) else handler):
                peer, _ = self.server.accept()
                with context.wrap_socket(peer, server_side=True) as stream:
                    stream.settimeout(5)
                    header = b""
                    while not header.endswith(b"\r\n\r\n"):
                        header += exact(stream, 1)
                        assert len(header) < 16384
                    fields = dict(line.split(b":", 1) for line in header.split(b"\r\n")[1:] if b":" in line)
                    key = next(value.strip() for name, value in fields.items() if name.lower() == b"sec-websocket-key")
                    accept = base64.b64encode(hashlib.sha1(key + b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest())
                    if self.bad_accept:
                        accept = b"not-the-handshake-digest"
                    upgrade = b"Upgrade: websocket\r\nConnection: keep-alive, Upgrade\r\n"
                    if self.bad_upgrade:
                        upgrade = b"Connection: keep-alive\r\n"
                    stream.sendall(b"HTTP/1.1 101 Switching Protocols\r\n" + upgrade + b"Sec-WebSocket-Accept: " + accept + b"\r\n\r\n")
                    current(stream)
        except Exception as exc:
            self.errors.append(exc)
        finally:
            self.server.close()

    def finish(self):
        self.thread.join(6)
        assert not self.thread.is_alive(), "fake WSS server did not stop"
        assert not self.errors, self.errors


def main():
    library, directory = map(Path, sys.argv[1:])
    cert, key = directory / "cert.pem", directory / "key.pem"
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
                    "-keyout", str(key), "-out", str(cert), "-subj", "/CN=localhost",
                    "-addext", "subjectAltName=DNS:localhost"], check=True, capture_output=True)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(cert, key)
    native = ctypes.CDLL(str(library))
    native.zinc_net_call.argtypes = [ctypes.c_char_p] * 5
    native.zinc_net_call.restype = ctypes.c_char_p

    def call(op, *args):
        args = [str(x).encode() if not isinstance(x, bytes) else x for x in args]
        args.extend([b""] * (4 - len(args)))
        raw = native.zinc_net_call(op.encode(), *args)
        return json.loads(raw)

    class HTTP(http.server.BaseHTTPRequestHandler):
        count = 0

        def log_message(self, *args):
            pass

        def handle(self):
            try:
                super().handle()
            except (ssl.SSLError, BrokenPipeError, ConnectionResetError, ConnectionAbortedError):
                pass  # expected peers rejecting the fake certificate

        def do_GET(self):
            type(self).count += 1
            if self.path == '/slow':
                time.sleep(0.4)
            status, body = 200, b'{"ok":true}'
            if self.path == "/rate":
                status, body = 429, b'{"retry_after":0.0015,"global":true}'
            if self.path == "/large":
                body = b"x" * 65537
            if self.path == "/nul":
                body = b"abc\x00def"
            if self.path == "/utf8":
                body = b"\xed\xa0\x80"
            if self.path == "/redirect":
                status = 302
            self.send_response(status)
            if self.path == "/redirect":
                self.send_header("Location", "/secret")
            if self.path == "/rate":
                self.send_header("Retry-After", "0.0015")
                self.send_header("X-RateLimit-Reset-After", "1.25")
                self.send_header("X-RateLimit-Remaining", "0")
                self.send_header("X-RateLimit-Bucket", "fake-bucket")
                self.send_header("X-RateLimit-Global", "true")
                self.send_header("Set-Cookie", "should-not-be-forwarded")
            if self.path == "/bad-rate":
                self.send_header("Retry-After", "1")
                self.send_header("retry-after", "2")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            try:
                self.wfile.write(body)
            except (ssl.SSLError, BrokenPipeError, ConnectionResetError):
                pass

        def do_POST(self):
            assert self.headers.get("Authorization") == "Bot fake.token"
            body = self.rfile.read(int(self.headers["Content-Length"]))
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), HTTP)
    server.socket = context.wrap_socket(server.socket, server_side=True)
    worker = threading.Thread(target=server.serve_forever, daemon=True)
    worker.start()
    origin = f"https://localhost:{server.server_port}"
    old_ca = os.environ.pop("ZINC_NET_CA_FILE", None)
    try:
        assert not call("http", origin, "GET")["ok"], "untrusted certificate accepted"
        os.environ["ZINC_NET_CA_FILE"] = str(cert)
        assert not call("http", f"https://127.0.0.1:{server.server_port}", "GET")["ok"], "hostname mismatch accepted"
        assert call("http", origin, "GET")["status"] == 200
        response = call("http", origin, "POST", "Bot fake.token", '{"content":"Ж😀"}')
        assert response["body"] == '{"content":"Ж😀"}'
        response = call("http", origin + "/rate", "GET")
        assert response["status"] == 429
        assert response["headers"] == {
            "retry-after": "0.0015", "x-ratelimit-reset-after": "1.25",
            "x-ratelimit-remaining": "0", "x-ratelimit-bucket": "fake-bucket",
            "x-ratelimit-global": "true",
        }, response
        count = HTTP.count
        assert call("http", origin + "/redirect", "GET")["status"] == 302
        assert HTTP.count == count + 1, "credential-bearing redirect was followed"
        for path in ("large", "nul", "utf8", "bad-rate"):
            assert not call("http", origin + "/" + path, "GET")["ok"], path
        count = HTTP.count
        for url, method, auth in (("http://localhost", "GET", ""), ("file:///etc/passwd", "GET", ""),
                                  (origin, "GET\r\nX: bad", ""), (origin, "GET", "Bot x\r\nX: bad"),
                                  (origin + "/#fragment", "GET", ""), (origin.replace("https://", "https://user@"), "GET", "")):
            assert not call("http", url, method, auth)["ok"]
        assert HTTP.count == count
        transfer = call("http_start", origin, "GET")
        assert transfer["ok"], transfer
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline:
            response = call("http_poll", transfer["value"])
            if response.get("kind") != "pending":
                break
            time.sleep(0.005)
        assert response.get("status") == 200, response
        assert not call("http_poll", transfer["value"])["ok"], "completed transfer handle was reused"
        transfer = call("http_start", origin, "GET")
        assert transfer["ok"] and call("http_cancel", transfer["value"])["ok"]
        assert not call("http_cancel", transfer["value"])["ok"]
        for invalid in ('0', '15001', '-1', 'NaN'):
            assert not call('http_start_timed:' + invalid, origin, 'GET')['ok']
        started = time.monotonic()
        transfer = call('http_start_timed:100', origin + '/slow', 'GET')
        assert transfer['ok']
        while True:
            response = call('http_poll', transfer['value'])
            if response.get('kind') != 'pending':
                break
            assert time.monotonic() - started < 2, 'HTTP budget was not enforced'
            time.sleep(0.005)
        assert not response['ok'] and time.monotonic() - started < 1, response
        assert call('http', origin, 'GET')['status'] == 200, 'timed request changed global defaults'
        transfers = [call("http_start", origin, "GET") for _ in range(4)]
        assert all(item["ok"] for item in transfers)
        assert not call("http_start", origin, "GET")["ok"], "HTTP concurrency cap was bypassed"
        for item in transfers:
            assert call("http_cancel", item["value"])["ok"]
        assert call("capabilities")["wss"], "libcurl must actually support WSS"
        print("Native HTTPS: verified TLS/hostname, auth/body, rate headers, redirect rejection, response caps and injection guards passed", flush=True)

        continue_frame = threading.Event()
        assert not call("ws_open", origin.replace("https://", "wss://"))["ok"], "HTTP 200 is not a WebSocket upgrade"
        bad = WSS(context, lambda stream: None, bad_accept=True)
        assert not call("ws_open", bad.url)["ok"], "invalid Sec-WebSocket-Accept was accepted"
        bad.finish()
        bad = WSS(context, lambda stream: None, bad_upgrade=True)
        assert not call("ws_open", bad.url)["ok"], "missing Upgrade/Connection headers were accepted"
        bad.finish()

        def fragmented(stream):
            assert read_frame(stream) == (1, b"hello")
            send_frame(stream, b'{"op":', final=False)
            assert continue_frame.wait(3)
            send_frame(stream, b"ping", opcode=9)
            send_frame(stream, b"11}", opcode=0)
            assert read_frame(stream) == (10, b"ping")
            send_frame(stream, struct.pack("!H", 4009), opcode=8)
            assert read_frame(stream) == (8, struct.pack("!H", 4009)), "Close must be acknowledged"

        ws = WSS(context, fragmented)
        opened = call("ws_open", ws.url)
        assert opened["ok"], opened
        handle = opened["value"]
        assert call("ws_send", handle, "hello")["ok"]
        assert call("ws_receive", handle, 30)["kind"] == "timeout"
        continue_frame.set()
        frame = call("ws_receive", handle, 1000)
        assert frame == {"ok": True, "kind": "text", "data": '{"op":11}'}, frame
        frame = call("ws_receive", handle, 1000)
        assert frame["kind"] == "close" and frame["code"] == 4009, frame
        assert not call("ws_send", handle, "stale")["ok"]
        ws.finish()
        for payload, opcode in ((b"\xff", 1), (b"zero\0byte", 1), (b"binary", 2), (b"x" * 65537, 1)):
            def invalid(stream, payload=payload, opcode=opcode):
                send_frame(stream, payload, opcode)
                time.sleep(0.03)
            ws = WSS(context, invalid)
            opened = call("ws_open", ws.url)
            assert opened["ok"], opened
            assert not call("ws_receive", opened["value"], 1000)["ok"]
            ws.finish()
        assert not call("ws_open", "ws://localhost")["ok"]
        start = call("clock")["value"]
        assert call("sleep", 15)["ok"]
        end = call("clock")["value"]
        assert (end - start) % 1000000000 >= 10
        for _ in range(20):
            assert 0 <= call("random", 1001)["value"] < 1001
        assert not call("random", 0)["ok"]
        print("Native WSS: client masking, fragmented timeout recovery, ping/pong, close codes, invalid payloads and clock/random passed", flush=True)
    finally:
        if old_ca is None:
            os.environ.pop("ZINC_NET_CA_FILE", None)
        else:
            os.environ["ZINC_NET_CA_FILE"] = old_ca
        server.shutdown()
        server.server_close()
        worker.join(2)


if __name__ == "__main__":
    main()
