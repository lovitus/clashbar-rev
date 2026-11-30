"""Run a command with two isolated loopback mihomo controllers and a tiny GeoSite database."""

import contextlib
import http.server
import json
import os
import pathlib
import secrets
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

    def do_PATCH(self):
        # A controller can acknowledge a change without applying the requested stack.
        self.send_response(204 if self.path == "/configs" else 404)
        self.end_headers()

    def do_GET(self):
        data = b""
        status = 204
        if self.path == "/disconnect":
            self.close_connection = True
            return
        if self.path == "/geosite":
            data = geo_site(b"after.example")
            status = 200
        elif self.path in ("/subscription/global", "/subscription/rule"):
            config = dict(self.server.subscription_config, mode=self.path.rsplit("/", 1)[1])
            data = json.dumps(config, ensure_ascii=False).encode()
            status = 200
        elif self.path == "/configs":
            data = b'{"tun":{"enable":false,"stack":"system"}}'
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


def prepare_core(binary, directory, server, cleanup, secret="", managed=False, stop_on_eof=False):
    directory.mkdir(parents=True)
    with socket.socket() as reserved:
        reserved.bind(("127.0.0.1", 0))
        controller = "127.0.0.1:" + str(reserved.getsockname()[1])
    (directory / "GeoSite.dat").write_bytes(geo_site(b"before.example"))
    config = {
        "external-controller": controller, "mixed-port": 0, "mode": "rule",
        "secret": secret, "log-level": "silent",
        "tun": {"enable": False, "stack": "system", "auto-route": False, "dns-hijack": []},
        "geox-url": {"geosite": f"http://127.0.0.1:{server.server_port}/geosite"},
        "proxies": [{"name": "edge / \U0001f30f", "type": "direct"}],
        "proxy-groups": [{"name": "test (auto) / group", "type": "select", "proxies": ["DIRECT", "edge / \U0001f30f"]}],
        "rules": ["GEOSITE,cn,DIRECT", "MATCH,DIRECT"],
    }
    if managed:
        server.subscription_config = config
        (directory / "core").mkdir()
        shutil.copy2(binary, directory / "core" / "mihomo")
        (directory / "config").mkdir()
        path = directory / "config" / "00-test.yaml"
    else:
        path = directory / "config.yaml"
    path.write_text(json.dumps(config, ensure_ascii=False), encoding="utf-8")
    checked = subprocess.run([binary, "-d", str(directory), "-f", str(path), "-t"],
                             capture_output=True, timeout=20)
    if checked.returncode != 0:
        raise RuntimeError(f"mihomo rejected the {directory.name} fixture (exit {checked.returncode})")
    if managed:
        return controller
    core = subprocess.Popen([binary, "-d", str(directory), "-f", str(path)],
                            stdin=subprocess.PIPE, stdout=subprocess.DEVNULL)

    def stop():
        core.stdin.close()
        if core.poll() is None and not stop_on_eof:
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
        first = prepare_core(current, base / "Library/Application Support/clashbar", server, cleanup, managed=True)
        active_tun_binary = os.environ.get("CLASHBAR_TEST_ACTIVE_TUN_BINARY")
        secret = secrets.token_urlsafe(32)
        second = prepare_core(older, base / "older", server, cleanup, secret=secret,
                              stop_on_eof=os.environ.get("CLASHBAR_TEST_ACTIVE_TUN") == "1" and not active_tun_binary)
        env = dict(os.environ, CLASHBAR_TEST_CURRENT=first, CLASHBAR_TEST_OLDER=second,
                   CLASHBAR_TEST_OLDER_SECRET=secret, CLASHBAR_TEST_HTTP=origin, CLASHBAR_TEST_GEO_ROOT=root)
        if active_tun_binary:
            tun_secret = secrets.token_urlsafe(32)
            address = prepare_core(active_tun_binary, base / "active-tun", server, cleanup,
                                   secret=tun_secret, stop_on_eof=True)
            env.update(CLASHBAR_TEST_ACTIVE_TUN="1", CLASHBAR_TEST_TUN_CONTROLLER=address,
                       CLASHBAR_TEST_TUN_SECRET=tun_secret)
        return subprocess.run(command, env=env, check=False).returncode


if __name__ == "__main__":
    sys.exit(main())
