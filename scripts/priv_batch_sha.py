#!/usr/bin/env python3
"""Print the sha256 of the batch unlink worker that lib/core/file_ops.sh hands
to `sudo xargs -0 /bin/sh -c`. The privileged runner accepts only that exact
script, so its BATCH_SCRIPT_SHA256 must equal this value."""
import hashlib
import pathlib
import sys

root = pathlib.Path(__file__).resolve().parent.parent
text = (root / "lib/core/file_ops.sh").read_text(encoding="utf-8")
start_marker = "-n xargs -0 /bin/sh -c '"
end_marker = "' sh \"$STAT_BSD\""
start = text.index(start_marker) + len(start_marker)
end = text.index(end_marker, start)
if text.count(start_marker) != 1:
    sys.exit("expected exactly one batch worker")
print(hashlib.sha256(text[start:end].encode("utf-8")).hexdigest())
