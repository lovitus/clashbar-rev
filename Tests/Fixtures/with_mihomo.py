"""Run a command with two isolated loopback mihomo controllers and a tiny GeoSite database."""

import contextlib
import http.server
import json
import os
import pathlib
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time


def geo_site(domain):
    # GeoSiteList.entry -> GeoSite(country_code, domain) -> Domain(type=Full, value).
    def field(tag, value):
        return bytes([tag, len(value)]) + value

    site = field(10, b"CN") + field(18, b"\x08\x03" + field(18, domain))
    return field(10, site)


class Fixture(http.server.BaseHTTPRequestHandler):
    started = threading.Event()
    release = threading.Event()

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        data = b""
        status = 204
        if self.path == "/geosite":
            data = geo_site(b"after.example")
            status = 200
        elif self.path == "/slow":
            self.started.set()
            self.release.wait(12)
        elif self.path == "/wait":
            status = 204 if self.started.wait(8) else 504
        elif self.path == "/release":
            self.release.set()
        elif self.path == "/probe":
            time.sleep(0.04)
        else:
            status = 404
        self.send_response(status)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(data)

    def log_message(self, *_):
        pass


def prepare_core(binary, directory, http_origin, cleanup, managed=False):
    directory.mkdir(parents=True)
    with socket.socket() as reserved:
        reserved.bind(("127.0.0.1", 0))
        controller = "127.0.0.1:" + str(reserved.getsockname()[1])
    (directory / "GeoSite.dat").write_bytes(geo_site(b"before.example"))
    config = {
        "external-controller": controller, "mixed-port": 0, "mode": "rule",
        "log-level": "silent", "tun": {"enable": False, "stack": "system", "auto-route": False},
        "geox-url": {"geosite": http_origin + "/geosite"},
        "proxies": [{"name": "edge / \U0001f30f", "type": "direct"}],
        "proxy-groups": [{"name": "test / group", "type": "select", "proxies": ["DIRECT", "edge / \U0001f30f"]}],
        "rules": ["GEOSITE,cn,DIRECT", "MATCH,DIRECT"],
    }
    if managed:
        (directory / "core").mkdir()
        shutil.copy2(binary, directory / "core" / "mihomo")
        (directory / "config").mkdir()
        path = directory / "config" / "00-test.yaml"
    else:
        path = directory / "config.yaml"
    path.write_text(json.dumps(config))
    if managed:
        return controller
    core = subprocess.Popen([binary, "-d", str(directory), "-f", str(path)], stdout=subprocess.DEVNULL)

    def stop():
        if core.poll() is None:
            core.terminate()
        try:
            core.wait(timeout=5)
        except subprocess.TimeoutExpired:
            core.kill()
            core.wait()
    cleanup.callback(stop)
    return controller


def main():
    current, older, *command = sys.argv[1:]
    with tempfile.TemporaryDirectory() as root, contextlib.ExitStack() as cleanup:
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
        cleanup.callback(server.server_close)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        cleanup.callback(server.shutdown)
        base = pathlib.Path(root)
        origin = f"http://127.0.0.1:{server.server_port}"
        first = prepare_core(current, base / "Library/Application Support/clashbar", origin, cleanup, managed=True)
        second = prepare_core(older, base / "older", origin, cleanup)
        env = dict(os.environ, CLASHBAR_TEST_CURRENT=first, CLASHBAR_TEST_OLDER=second,
                   CLASHBAR_TEST_HTTP=origin, CLASHBAR_TEST_GEO_ROOT=root)
        return subprocess.run(command, env=env, check=False).returncode


if __name__ == "__main__":
    sys.exit(main())
