#!/usr/bin/env python3
"""Build a static offline PythonBox.html using verified upstream releases."""

import argparse
import base64
import hashlib
import html
import io
from pathlib import Path
import tarfile
import urllib.request

VERSION = "314.0.8"
TARBALL = f"https://registry.npmjs.org/pyodide/-/pyodide-{VERSION}.tgz"
INTEGRITY = "74Wq1kXOC+CCEzAfxuRAO701nAcCMLjf8NrwvWpu8S41dVMXwXmLQ05dYB+F4e46AdnGo0oq7YHSVUpHsoarLQ=="
NOTICES = {
    f"pyodide/pyodide/{VERSION}": "1f256ecad192880510e84ad60474eab7589218784b9a50bc7ceee34c2b91f1d5",
    "python/cpython/v3.14.2": "b0e25a78cffb43f4d92de8b61ccfa1f1f98ecbc22330b54b5251e7b6ba010231",
    "emscripten-core/emscripten/5.0.3": "620a78084fc7ca97c0b5dea9abf891f3ffcadfdbf305276f099c9c4e12fc1d86",
}
ASSETS = ("pyodide.mjs", "pyodide.asm.mjs", "pyodide.asm.wasm", "python_stdlib.zip", "pyodide-lock.json")


def verified(url, expected, algorithm="sha256"):
    request = urllib.request.Request(url, headers={"User-Agent": "TensorFold-offline-builder"})
    with urllib.request.urlopen(request, timeout=90) as response:
        data = response.read(24 * 1024 * 1024)
    if hashlib.new(algorithm, data).digest() != expected:
        raise ValueError(f"Digest mismatch: {url}")
    return data


def build(path):
    tarball = verified(TARBALL, base64.b64decode(INTEGRITY), "sha512")
    notices = []
    for source, digest in NOTICES.items():
        repo, tag = source.rsplit("/", 1)
        license_text = verified(f"https://raw.githubusercontent.com/{source}/LICENSE",
                                bytes.fromhex(digest)).decode("utf-8")
        notices.append(f"Source: https://github.com/{repo}/tree/{tag}\n{license_text}")
    script = Path(__file__).with_name("python_box.js").read_text(encoding="utf-8")
    nonce = base64.b64encode(hashlib.sha256(script.encode()).digest()).decode()
    policy = (f"default-src 'none'; script-src 'nonce-{nonce}' blob: 'wasm-unsafe-eval'; "
              "frame-src 'self' about:; worker-src blob:; child-src blob:; "
              "connect-src 'none'; base-uri 'none'; form-action 'none'; object-src 'none'")
    path.parent.mkdir(parents=True, exist_ok=True)
    with tarfile.open(fileobj=io.BytesIO(tarball), mode="r:gz") as archive, \
            path.open("w", encoding="utf-8", newline="\n") as out:
        out.write('<!doctype html><meta charset="utf-8">\n')
        out.write(f'<meta http-equiv="Content-Security-Policy" content="{policy}">\n')
        out.write('<title>TensorFold · Python</title><body>\n')
        out.write('<pre hidden id="licenses">' + html.escape("\n\n".join(notices)) + '</pre>\n')
        # Read named regular files only. No package installation, extraction or npm hooks.
        for name in ASSETS:
            member = archive.getmember("package/" + name)
            if not member.isfile() or member.size > 16 * 1024 * 1024:
                raise ValueError(name)
            payload = archive.extractfile(member).read()
            out.write(f'<script type="application/octet-stream" id="{name}">')
            out.write(base64.b64encode(payload).decode("ascii"))
            out.write('</script>\n')
        out.write(f'<script nonce="{nonce}">\n{script}\n</script></body>\n')
    print(f"PythonBox: Pyodide {VERSION}, {path.stat().st_size} bytes")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    build(parser.parse_args().output)
