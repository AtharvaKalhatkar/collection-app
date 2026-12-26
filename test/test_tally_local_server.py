import http.client
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import server


class FakeTallyHandler(BaseHTTPRequestHandler):
    def do_POST(self):
        self.server.received_body = self.rfile.read(
            int(self.headers["Content-Length"])
        )
        response = b"<RESPONSE><CREATED>1</CREATED><ERRORS>0</ERRORS></RESPONSE>"
        self.send_response(200)
        self.send_header("Content-Type", "text/xml")
        self.send_header("Content-Length", str(len(response)))
        self.end_headers()
        self.wfile.write(response)

    def log_message(self, _format, *_args):
        pass


class TallyLocalServerTest(unittest.TestCase):
    def setUp(self):
        self.original_tally_port = server.TALLY_PORT
        self.tally_server = ThreadingHTTPServer(
            ("127.0.0.1", 0),
            FakeTallyHandler,
        )
        self.tally_server.received_body = None
        self.tally_thread = threading.Thread(
            target=self.tally_server.serve_forever,
            daemon=True,
        )
        self.tally_thread.start()
        server.TALLY_PORT = self.tally_server.server_address[1]

        self.app_server = server.create_server(port=0)
        self.app_thread = threading.Thread(
            target=self.app_server.serve_forever,
            daemon=True,
        )
        self.app_thread.start()

    def tearDown(self):
        self.app_server.shutdown()
        self.app_server.server_close()
        self.app_thread.join()
        self.tally_server.shutdown()
        self.tally_server.server_close()
        self.tally_thread.join()
        server.TALLY_PORT = self.original_tally_port

    def _post(self, path, body, origin):
        connection = http.client.HTTPConnection(
            "127.0.0.1",
            self.app_server.server_address[1],
        )
        connection.request(
            "POST",
            path,
            body=body,
            headers={
                "Content-Type": "text/xml; charset=utf-8",
                "Origin": origin,
            },
        )
        response = connection.getresponse()
        result = response.status, response.read()
        connection.close()
        return result

    def test_forwards_tally_import_xml_and_returns_tally_response(self):
        request = (
            b"<ENVELOPE><HEADER><TALLYREQUEST>Import Data</TALLYREQUEST>"
            b"</HEADER></ENVELOPE>"
        )

        status, response_body = self._post(
            "/api/tally/import",
            request,
            f"http://localhost:{self.app_server.server_address[1]}",
        )

        self.assertEqual(status, 200)
        self.assertEqual(self.tally_server.received_body, request)
        self.assertIn(b"<CREATED>1</CREATED>", response_body)

    def test_rejects_requests_from_non_local_origins(self):
        request = (
            b"<ENVELOPE><HEADER><TALLYREQUEST>Import Data</TALLYREQUEST>"
            b"</HEADER></ENVELOPE>"
        )

        status, _ = self._post(
            "/api/tally/import",
            request,
            "https://example.com",
        )

        self.assertEqual(status, 403)
        self.assertIsNone(self.tally_server.received_body)

    def test_forwards_read_only_collection_requests(self):
        request = (
            b"<ENVELOPE><HEADER><TALLYREQUEST>Export</TALLYREQUEST>"
            b"<TYPE>Collection</TYPE></HEADER></ENVELOPE>"
        )
        status, _ = self._post(
            "/api/tally/export", request,
            f"http://localhost:{self.app_server.server_address[1]}",
        )
        self.assertEqual(status, 200)
        self.assertEqual(self.tally_server.received_body, request)

    def test_export_endpoint_rejects_import_requests(self):
        status, _ = self._post(
            "/api/tally/export",
            b"<ENVELOPE><HEADER><TALLYREQUEST>Import Data</TALLYREQUEST>"
            b"</HEADER></ENVELOPE>",
            f"http://localhost:{self.app_server.server_address[1]}",
        )
        self.assertEqual(status, 400)
        self.assertIsNone(self.tally_server.received_body)

    def test_rejects_non_tally_xml(self):
        status, _ = self._post(
            "/api/tally/import",
            b"<ENVELOPE><HEADER><TALLYREQUEST>Export Data</TALLYREQUEST>"
            b"</HEADER></ENVELOPE>",
            f"http://127.0.0.1:{self.app_server.server_address[1]}",
        )

        self.assertEqual(status, 400)
        self.assertIsNone(self.tally_server.received_body)


if __name__ == "__main__":
    unittest.main()
