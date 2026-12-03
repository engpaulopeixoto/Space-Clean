#!/usr/bin/env python3
"""Build the Portuguese message catalog from lib/i18n/pt.tsv.

The catalog is one file for both halves of Space-Clean:

  lib/i18n/pt.tsv                  source of truth: English<TAB>Portuguese
  lib/i18n/pt.sh                   generated: shell lookup (_mole_i18n_lookup)
  internal/i18n/catalog_pt.go      generated: Go map used by i18n.T

Keys are the English text exactly as it appears in the source: the literal of
a `mole_tr '...'` / `mole_t '...'` call in shell, or of an `i18n.T("...")` /
`i18n.Tf("...")` call in Go. Backslash sequences such as \\n are kept as the
two characters they are in the source.

usage:
  scripts/i18n_build.py            regenerate the shell and Go catalogs
  scripts/i18n_build.py --check    fail when a catalog is stale, a key in the
                                   source has no translation, or a translation
                                   changes the placeholders of its key
  scripts/i18n_build.py --missing  print the source keys with no translation
"""

import os
import re
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TSV = os.path.join(ROOT, "lib", "i18n", "pt.tsv")
SH_OUT = os.path.join(ROOT, "lib", "i18n", "pt.sh")
GO_OUT = os.path.join(ROOT, "internal", "i18n", "catalog_pt.go")

SPEC_RE = re.compile(r"%(?:%|[-+ #0]*(?:\*|\d+)?(?:\.(?:\*|\d+))?[a-zA-Z])")
SH_CALL_RE = re.compile(r"mole_tr? ('(?:[^']|'\\'')*')")
GO_CALL_RE = re.compile(r'i18n\.Tf?\(("(?:[^"\\]|\\.)*")')
SHELL_SOURCES = ("spaceclean", "install.sh", "bin", "lib")
GO_SOURCES = ("cmd",)


def load_tsv():
    entries = {}
    problems = []
    with open(TSV, encoding="utf-8") as f:
        for n, raw in enumerate(f, 1):
            line = raw.rstrip("\n")
            # A comment is a "#" line with no tab; keys may themselves start with "#".
            if not line or (line.startswith("#") and "\t" not in line):
                continue
            if line.count("\t") != 1:
                problems.append(f"pt.tsv:{n}: expected one tab, got {line.count(chr(9))}")
                continue
            key, value = line.split("\t")
            if key in entries:
                problems.append(f"pt.tsv:{n}: duplicate key {key!r}")
            entries[key] = value
    return entries, problems


def specs(s):
    return [m.group(0) for m in SPEC_RE.finditer(s)]


def sh_unquote(token):
    # 'abc'\''def' -> abc'def
    return token[1:-1].replace("'\\''", "'")


def go_unquote(token):
    # Go source literal -> key as written between the quotes, with \" undone.
    return token[1:-1].replace('\\"', '"')


def iter_files(roots, suffixes):
    for root in roots:
        path = os.path.join(ROOT, root)
        if os.path.isfile(path):
            yield path
            continue
        for dirpath, _, files in os.walk(path):
            for name in files:
                if name.endswith(suffixes):
                    yield os.path.join(dirpath, name)


def source_keys():
    """Return ({key: first location}, set of keys used by the Go sources)."""
    keys = {}
    go_keys = set()
    for path in iter_files(SHELL_SOURCES, (".sh",)):
        if path.endswith(os.path.join("lib", "i18n", "pt.sh")) or path.endswith("i18n.sh"):
            continue
        rel = os.path.relpath(path, ROOT)
        block_end = None
        in_commands = False
        with open(path, encoding="utf-8") as f:
            for n, line in enumerate(f, 1):
                if block_end is not None:
                    if line.strip() == block_end:
                        block_end = None
                    elif line.strip():
                        keys.setdefault(line.rstrip("\n"), f"{rel}:{n}")
                    continue
                m = re.search(r"mole_tr_block << '(\w+)'", line)
                if m:
                    block_end = m.group(1)
                    continue
                # Command descriptions are shown through mole_tr "$desc".
                if line.startswith("MOLE_COMMANDS=("):
                    in_commands = True
                    continue
                if in_commands:
                    if line.startswith(")"):
                        in_commands = False
                    else:
                        cm = re.match(r'\s*"[a-z]+:(.+)"\s*$', line)
                        if cm:
                            keys.setdefault(cm.group(1), f"{rel}:{n}")
                    continue
                for m in SH_CALL_RE.finditer(line):
                    keys.setdefault(sh_unquote(m.group(1)), f"{rel}:{n}")
    for path in iter_files(GO_SOURCES, (".go",)):
        if path.endswith("_test.go"):
            continue
        with open(path, encoding="utf-8") as f:
            text = f.read()
        rel = os.path.relpath(path, ROOT)
        for n, line in enumerate(text.split("\n"), 1):
            for m in GO_CALL_RE.finditer(line):
                keys.setdefault(go_unquote(m.group(1)), f"{rel}:{n}")
                go_keys.add(go_unquote(m.group(1)))
        # Help texts kept in a raw string and printed through i18n.TLines are
        # translated line by line.
        for m in re.finditer(r"const usageText = `([^`]*)`", text):
            for line in m.group(1).split("\n"):
                if line.strip():
                    keys.setdefault(line, f"{rel}:usageText")
                    go_keys.add(line)
    return keys, go_keys


def sh_quote(s):
    return "'" + s.replace("'", "'\\''") + "'"


def render_shell(entries):
    # Bucket by length so a lookup compares against a few dozen keys, not all.
    # ${#1} counts bytes under LC_ALL=C and characters in a UTF-8 locale, so a
    # key with non-ASCII text is listed under both lengths.
    buckets = {}
    for key in sorted(entries):
        lengths = {len(key), len(key.encode("utf-8"))}
        for n in lengths:
            buckets.setdefault(n, []).append(key)
    out = [
        "#!/bin/bash",
        "# Generated by scripts/i18n_build.py from lib/i18n/pt.tsv. Do not edit.",
        "# shellcheck disable=SC2034  # _MOLE_T is read by lib/core/i18n.sh",
        "",
        "_mole_i18n_lookup() {",
        # The L prefix keeps a 124-byte bucket from reading as a timeout status
        # comparison to scripts/audit_timeout_status.py.
        '    case "L${#1}" in',
    ]
    for n in sorted(buckets):
        out.append(f"        L{n})")
        out.append('            case "$1" in')
        for key in buckets[n]:
            # One statement per line, the layout shfmt keeps (CI runs shfmt -d).
            out.append(f"                {sh_quote(key)})")
            out.append(f"                    _MOLE_T={sh_quote(entries[key])}")
            out.append("                    return 0")
            out.append("                    ;;")
        out.append("            esac")
        out.append("            ;;")
    out.append("    esac")
    out.append("    return 1")
    out.append("}")
    return "\n".join(out) + "\n"


def go_quote(s):
    # Keys hold source text: keep backslash sequences as written, escape quotes.
    return '"' + s.replace('"', '\\"') + '"'


def render_go(entries, go_keys):
    out = [
        "// Code generated by scripts/i18n_build.py from lib/i18n/pt.tsv. DO NOT EDIT.",
        "",
        "package i18n",
        "",
        "var catalogPT = map[string]string{",
    ]
    for key in sorted(entries):
        if key in go_keys:
            out.append(f"\t{go_quote(key)}: {go_quote(entries[key])},")
    out.append("}")
    text = "\n".join(out) + "\n"
    gofmt = shutil.which("gofmt")
    if gofmt:
        text = subprocess.run([gofmt], input=text, capture_output=True, text=True, check=True).stdout
    return text


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "--build"
    entries, problems = load_tsv()
    for key, value in entries.items():
        if specs(key) != specs(value):
            problems.append(f"placeholders differ: {key!r} -> {value!r}")
    src, go_keys = source_keys()
    missing = sorted(k for k in src if k not in entries)
    if mode == "--missing":
        for k in missing:
            print(f"{src[k]}\t{k}")
        return 0
    shell_text = render_shell(entries)
    go_text = render_go(entries, go_keys)
    if mode == "--check":
        outputs = [(SH_OUT, shell_text)]
        # Without gofmt the Go text is not in its final form, so it cannot be compared.
        if shutil.which("gofmt"):
            outputs.append((GO_OUT, go_text))
        for path, text in outputs:
            current = open(path, encoding="utf-8").read() if os.path.exists(path) else ""
            if current != text:
                problems.append(f"{os.path.relpath(path, ROOT)} is stale; run scripts/i18n_build.py")
        for k in missing:
            problems.append(f"no Portuguese translation: {src[k]}: {k!r}")
        if problems:
            print("\n".join(problems))
            print(f"i18n-check-failed problems={len(problems)}")
            return 1
        print(f"i18n-check-ok keys={len(entries)}")
        return 0
    if problems:
        print("\n".join(problems))
        return 1
    os.makedirs(os.path.dirname(SH_OUT), exist_ok=True)
    os.makedirs(os.path.dirname(GO_OUT), exist_ok=True)
    with open(SH_OUT, "w", encoding="utf-8") as f:
        f.write(shell_text)
    with open(GO_OUT, "w", encoding="utf-8") as f:
        f.write(go_text)
    print(f"i18n-build-ok keys={len(entries)} missing={len(missing)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
