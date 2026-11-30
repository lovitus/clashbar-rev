import json
import os
import pathlib
import re
import signal
import subprocess
import sys
import tempfile

phase = sys.argv[1]
root = pathlib.Path(os.environ["RUNNER_TEMP"])
current = root / "mihomo-1.19.34"
older = root / "mihomo-1.19.30"
if phase == "fixture":
    with tempfile.TemporaryDirectory(dir=root) as folder:
        path = pathlib.Path(folder) / "config.yaml"
        path.write_text(json.dumps({"proxies": [{"name": "edge / \U0001f30f", "type": "direct"}]}))
        checked = subprocess.run([current, "-d", folder, "-f", path, "-t"], capture_output=True, timeout=20)
        assert checked.returncode != 0 and b"invalid Unicode character escape" in checked.stdout + checked.stderr
        print("Original escaped node name rejected by real mihomo")
    sys.exit(0)

command = ["swift", "test"]
if phase == "red":
    command.extend(["--filter", "ControllerBackportTests"])
elif phase == "green":
    older = pathlib.Path(".github/hosted-tun-core").resolve()
else:
    sys.exit(2)

log = root / (phase + "-tests.log")
with log.open("w") as output:
    proc = subprocess.Popen([sys.executable, "Tests/Fixtures/with_mihomo.py", current, older, *command],
                            start_new_session=True, stdout=output, stderr=subprocess.STDOUT)
    try:
        status = proc.wait(timeout=210)
    except subprocess.TimeoutExpired:
        os.killpg(proc.pid, signal.SIGTERM)
        status = 124
text = log.read_text(errors="replace")
if phase == "red" and status not in (0, 124):
    if all(marker in text for marker in (
        "Selected subscription must reach the running core",
        "The controller could not resolve the encoded group name",
    )):
        print("Both previous behaviors reproduced through controller operations")
        sys.exit(0)
if phase == "green" and status == 0:
    live = re.search(r"Test Case .*testActionsAgainstTwoRealControllers.* passed", text)
    total = re.findall(r"Executed (\d+) tests?, with 0 failures", text)
    if live and total:
        print(f"{max(map(int, total))} tests passed, including the real controller and active TUN assertions")
        sys.exit(0)

for line in text.splitlines():
    if match := re.search(r"((?:[\w+.-]+\.swift|<EXPR>|<unknown>):\d+(?::\d+)?): (?:error|fatal error): (.+)", line):
        detail = re.sub(r"(?:https?://|/Users/|/private/|/var/)\S+", "<redacted>", match[2])
        detail = re.sub(r"\b(?:\d+\.){3}\d+(?::\d+)?", "<address>", detail)
        print(f"{match[1]} {detail[:400]}")
    elif "rejected the " in line and " fixture (exit " in line:
        print("A pinned core rejected its generated configuration")
    elif re.search(r"Test Case .* (?:started|passed|failed)", line):
        case = re.search(r"test[A-Za-z0-9_]+", line)
        if case:
            last_case = case[0]
print(f"{phase} outcome={status} last observed case={globals().get('last_case', 'none')}")
sys.exit(1)
