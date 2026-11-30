import os
import pathlib
import re
import subprocess
import sys

phase = sys.argv[1]
root = pathlib.Path(os.environ["RUNNER_TEMP"])
cmd = [sys.executable, "Tests/Fixtures/with_mihomo.py", str(root / "mihomo-1.19.34"),
       str(root / "mihomo-1.19.30"), "swift", "test"]
if phase == "red":
    cmd += ["--filter", "testProfileDefaultPreservesExplicitYamlStacks|testActionsAgainstTwoRealControllers|testListenerReplacementKeepsTheRollingCloseLimit"]
else:
    assert phase == "green" and os.environ["CLASHBAR_TEST_LOCAL_TUN_BINARY"] and os.environ["CLASHBAR_TEST_ACTIVE_TUN_BINARY"]
path = root / (phase + "-guardrails.txt")
with path.open("w") as output:
    result = subprocess.run(cmd, stdout=output, stderr=subprocess.STDOUT, timeout=285)
text = path.read_text(errors="replace")
markers = ["Keep the explicit stack in the real core's JSON profile", "Reload must preserve the disabled TUN override",
           "Provider refresh must preserve live mode", "Rebinding a TUN must not grant a fourth close"]
if phase == "red" and result.returncode and all(marker in text for marker in markers):
    print("Four previous failures reproduced against the previous product commit")
    sys.exit(0)
if phase == "green" and result.returncode == 0:
    cases = ["testActionsAgainstTwoRealControllers", "testLogFloodWhileMainThreadIsBusy",
             "testProfileDefaultPreservesExplicitYamlStacks", "testListenerReplacementKeepsTheRollingCloseLimit"]
    if all(re.search(r"Test Case .*" + case + r".* passed", text) for case in cases):
        count = max(map(int, re.findall(r"Executed (\d+) tests?, with 0 failures", text)))
        print(f"{count} tests passed with local and remote active TUN, two live connections and both real cores")
        sys.exit(0)
for line in text.splitlines():
    match = re.search(r"((?:[\w+.-]+\.swift|<EXPR>|<unknown>):\d+(?::\d+)?): (?:error|fatal error): (.+)", line)
    if match:
        detail = re.sub(r"(?:https?://|/Users/|/private/|/var/)\S+", "<redacted>", match[2])
        detail = re.sub(r"\b(?:\d+\.){3}\d+(?::\d+)?", "<address>", detail)
        print(f"{match[1]} {detail[:300]}")
    elif "Test connection did not reach" in line or "refused the test tunnel" in line:
        print("The fixture could not open both loopback tunnels")
    elif "Fixture stage: " in line:
        print(line[line.index("Fixture stage: "):][:115])
    elif "PermissionError:" in line or "failed to run" in line or "fixture (exit" in line:
        print("Fixture environment failure: " + line.split(":", 1)[0][:80])
    elif re.search(r"Test Case .* (?:started|passed|failed)", line):
        case = re.search(r"test[A-Za-z0-9_]+", line)
        if case:
            last_case = case[0]
print(f"{phase} outcome={result.returncode} last case={globals().get('last_case', 'none')}")
sys.exit(1)
