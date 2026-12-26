import http.client
import http.server
import json
import os
import socket
import socketserver
import xml.etree.ElementTree as ET
from urllib.parse import urlsplit

PORT = 5050
# Tally Prime XML-over-HTTP endpoint. On the Tally PC itself this stays
# 127.0.0.1:9000. On ANOTHER laptop, set env TALLY_HOST to the Tally PC's
# LAN IP (e.g. 192.168.1.20) so this bridge forwards there instead.
TALLY_HOST = os.environ.get("TALLY_HOST", "127.0.0.1")
TALLY_PORT = int(os.environ.get("TALLY_PORT", "9000"))
MAX_XML_BYTES = 8 * 1024 * 1024
MAX_RESPONSE_BYTES = 2 * 1024 * 1024
DIRECTORY = os.path.join(os.path.dirname(os.path.abspath(__file__)), "build", "web")


class NoCacheHandler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=DIRECTORY, **kwargs)

    def translate_path(self, path):
        # The GitHub Pages build uses base-href "/collection-app/"; strip
        # that prefix so the SAME build/web folder also works when served
        # locally at http://localhost:5050/ (no recopy/rebuild needed).
        if path == "/collection-app":
            path = "/"
        elif path.startswith("/collection-app/"):
            path = path[len("/collection-app"):]
        return super().translate_path(path)

    def end_headers(self):
        self.send_header("Cache-Control", "no-store, no-cache, must-revalidate, max-age=0")
        self.send_header("Pragma", "no-cache")
        self.send_header("Expires", "0")
        super().end_headers()

    def _send_json(self, status, message):
        body = json.dumps({"error": message}).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _is_allowed_origin(self, origin):
        if not origin:
            return True
        try:
            parsed = urlsplit(origin)
            origin_port = parsed.port
        except ValueError:
            return False
        return (
            parsed.scheme == "http"
            and parsed.hostname in ("localhost", "127.0.0.1")
            and origin_port == self.server.server_address[1]
        )

    def do_POST(self):
        if self.path not in ("/api/tally/import", "/api/tally/export"):
            self.send_error(404)
            return
        if not self._is_allowed_origin(self.headers.get("Origin")):
            self._send_json(
                403,
                "Tally import requests are only accepted from this local app.",
            )
            return
        if self.headers.get_content_type() not in ("application/xml", "text/xml"):
            self._send_json(415, "An XML voucher import request is required.")
            return

        try:
            content_length = int(self.headers.get("Content-Length", ""))
        except ValueError:
            self._send_json(411, "Content-Length is required.")
            return
        if content_length <= 0 or content_length > MAX_XML_BYTES:
            self._send_json(413, "The XML request is empty or too large.")
            return

        body = self.rfile.read(content_length)
        if len(body) != content_length:
            self._send_json(400, "The XML request was incomplete.")
            return
        try:
            envelope = ET.fromstring(body)
        except ET.ParseError:
            self._send_json(400, "The request is not valid XML.")
            return
        tally_request = envelope.find(".//TALLYREQUEST")
        request_type = (tally_request.text or "").strip() if tally_request is not None else ""
        is_import = self.path == "/api/tally/import" and request_type == "Import Data"
        is_export = self.path == "/api/tally/export" and request_type.upper() == "EXPORT"
        if envelope.tag != "ENVELOPE" or not (is_import or is_export):
            self._send_json(400, "The Tally request does not match this endpoint.")
            return

        connection = http.client.HTTPConnection(
            TALLY_HOST,
            TALLY_PORT,
            timeout=15,
        )
        try:
            connection.request(
                "POST",
                "/",
                body=body,
                headers={
                    "Content-Type": "text/xml; charset=utf-8",
                    "Accept": "text/xml",
                },
            )
            response = connection.getresponse()
            response_body = response.read(MAX_RESPONSE_BYTES + 1)
            response_status = response.status
            response_content_type = response.getheader("Content-Type", "text/xml")
        except (OSError, http.client.HTTPException, socket.timeout):
            self._send_json(
                502,
                "Could not reach TallyPrime at 127.0.0.1:9000. "
                "Check that Tally is open and its HTTP server is enabled.",
            )
            return
        finally:
            connection.close()

        if response_status < 200 or response_status >= 300:
            self._send_json(502, f"TallyPrime returned HTTP {response_status}.")
            return
        if len(response_body) > MAX_RESPONSE_BYTES:
            self._send_json(502, "TallyPrime returned an unexpectedly large response.")
            return

        self.send_response(200)
        self.send_header("Content-Type", response_content_type)
        self.send_header("Content-Length", str(len(response_body)))
        self.end_headers()
        self.wfile.write(response_body)


socketserver.TCPServer.allow_reuse_address = True


def create_server(port=PORT):
    server = socketserver.ThreadingTCPServer(
        ("127.0.0.1", port),
        NoCacheHandler,
    )
    server.daemon_threads = True
    return server


if __name__ == "__main__":
    with create_server() as httpd:
        print(
            f"Serving {DIRECTORY} at http://localhost:{PORT} "
            "with caching disabled and Tally bridge enabled"
        )
        httpd.serve_forever()
