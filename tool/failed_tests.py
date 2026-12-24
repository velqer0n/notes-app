"""Files with a failed test, from `flutter test --file-reporter json:FILE`.

Prints nothing when the run did not end by itself: then it is no flake.
"""

import json
import os
import sys

suites, tests, failed, ended = {}, {}, set(), False
for line in open(sys.argv[1], encoding="utf-8"):
    try:
        e = json.loads(line)
    except ValueError:
        continue
    if not isinstance(e, dict):
        continue
    kind = e.get("type")
    if kind == "suite":
        suites[e["suite"]["id"]] = e["suite"]["path"]
    elif kind == "testStart":
        tests[e["test"]["id"]] = e["test"]["suiteID"]
    elif kind == "testDone" and e["result"] != "success":
        failed.add(suites[tests[e["testID"]]])
    elif kind == "done":
        ended = True
# Many at once are no slow machine.
if ended and len(failed) <= 3:
    for f in sorted(failed):
        print(os.path.relpath(f))
