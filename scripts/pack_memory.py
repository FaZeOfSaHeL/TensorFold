#!/usr/bin/env python3
"""Build a read-only 256-dimensional local embedding table. No network at runtime."""
import argparse
from hashlib import sha256
import json
import mmap
import pathlib
import struct
import tempfile
from urllib.request import urlopen
import time
import unicodedata

REV = "73908c3438cf03b6a01bcb9611d62b23d0726f08"
BASE = "https://huggingface.co/minishlab/potion-multilingual-128M/resolve/" + REV + "/"
FILES = {
    "model.safetensors": "14b5eb39cb4ce5666da8ad1f3dc6be4346e9b2d601c073302fa0a31bf7943397",
    "tokenizer.json": "19f1909063da3cfe3bd83a782381f040dccea475f4816de11116444a73e1b6a1",
}


def fetch(folder, name):
    path = folder / name
    for attempt in range(4):
        try:
            if not path.exists():
                tmp = path.with_suffix(".part")
                with urlopen(BASE + name + "?download=true", timeout=120) as response, tmp.open("wb") as target:
                    for part in iter(lambda: response.read(1024 * 1024), b""):
                        target.write(part)
                tmp.replace(path)
            h = sha256()
            with path.open("rb") as source:
                for part in iter(lambda: source.read(1024 * 1024), b""):
                    h.update(part)
            if h.hexdigest() != FILES[name]:
                raise ValueError(f"{name} checksum mismatch")
            return path
        except OSError:
            if attempt == 3:
                raise
            time.sleep(2 ** attempt)


def pack(output, folder):
    folder.mkdir(exist_ok=True, parents=True)
    vocab = json.loads(fetch(folder, "tokenizer.json").read_text("utf8"))["model"]["vocab"]
    source = fetch(folder, "model.safetensors")
    # Keep lexical tokens from all scripts. Prefer the actual lower-case token.
    table = {}
    for index, (raw, score) in enumerate(vocab):
        key = unicodedata.normalize("NFKC", raw).lower()
        body = key[1:] if key.startswith("▁") else key
        if not (1 <= len(body) <= 48 and all(c.isalnum() or unicodedata.category(c).startswith("M") for c in body)):
            continue
        if key not in table or key == raw:
            table[key] = (index, score)
    names = "\n".join(table).encode("utf-8")
    print("Lexical tokens:", len(table), flush=True)
    with source.open("rb") as f, mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as data, output.open("wb") as out:
        offset = 8 + struct.unpack("<Q", data[:8])[0]
        meta = json.loads(data[8:offset])
        if not any(t.get("shape") == [len(vocab), 256] and t.get("dtype") == "F32"
                   and t.get("data_offsets") == [0, len(vocab)*1024] for t in meta.values()):
            raise ValueError("Unexpected tensor type")
        out.write(b"TFMVEC1\n" + struct.pack("<II", len(names), len(table)) + names)
        unpack = struct.Struct("<256f").unpack_from
        pair = struct.Struct("<ff").pack
        for index, score in table.values():
            values = unpack(data, offset + index * 1024)
            peak = max(max(values), -min(values))
            multiplier = 7 / peak if peak else 0
            codes = [int(x * multiplier + 7.5) for x in values]
            out.write(pair(score, peak / 7))
            out.write(bytes(a | b << 4 for a, b in zip(codes[::2], codes[1::2])))
    print("Memory.vec", output.stat().st_size, sha256(output.read_bytes()).hexdigest())


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=pathlib.Path)
    parser.add_argument("--cache", type=pathlib.Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        pack(args.output, args.cache or pathlib.Path(tmp))
