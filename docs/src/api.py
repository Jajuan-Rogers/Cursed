"""Reads the hover docs (LuaCATS comments) of Cursed, which are also the reference of the guide."""
import re
from pathlib import Path

SOURCES = ["cursed/types/*.lua", "cursed/graphics.lua", "cursed/keyboard.lua", "cursed/mouse.lua",
           "cursed/timer.lua", "cursed/window.lua", "cursed/event.lua", "cursed/gui_api.lua",
           "cursed/lib/*.lua"]


def read_type(text):
    """Splits "fun(a: b): c  words" into the type and the words after it."""
    depth, i, quote = 0, 0, None
    while i < len(text):
        c = text[i]
        if quote:
            quote = None if c == quote else quote
        elif c in "\"'`":
            quote = c
        elif c in "([{<":
            depth += 1
        elif c in ")]}>":
            depth -= 1
        elif c == " " and depth == 0:
            before, after = text[:i].rstrip(), text[i:].lstrip()
            if not (before.endswith((":", ",", "|")) or after.startswith("|")):
                return before, after
        i += 1
    return text.strip(), ""


def split_top(text, separator=","):
    parts, depth, last, quote = [], 0, 0, None
    for i, c in enumerate(text):
        if quote:
            quote = None if c == quote else quote
        elif c in "\"'`":
            quote = c
        elif c in "([{<":
            depth += 1
        elif c in ")]}>":
            depth -= 1
        elif c == separator and depth == 0:
            parts.append(text[last:i].strip())
            last = i + 1
    parts.append(text[last:].strip())
    return [part for part in parts if part]


def parse_fun(text):
    """Returns the parameters and results of a fun(...) type, or None for other types."""
    if not text.startswith("fun("):
        return None
    depth = 0
    for i, c in enumerate(text):
        depth += (c in "([{") - (c in ")]}")
        if depth == 0 and c == ")":
            break
    params = []
    for part in split_top(text[4:i]):
        name, _, kind = part.partition(":")
        name = name.strip()
        params.append({"name": name.rstrip("?"), "opt": name.endswith("?"), "type": kind.strip(), "doc": ""})
    rest = text[i + 1:].lstrip()
    returns = []
    if rest.startswith(":"):
        rest = rest[1:].strip()
        if rest.startswith("(") and rest.endswith(")"):
            rest = rest[1:-1]
        returns = [{"type": part, "name": "", "doc": ""} for part in split_top(rest)]
    return params, returns


def function(name, doc, params, returns, sep="."):
    return {"kind": "function", "name": name, "doc": doc, "params": params, "returns": returns,
            "overloads": [], "sep": sep}


class Api:
    def __init__(self, root):
        self.classes, self.aliases = {}, {}
        for pattern in SOURCES:
            for path in sorted(Path(root).glob(pattern)):
                self.read(path.read_text())

    def cls(self, name):
        return self.classes.setdefault(name, {"name": name, "doc": "", "parents": [], "items": [], "overloads": []})

    def add(self, cls, item):
        for old in cls["items"]:
            if old["name"] == item["name"]:
                if item["kind"] == "function" and old["kind"] == "function":
                    old["overloads"].append((item["params"], item["returns"]))
                return
        cls["items"].append(item)

    def read(self, text):
        doc, params, returns, overloads = [], [], [], []
        current, variables, alias = None, {}, None

        def reset():
            doc.clear(), params.clear(), returns.clear(), overloads.clear()

        for line in text.split("\n"):
            comment = re.match(r"^---(?!-{6})(.*)$", line)
            if not comment:
                alias = None
                table = re.match(r"^local (\w+) = ", line)
                if table and current:
                    variables.setdefault(table.group(1), current)
                define = re.match(r"^function (\w+)([.:])(\w+)\(", line)
                if define and doc and define.group(1) in variables and not define.group(3).startswith("_"):
                    item = function(define.group(3), "\n".join(doc).strip(), list(params), list(returns),
                                    define.group(2))
                    item["overloads"] = list(overloads)
                    self.add(self.cls(variables[define.group(1)]), item)
                reset()
                continue
            body = comment.group(1)
            tag = re.match(r"^@(\w+)\s*(.*)$", body)
            if alias and re.match(r"^\|", body):
                self.aliases[alias]["type"] += body.strip()
                continue
            if not tag:
                doc.append(body)
                continue
            kind, rest = tag.groups()
            if kind == "class":
                match = re.match(r"^(?:\(exact\)\s*)?([\w.]+)(?:<[^>]*>)?\s*(?::\s*(.*))?$", rest)
                cls = self.cls(match.group(1))
                if doc:
                    cls["doc"] = cls["doc"] or "\n".join(doc).strip()
                if match.group(2):
                    cls["parents"] = [p.strip() for p in match.group(2).split(",")]
                current = match.group(1)
                reset()
            elif kind == "alias":
                name, _, value = rest.partition(" ")
                self.aliases[name] = {"name": name, "type": value.strip(), "doc": "\n".join(doc).strip()}
                alias = name
                reset()
            elif kind == "field" and current:
                match = re.match(r"^(\[[^\]]+\]|\w+)(\??)\s+(.*)$", rest)
                value, words = read_type(match.group(3))
                text_ = "\n".join(doc).strip()
                text_ = text_ + ("\n\n" if text_ and words else "") + words
                call = parse_fun(value)
                callback = match.group(2) == "?"
                if call and not callback:
                    item_params = call[0]
                    sep = "."
                    if item_params and item_params[0]["name"] == "self":
                        item_params, sep = item_params[1:], ":"
                    self.add(self.cls(current), function(match.group(1), text_, item_params, call[1], sep))
                else:
                    self.add(self.cls(current), {"kind": "callback" if call else "field", "name": match.group(1),
                                                 "opt": callback, "type": value, "doc": text_, "call": call})
                reset()
            elif kind == "param":
                match = re.match(r"^([\w.]+)(\??)\s+(.*)$", rest)
                value, words = read_type(match.group(3))
                params.append({"name": match.group(1), "opt": match.group(2) == "?", "type": value, "doc": words})
            elif kind == "return":
                value, words = read_type(rest)
                name = re.match(r"^([a-z_][\w]*)(\s+|$)(.*)$", words)
                returns.append({"type": value, "name": name.group(1) if name else "",
                                "doc": name.group(3) if name else words.lstrip("# ")})
            elif kind == "overload":
                call = parse_fun(rest)
                if call and current and not params and not returns:
                    self.cls(current)["overloads"].append(call)
                if call:
                    overloads.append(call)

    def members(self, name, kinds, inherited=True):
        """The items of a class and, for tables of options, those of the classes it is based on."""
        cls = self.classes[name]
        items = [item for item in cls["items"] if item["kind"] in kinds]
        if inherited:
            names = {item["name"] for item in items}
            for parent in cls["parents"]:
                if parent in self.classes:
                    items += [i for i in self.members(parent, kinds) if i["name"] not in names]
        return items
