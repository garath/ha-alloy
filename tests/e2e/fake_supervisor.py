"""Stand-in for the Supervisor's proxy to Home Assistant Core.

Serves /core/api/prometheus only to callers that send this app's
SUPERVISOR_TOKEN as a bearer token, like the real proxy.
"""

import os
from http.server import BaseHTTPRequestHandler, HTTPServer

TOKEN = os.environ["SUPERVISOR_TOKEN"]
METRICS = b"""# HELP homeassistant_e2e_sample A sample Home Assistant metric.
# TYPE homeassistant_e2e_sample gauge
homeassistant_e2e_sample{entity="sensor.e2e",friendly_name="E2E"} 42
"""


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/core/api/prometheus":
            self.send_error(404)
        elif self.headers.get("Authorization") != f"Bearer {TOKEN}":
            self.send_error(401)
        else:
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; version=0.0.4")
            self.send_header("Content-Length", str(len(METRICS)))
            self.end_headers()
            self.wfile.write(METRICS)


HTTPServer(("0.0.0.0", 80), Handler).serve_forever()
