# SPDX-FileCopyrightText: 2026 nerves_system_brain contributors
# SPDX-License-Identifier: Apache-2.0
"""NCM 経由で連番付き JPEG、HTTP 503、復帰後の JPEG を順に返す。"""

import argparse
import io
from http.server import BaseHTTPRequestHandler, HTTPServer

from PIL import Image, ImageDraw


class Camera(BaseHTTPRequestHandler):
    frame = 0

    def do_GET(self):
        if self.path != "/snapshot.jpg":
            self.send_error(404)
            return
        Camera.frame += 1
        n = Camera.frame
        if 4 <= n <= 8:
            self.send_error(503)
            return
        image = Image.new("RGB", (1600, 960), "#124563" if n < 4 else "#086041")
        ImageDraw.Draw(image).text((130, 340), f"NCM  {n:03}", fill="white", font_size=240)
        data = io.BytesIO()
        image.save(data, "JPEG")
        self.send_response(200)
        self.send_header("Content-Type", "image/jpeg")
        self.send_header("Content-Length", str(data.tell()))
        self.end_headers()
        self.wfile.write(data.getvalue())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("host", help="母艦の NCM IPv4 アドレス")
    args = parser.parse_args()
    with HTTPServer((args.host, 8088), Camera) as server:
        server.serve_forever()
