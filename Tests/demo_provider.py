"""Loopback stand-in provider for recording demos. No keys, no network.

Speaks OpenAI's realtime transcription WebSocket on 127.0.0.1:PORT/v1, and
streams TEXT back word by word while the app sends audio, then the whole
TEXT shortly after it commits. It never looks at the audio, so it proves the
app's capture, helper, streaming and review path, not transcription quality.

    python3 Tests/demo_provider.py 8787 "Words to stream back."
    ouvi settings set <<< '{"provider": "custom", "base_url": "http://127.0.0.1:8787/v1", ...}'
"""

import base64
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import sys
import time

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8787
TEXT = sys.argv[2] if len(sys.argv) > 2 else (
    "Let's meet by the ferry terminal at nine and catch the first boat to the island. "
    "I'll bring coffee and a couple of maps."
)


class Realtime(BaseHTTPRequestHandler):
    def receive(self):
        while True:
            header = self.rfile.read(2)
            if len(header) < 2 or header[0] & 0x0F == 0x8:
                return None
            size = header[1] & 127
            if size >= 126:
                size = int.from_bytes(self.rfile.read(2 if size == 126 else 8), "big")
            mask = self.rfile.read(4) if header[1] & 128 else b"\0\0\0\0"
            payload = bytes(b ^ mask[i % 4] for i, b in enumerate(self.rfile.read(size)))
            if header[0] & 0x0F == 0x1:
                return json.loads(payload)

    def send(self, kind, **fields):
        data = json.dumps({"type": kind, **fields}).encode()
        size = len(data)
        head = bytes([0x81, size]) if size < 126 else bytes([0x81, 126]) + size.to_bytes(2, "big")
        self.wfile.write(head + data)
        self.wfile.flush()

    def do_GET(self):
        nonce = self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        self.protocol_version = "HTTP/1.1"
        self.send_response_only(101)
        self.send_header("Connection", "Upgrade")
        self.send_header("Upgrade", "websocket")
        self.send_header("Sec-WebSocket-Accept", base64.b64encode(hashlib.sha1(nonce.encode()).digest()).decode())
        self.end_headers()
        self.send("session.created")
        self.receive()  # session.update
        self.send("session.updated")
        words, sent, start = TEXT.split(" "), 0, time.monotonic()
        while (event := self.receive()) is not None:
            if event.get("type") == "input_audio_buffer.commit":
                time.sleep(1.5)  # like a real provider finishing up, so the demo shows transcribing
                self.send("conversation.item.input_audio_transcription.completed", transcript=TEXT)
                return
            due = min(len(words), int((time.monotonic() - start) / 0.28))
            if due > sent:
                self.send("conversation.item.input_audio_transcription.delta", delta=" ".join(words[sent:due]) + " ")
                sent = due

    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length", "0")))
        time.sleep(1.2)  # as above: long enough to see transcribing
        body = json.dumps({"text": TEXT}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


ThreadingHTTPServer(("127.0.0.1", PORT), Realtime).serve_forever()
