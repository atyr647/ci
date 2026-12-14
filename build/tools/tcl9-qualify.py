#!/usr/bin/env python3
"""tcl9-qualify.py - find (and fix) variable names that Tcl 9 no longer resolves.

Tcl 8.6 looks a relative qualified variable name such as theme::c up in the current namespace (::bar::theme::c) and,
failing that, in the global one (::theme::c). Tcl 9 (TIP 278) looks only in the current namespace: from inside ::bar,
$theme::c(BAR) is "no such variable", `set theme::n 1` is "parent namespace doesn't exist" and `info exists theme::n`
is silently 0. Commands still fall back to the global namespace; variables do not.

This reads Ribbon's Tcl, follows which namespace each line runs in (namespace eval blocks and the namespace of a
proc's name), and reports every variable name `A::...` used where the current namespace has no child A but a
top-level namespace A exists: the names 8.6 found only through the fallback. --fix writes them as ::A::...

    build/tools/tcl9-qualify.py [--fix] [FILE...]      (default: the Tcl under srcpkgs, kit (not kit/poc) and tests)

Exit status: 0 when nothing is left (or all was fixed), 1 when names remain (without --fix).
"""
import os
import re
import sys

ROOTS = ["srcpkgs", "kit", "tests"]
IDENT = r"[A-Za-z_][A-Za-z0-9_]*"

# commands whose next word (after options) is a variable name
VARCMD = re.compile(
    r"(?P<pre>(?:^|[\s\[{;])(?:set|append|lappend|incr|unset(?:\s+-nocomplain)?(?:\s+--)?|vwait|global|"
    r"info\s+exists|array\s+(?:set|get|names|size|exists|unset|statistics|startsearch)|"
    r"dict\s+(?:set|unset|lappend|append|incr|update|with)|upvar(?:\s+#?\d+)?\s+\S+|"
    r"trace\s+(?:add|remove|info)\s+variable|-textvariable|-variable|-listvariable)\s+)"
    r"(?P<name>(?P<head>" + IDENT + r")::)")
DOLLAR = re.compile(r"(?<!\\)(?P<pre>\$\{?)(?P<name>(?P<head>" + IDENT + r")::)")


def is_tcl(path):
    if path.endswith(".tcl") or path.endswith(".test"):
        return True
    if os.path.splitext(path)[1] not in ("",):
        return False
    try:
        with open(path, "rb") as f:
            head = f.read(400).decode("utf-8", "replace")
    except OSError:
        return False
    first = head.split("\n", 1)[0]
    return bool(re.match(r"#!.*\b(tclsh|wish)", first)) or "\nexec tclsh" in head or "\nexec wish" in head


def files(args):
    if args:
        return args
    out = []
    for root in ROOTS:
        for d, dirs, names in os.walk(root):
            if "/poc" in d or d.startswith("kit/poc") or "/golden" in d or d.endswith("fixtures/tcl9-names"):
                continue
            for n in names:
                p = os.path.join(d, n)
                if not os.path.islink(p) and is_tcl(p):
                    out.append(p)
    return sorted(out)


def resolve(cur, name):
    """the absolute namespace for NAME (a namespace path) seen from CUR"""
    if name.startswith("::"):
        return name.rstrip(":") or "::"
    return (cur.rstrip(":") + "::" + name) if cur != "::" else "::" + name


def scan(text):
    """yield (offset, namespace) change points: the namespace each part of TEXT runs in"""
    # a stack of (closing depth, namespace); braces counted as Tcl counts them inside a braced body
    stack = [(-1, "::")]
    depth = 0
    i = 0
    n = len(text)
    pending_at = {}  # the offset of a body's "{" -> the namespace it runs in
    marks = [(0, "::")]
    word_re = re.compile(r"(namespace\s+eval\s+([^\s{}\[\]]+)\s+|proc\s+([^\s{}\[\]]+)\s+)")
    while i < n:
        c = text[i]
        if c == "\\":
            i += 2
            continue
        if depth == 0 and c == "#" and _line_start(text, i):
            # a comment of the file's own script: skipped to its end (inside a braced body Tcl counts its braces)
            j = text.find("\n", i)
            while j != -1 and text[j - 1] == "\\":
                j = text.find("\n", j + 1)
            i = n if j == -1 else j
            continue
        if depth == 0 and c == '"' and (i == 0 or text[i - 1] in " \t\n;"):
            # a quoted word of the file's own script: its braces do not count (but those of a command substituted
            # in it do, and quotes there do not end it)
            i = _skip_quoted(text, i)
            continue
        m = word_re.match(text, i) if c in "np" else None
        if m and (i == 0 or text[i - 1] in " \t\n;[{"):
            cur = stack[-1][1]
            j = m.end()
            if m.group(3):
                j = _skip_word(text, j)  # the argument list
                while j < n and text[j] in " \t":
                    j += 1
            if j < n and text[j] == "{":
                if m.group(2):
                    ns = resolve(cur, m.group(2))
                else:
                    pname = m.group(3)
                    q = pname.rsplit("::", 1)[0] if "::" in pname else None
                    ns = cur if q is None else ("::" if q == "" else resolve(cur, q))
                pending_at[j] = ns
        if c == "{":
            depth += 1
            if i in pending_at:
                stack.append((depth, pending_at[i]))
                marks.append((i, pending_at[i]))
        elif c == "}":
            if len(stack) > 1 and stack[-1][0] == depth:
                stack.pop()
                marks.append((i, stack[-1][1]))
            depth -= 1
        i += 1
    if depth != 0:
        raise ValueError(f"braces do not balance ({depth:+d})")
    return marks


def _skip_word(text, j):
    """the end of the Tcl word at J: a braced word (nested braces counted) or a bare one"""
    n = len(text)
    if j < n and text[j] == "{":
        d = 0
        while j < n:
            if text[j] == "\\":
                j += 2
                continue
            if text[j] == "{":
                d += 1
            elif text[j] == "}":
                d -= 1
                if d == 0:
                    return j + 1
            j += 1
        return j
    while j < n and not text[j].isspace():
        j += 2 if text[j] == "\\" else 1
    return j


def _skip_quoted(text, j):
    """the end of the quoted word that starts at J (its "[...]" parsed as Tcl parses them)"""
    n = len(text)
    j += 1
    while j < n and text[j] != '"':
        if text[j] == "\\":
            j += 2
        elif text[j] == "[":
            j = _skip_script(text, j + 1)
        else:
            j += 1
    return j + 1


def _skip_script(text, j):
    """the offset after the "]" that ends the command substitution whose script starts at J"""
    n = len(text)
    while j < n:
        c = text[j]
        if c == "\\":
            j += 2
        elif c == "]":
            return j + 1
        elif c == "[":
            j = _skip_script(text, j + 1)
        elif c == "{" and (text[j - 1] in " \t\n;["):
            j = _skip_word(text, j)
        elif c == '"' and (text[j - 1] in " \t\n;["):
            j = _skip_quoted(text, j)
        else:
            j += 1
    return j


def _line_start(text, i):
    j = i - 1
    while j >= 0 and text[j] in " \t":
        j -= 1
    return j < 0 or text[j] in "\n;{"


def main(argv):
    fix = "--fix" in argv
    args = [a for a in argv if a != "--fix"]
    paths = files(args)
    texts = {}
    known = set()
    for p in paths:
        try:
            with open(p, encoding="utf-8") as f:
                texts[p] = f.read()
        except (OSError, UnicodeDecodeError):
            continue
        try:
            for _, ns in scan(texts[p]):
                known.add(ns)
        except ValueError as e:
            print(f"{p}: not read: {e}", file=sys.stderr)
            del texts[p]
    # every namespace and its parents
    for ns in list(known):
        parts = ns.strip(":").split("::")
        for k in range(1, len(parts)):
            known.add("::" + "::".join(parts[:k]))
    found = 0
    for p, text in texts.items():
        marks = scan(text)
        edits = []
        for rx in (DOLLAR, VARCMD):
            for m in rx.finditer(text):
                start = m.start("name")
                head = m.group("head")
                # the namespace this spot runs in
                cur = "::"
                for off, ns in marks:
                    if off > start:
                        break
                    cur = ns
                child = resolve(cur, head)
                top = "::" + head
                if child in known or top not in known or cur == "::":
                    continue
                edits.append(start)
        if not edits:
            continue
        edits = sorted(set(edits))
        found += len(edits)
        for e in edits:
            line = text.count("\n", 0, e) + 1
            if not fix:
                ln = text.split("\n")[line - 1].strip()
                print(f"{p}:{line}: {ln[:140]}")
        if fix:
            for e in reversed(edits):
                text = text[:e] + "::" + text[e:]
            with open(p, "w", encoding="utf-8") as f:
                f.write(text)
            print(f"{p}: {len(edits)} names qualified")
    if found and not fix:
        print(f"{found} variable names that Tcl 9 does not find (relative names 8.6 found in the global namespace)",
              file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
