#!/usr/bin/env python3
"""Render the tailnet configuration from its templates and decrypted secrets."""

from __future__ import annotations

import json
import pathlib
import re
import sys


def main() -> int:
    if len(sys.argv) != 4:
        raise SystemExit("usage: render.py SOURCE_DIR OUTPUT_DIR SECRETS_JSON")
    source, output, secrets_path = map(pathlib.Path, sys.argv[1:4])
    secrets = json.loads(secrets_path.read_text(encoding="utf-8"))

    def substitute(match: re.Match[str]) -> str:
        key = match.group(1)
        if key not in secrets:
            raise SystemExit(f"missing secret: {key}")
        return str(secrets[key])

    for name in ("policy.hujson", "tailnet.yaml"):
        template = (source / f"{name}.in").read_text(encoding="utf-8")
        rendered = re.sub(r"@([A-Z0-9_]+)@", substitute, template)
        leftover = sorted(set(re.findall(r"@[A-Z0-9_]+@", rendered)))
        if leftover:
            raise SystemExit(f"unresolved placeholders in {name}: {', '.join(leftover)}")
        (output / name).write_text(rendered, encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
