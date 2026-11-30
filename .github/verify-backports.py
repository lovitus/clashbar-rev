import os
import pathlib
import re
import signal
import subprocess
import sys

phase = sys.argv[1]
root = pathlib.Path(os.environ["RUNNER_TEMP"])
current = root / "mihomo-1.19.34"
older = root / "mihomo-1.19.30"
command = ["swift", "test"]
if phase == "red":
    command.extend(["--filter", "ControllerBackportTests"])
elif phase != "green" or not os.environ.get("CLASHBAR_TEST_ACTIVE_TUN_BINARY"):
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
        "HTTP 503 must replace the old node delay",
        "Mode shortcut must dispatch through the native menu",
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
