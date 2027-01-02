#!/usr/bin/env python3
"""Builds docs/index.html. Run `make docs` in the root of the repository.

- docs/src/content/*.md    the text, one file per page, in the order of their names
- docs/src/examples/*.lua  the examples; record.lua runs them and keeps what they show
- docs/src/helpers.lua     the examples of tui.str, tui.tbl and so on, which are run as well
- cursed/types, cursed/*   the hover docs, which are the reference
- docs/src/page.html, style.css, app.js
"""
import base64
import html
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib
from collections import Counter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from api import Api  # noqa: E402

SRC = Path(__file__).resolve().parent
ROOT = SRC.parent.parent
LUAJIT = os.environ.get("LUAJIT", "luajit")
esc = html.escape
api = Api(ROOT)
problems = []

GROUPS = ["Start", "Learn", "Widgets", "Charts and media", "Cookbook", "Lua helpers", "Reference"]


# Recording ------------------------------------------------------------------------------------------

def lua(script, *args, env=None):
    result = subprocess.run([LUAJIT, f"docs/src/{script}", *map(str, args)], cwd=ROOT, text=True,
                            capture_output=True, timeout=300, env={**os.environ, **(env or {})})
    if result.returncode:
        sys.exit(f"{script} {' '.join(map(str, args))}\n{result.stdout}{result.stderr}")


def png(width, height, rgba):
    rows = b"".join(b"\0" + rgba[y * width * 4:(y + 1) * width * 4] for y in range(height))

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b""))


def record_all():
    with tempfile.TemporaryDirectory() as tmp:
        shutil.copytree(SRC / "assets" / "demo", f"{tmp}/demo")
        lua("record_helpers.lua", f"{tmp}/helpers.json", f"{tmp}/demo")
        lua("dump_tables.lua", f"{tmp}/tables.json")
        lua("record.lua", f"{tmp}/demos.json", *record_only, env={"CURSED_DOCS_TMP": tmp})
        demos, helpers, tables = (json.loads(Path(f"{tmp}/{name}.json").read_text())
                                  for name in ("demos", "helpers", "tables"))
        for demo in demos.values():
            demo["pixels"] = [
                "data:image/png;base64," + base64.b64encode(
                    png(p["w"], p["h"], Path(p["path"]).read_bytes())).decode()
                for p in demo["pixels"]]
        return demos, helpers, tables


# Names of the API, for links and the hints that pop up over code ---------------------------------------

links = {}      # "tui.list" or "Cursed.List:select" -> address, signature, summary
type_page = {}  # "Cursed.List" -> address
WIDGETS = {"progress": "Cursed.Progress", "console": "Cursed.LogPane"}
for item in api.classes["Cursed"]["items"]:
    if item["kind"] == "function" and item["returns"] and item["returns"][0]["type"].startswith("Cursed."):
        WIDGETS.setdefault(item["name"], item["returns"][0]["type"].rstrip("?"))
WIDGETS["image"] = "Cursed.Image"
MODULES = {"graphics": "Cursed.Graphics", "keyboard": "Cursed.Keyboard", "mouse": "Cursed.Mouse",
           "timer": "Cursed.Timer", "window": "Cursed.Window", "event": "Cursed.EventModule",
           "gui": "Cursed.GuiModule", "str": "Cursed.StrModule", "tbl": "Cursed.TblModule",
           "math": "Cursed.MathModule", "date": "Cursed.DateModule", "fs": "Cursed.FsModule",
           "json": "Cursed.JsonModule", "process": "Cursed.ProcessModule"}
SHORT = set(re.findall(r"^TUI\.(\w+) = Graphics\.\w+", (ROOT / "cursed/init.lua").read_text(), re.M))


def plain(text):
    text = re.sub(r"```.*?```", "", text, flags=re.S)
    return re.sub(r"\s+", " ", re.sub(r"[`*]", "", text)).strip()


def summary(doc):
    first = plain(doc.split("\n\n")[0].split("\n- ")[0])
    return first if len(first) < 220 else first[:217] + "..."


def short_type(text):
    return re.sub(r"\bCursed\.(Raw\.)?", "", text)


def signature(item, prefix=""):
    if item["kind"] == "field":
        return prefix + item["name"]
    call = item.get("call")
    params = call[0][1:] if call and call[0] and call[0][0]["name"] == "self" else call[0] if call else item["params"]
    inside = ", ".join(p["name"] + ("?" if p["opt"] else "") for p in params)
    returns = call[1] if call else item["returns"]
    names = [r["name"] or short_type(r["type"]) for r in returns]
    return f"{prefix}{item['name']}({inside})" + (" → " + ", ".join(names) if names else "")


def slug(text):
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")


def heading(text):
    """Splits "Title {#anchor}"."""
    title, _, anchor = text.partition(" {#")
    return title, anchor.rstrip("}") or slug(title)


# Lua, in color and with links ----------------------------------------------------------------------

KEYWORDS = set("and break do else elseif end false for function goto if in local nil not or repeat return "
               "then true until while".split())
TOKEN = re.compile(r"(?P<com>--\[\[.*?\]\]|--[^\n]*)|(?P<str>\"(?:\\.|[^\"\\\n])*\"|'(?:\\.|[^'\\\n])*'|\[\[.*?\]\])"
                   r"|(?P<num>\b0x[0-9a-fA-F]+|\b\d+\.?\d*(?:e[+-]?\d+)?)"
                   r"|(?P<name>[A-Za-z_]\w*(?:[.:][A-Za-z_]\w*)*)|(?P<other>.)", re.S)


def highlight(code):
    classes = {m.group(1): WIDGETS.get(m.group(2)) for m in re.finditer(r"(\w+) *= *tui\.(\w+)[({.]", code)}
    out = []

    def linked(text, key, shown=None):
        entry = links.get(key)
        if not entry:
            return None
        used_links.add(key)
        return f'<a class="api" href="#{entry[0]}" data-api="{esc(key)}">{esc(shown or text)}</a>'

    def name(text, calls):
        if text in KEYWORDS:
            return f'<i class="k">{text}</i>'
        if text == "self":
            return f'<i class="k">{text}</i>'
        parts = re.split(r"([.:])", text)
        if text.startswith("tui."):
            for size in (len(parts), 5, 3):
                key = "".join(parts[:size])
                link = linked(key, key)
                if link:
                    return link + esc("".join(parts[size:]))
        elif len(parts) == 3 and classes.get(parts[0]):
            link = linked(text, f"{classes[parts[0]]}:{parts[2]}")
            if link:
                return link
        elif parts[0] == "painter" and len(parts) == 3:
            link = linked(text, f"Cursed.Painter:{parts[2]}")
            if link:
                return link
        elif parts[0] == "g" and len(parts) == 3:
            link = linked(text, f"Cursed.DrawContext:{parts[2]}")
            if link:
                return link
        if calls:
            return esc("".join(parts[:-1])) + f'<i class="f">{esc(parts[-1])}</i>'
        return esc(text)

    for m in TOKEN.finditer(code):
        kind, text = m.lastgroup, m.group(0)
        if kind == "name":
            out.append(name(text, code[m.end():m.end() + 1] in "({\""))
        elif kind == "other":
            out.append(esc(text))
        elif kind == "str" and re.fullmatch(r"\"#[0-9a-fA-F]{3,8}\"", text):
            out.append(f'<i class="s"><i class="sw" style="--c:{text[1:-1]}"></i>{esc(text)}</i>')
        else:
            out.append(f'<i class="{kind[0]}">{esc(text)}</i>')
    return "".join(out)


def code_block(code, name="", lang="lua", full=None, extra=""):
    body = highlight(code) if lang == "lua" else esc(code)
    label = esc(name) if name else {"lua": "Lua", "sh": "Shell", "json": "JSON"}.get(lang, lang)
    wrap = '<button type="button" class="copy" data-copy="full">Copy as program</button>' if full else ""
    long = " long" if code.count("\n") > 44 else ""
    more = '<button type="button" class="more">Show all of it</button>' if long else ""
    return (f'<div class="code{long}"><div class="bar"><span>{label}</span>{extra}{wrap}'
            f'<button type="button" class="copy" data-copy="code">Copy</button></div>'
            f'<pre tabindex="0"><code>{body}</code></pre>{more}</div>')


# Recordings ----------------------------------------------------------------------------------------

used_demos, used_links = set(), set()


def screen(name, at=""):
    """`at` is for small pictures: keys to press first, or a time in seconds."""
    demo = demos[name]
    if at and demo.get("inputs"):
        state = 0
        for key in at.split():
            state = demo["edges"][state][demo["inputs"].index(key)]
        at = str(state)
    used_demos.add(name)
    kind = "explore" if demo.get("inputs") else "play" if len(demo["frames"]) > 1 else "still"
    width = demo["cols"] * 9
    ratio = f"{demo['cols'] * 9}/{demo['rows'] * 20}"
    return (f'<div class="term {kind}" data-demo="{name}"{f' data-at="{at}"' if at else ""} style="--w:{width}px;--r:{ratio}">'
            f'<canvas role="img"></canvas></div>')


def file_name(name):
    return "watchlist.lua" if re.match(r"start-\d", name) else re.sub(r"^(w|app|start)-", "", name) + ".lua"


def demo_block(name, options=""):
    demo = demos.get(name)
    if not demo:
        problems.append(f"no example {name}")
        return ""
    small = demo["cols"] <= 46 and demo["code"].count("\n") < 32 and "stack" not in options
    lines = demo["code"].split("\n")
    small = small and max(map(len, lines)) <= 50
    full = demo["full"] if demo.get("wrap") else None
    code = "" if "nocode" in options else code_block(demo["code"], "inside tui.draw" if full else file_name(name), full=full)
    return f'<figure class="demo{" side" if small and code else ""}">{screen(name)}{code}</figure>'


def compare_block(entries):
    tabs, panes = [], []
    for i, entry in enumerate(entries):
        name, _, title = entry.partition("=")
        tabs.append(f'<button type="button" role="tab" aria-selected="{str(i == 0).lower()}">{esc(title)}</button>')
        panes.append(f'<div role="tabpanel"{"" if i == 0 else " hidden"}>{screen(name)}</div>')
    return f'<figure class="demo compare"><div role="tablist">{"".join(tabs)}</div>{"".join(panes)}</figure>'


# Text ----------------------------------------------------------------------------------------------

def inline(text):
    spots = []

    def keep(value):
        spots.append(value)
        return f"\0{len(spots) - 1}\0"

    def code(m):
        text_ = m.group(1)
        key = re.sub(r"\(.*$", "", text_)
        if key in links:
            used_links.add(key)
            return keep(f'<a class="api" href="#{links[key][0]}" data-api="{esc(key)}"><code>{esc(text_)}</code></a>')
        return keep(f"<code>{esc(text_)}</code>")
    text = re.sub(r"`([^`]+)`", code, text)
    text = esc(text, quote=False)
    text = re.sub(r"\[\[([^\]]+)\]\]", lambda m: keep("".join(f"<kbd>{esc(k)}</kbd>" for k in m.group(1).split("+"))), text)
    text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"\[([^\]]+)\]\(([^)]+)\)", r'<a href="\2">\1</a>', text)
    while "\0" in text:
        text = re.sub("\0(\\d+)\0", lambda m: spots[int(m.group(1))], text)
    return text


def markdown(text, page=None, in_code=False):
    """The part of Markdown that the texts and the hover docs use."""
    out, lines, i = [], text.split("\n"), 0
    while i < len(lines):
        line = lines[i]
        if not line.strip():
            i += 1
        elif line.startswith("```"):
            lang, body = line[3:].strip() or "text", []
            i += 1
            while not lines[i].startswith("```"):
                body.append(lines[i])
                i += 1
            i += 1
            out.append(code_block("\n".join(body), lang=lang))
        elif line.startswith("<"):  # HTML, up to the next empty line
            while i < len(lines) and lines[i].strip():
                out.append(lines[i])
                i += 1
        elif line.startswith("::"):
            out.append(directive(line[2:].strip(), page))
            i += 1
        elif re.match(r"^#{2,3} ", line):
            level, title = line.split(" ", 1)
            title, anchor = heading(title)
            tag = "h" + str(len(level))
            ident = f"{page['id']}/{anchor}"
            page["toc"].append((len(level), ident, plain(title)))
            out.append(f'<{tag} id="{ident}">{inline(title)}<a class="hash" href="#{ident}" aria-label="Link to this part">#</a></{tag}>')
            i += 1
        elif line.startswith("> "):
            body = []
            while i < len(lines) and lines[i].startswith(">"):
                body.append(lines[i][1:].strip())
                i += 1
            kind, _, words = "\n".join(body).partition(":")
            kinds = {"tip": "Tip", "note": "Note", "careful": "Careful"}
            out.append(f'<aside class="{kind}"><b>{kinds[kind]}</b>{markdown(words.strip(), page)}</aside>')
        elif line.startswith("|"):
            rows = []
            while i < len(lines) and lines[i].startswith("|"):
                rows.append([c.strip().replace("\1", "|") for c in
                             lines[i].replace("\\|", "\1").strip().strip("|").split("|")])
                i += 1
            head = "".join(f"<th>{inline(c)}</th>" for c in rows[0])
            head = f"<thead><tr>{head}</tr></thead>" if any(rows[0]) else ""
            body = "".join("<tr>" + "".join(f"<td>{inline(c)}</td>" for c in row) + "</tr>" for row in rows[2:])
            out.append(f'<div class="scroll"><table>{head}<tbody>{body}</tbody></table></div>')
        elif re.match(r"^(- |\d+\. )", line):
            ordered, items = not line.startswith("- "), []
            while i < len(lines) and (re.match(r"^(- |\d+\. )", lines[i]) or lines[i].startswith("  ") and lines[i].strip()):
                start = re.match(r"^(- |\d+\. )(.*)", lines[i])
                if start:
                    items.append(start.group(2))
                else:
                    items[-1] += " " + lines[i].strip()
                i += 1
            tag = "ol" if ordered else "ul"
            out.append(f"<{tag}>" + "".join(f"<li>{inline(item)}</li>" for item in items) + f"</{tag}>")
        else:
            body = []
            while i < len(lines) and lines[i].strip() and not re.match(r"^(```|::|#{2,3} |> |\||- |\d+\. )", lines[i]):
                body.append(lines[i].strip())
                i += 1
            out.append(f"<p>{inline(' '.join(body))}</p>")
    return "\n".join(out)


# Reference -----------------------------------------------------------------------------------------

def type_html(text):
    def link(m):
        name = m.group(0)
        shown = short_type(name)
        if name in type_page:
            return f'<a href="#{type_page[name]}">{shown}</a>'
        alias = api.aliases.get(name)
        if alias and len(alias["type"]) < 130 and name != "Cursed.Widget":
            return f'<span class="alias" data-tip="{esc(short_type(alias["type"]).replace("|", " | "))}" tabindex="0">{shown}</span>'
        return shown
    return re.sub(r"Cursed\.[\w.]+", link, esc(text, quote=False)).replace("|", "<wbr>|")


def params_html(params):
    if not any(p["doc"] or p["type"] not in ("number", "string", "integer", "boolean") for p in params):
        params = [p for p in params]
    rows = "".join(f'<tr><td><code>{esc(p["name"])}</code>{"<small>optional</small>" if p["opt"] else ""}</td>'
                   f'<td class="type">{type_html(p["type"])}</td><td>{inline(p["doc"])}</td></tr>'
                   for p in params if p["name"] != "...: nil")
    return f'<div class="scroll"><table class="params"><tbody>{rows}</tbody></table></div>' if rows else ""


def results_html(key):
    rows = []
    for example in helpers.get(key, []):
        shown = []
        for value in example["result"]:
            if isinstance(value, dict):
                shown.append(f'<pre class="printed">{esc(value["text"].rstrip())}</pre>')
            else:
                shown.append(f"<code>{highlight(value)}</code>")
        rows.append(f'<div class="eval"><pre><code>{highlight(example["code"])}</code></pre>'
                    f'<div class="result">{"".join(shown)}</div></div>')
    return "".join(rows)


def function_html(item, prefix, ident, key=None, demo=None):
    call = item.get("call")
    params = call[0] if call else item["params"]
    if call and params and params[0]["name"] == "self":
        params = params[1:]
    returns = call[1] if call else item["returns"]
    doc = item["doc"]
    evaluated = results_html(key) if key else ""
    if evaluated and "-->" in doc:
        doc = re.sub(r"```lua\n(?:(?!```).)*?-->.*?```", "", doc, flags=re.S)
    body = markdown(doc)
    ways = ""
    extra = [o for o in item.get("overloads", [])]
    if extra and len(extra) < 5:
        ways = "".join(f'<li><code>{esc(prefix + item["name"])}({esc(", ".join(p["name"] + ("?" if p["opt"] else "") for p in (o[0][1:] if o[0] and o[0][0]["name"] == "self" else o[0])))})</code></li>'
                       for o in extra)
        ways = f'<p class="label">Also</p><ul class="ways">{ways}</ul>'
    result = ""
    if returns and not (len(returns) == 1 and returns[0]["type"] in ("nil",)):
        result = '<p class="returns"><span class="label">Returns</span> ' + ", ".join(
            (f'<code>{esc(r["name"])}</code> ' if r["name"] else "") + f'<span class="type">{type_html(r["type"])}</span>'
            + (f' <span class="muted">{inline(r["doc"])}</span>' if r["doc"] else "") for r in returns) + "</p>"
    picture = demo_block(demo) if demo else ""
    tag = ' <span class="set">you set this</span>' if item["kind"] == "callback" else ""
    head = ", ".join(f'<span>{esc(p["name"])}{"<i>?</i>" if p["opt"] else ""}</span>' for p in params)
    return (f'<section class="fn" id="{ident}"><h4><code><b>{esc(prefix)}</b>{esc(item["name"])}({head})</code>{tag}'
            f'<a class="hash" href="#{ident}" aria-label="Link to this part">#</a></h4>{body}{params_html(params)}{ways}{result}{evaluated}{picture}</section>')


def fields_html(items, page, owner, required=True):
    rows = []
    for item in items:
        ident = f"{page['id']}/{slug(owner.split('.')[-1])}-{slug(item['name'])}"
        name = item["name"].strip("[]")
        need = '<small class="need">needed</small>' if required and not item.get("opt", True) and item["kind"] != "function" else ""
        kind = item.get("type") or signature(item)
        if required and not owner.startswith("Cursed.Raw"):
            page["options"].append([name, ident, page["nav"], summary(item["doc"])])
        rows.append(f'<tr id="{ident}"><td><code>{esc(name)}</code>{need}</td><td class="type">{type_html(kind)}</td>'
                    f'<td>{markdown(item["doc"])}</td></tr>')
    return f'<div class="scroll"><table class="options"><thead><tr><th>Name</th><th>Type</th><th>What it does</th></tr></thead><tbody>{"".join(rows)}</tbody></table></div>'


INTERNAL = {"handle_key", "handle_mouse", "handle_wheel", "handle_drag", "handle_release", "handle_hover",
            "handle_paste", "render", "begin", "finish"}


def register(page, name, prefix, sep_key):
    """Remembers where each function of a class is, so that code can link to it."""
    for item in api.members(name, ("function", "callback", "field"), inherited=False):
        ident = f"{page['id']}/{slug(prefix + item['name'])}"
        if item["kind"] == "field":
            ident = page["id"]
        sep = item.get("sep", ":")
        shown = signature(item, prefix)
        entry = (ident, shown, summary(item["doc"]))
        links.setdefault(sep_key + item["name"], entry)
        if prefix == "tui.graphics." and item["name"] in SHORT:
            links.setdefault("tui." + item["name"], (ident, signature(item, "tui."), entry[2]))
        if item["kind"] != "field":
            page["functions"].append((item["name"], ident, shown, entry[2]))


def directive(text, page):
    command, _, rest = text.partition(" ")
    args = rest.split()
    if command == "demo":
        return demo_block(args[0], " ".join(args[1:]))
    if command == "hero":
        return f'<figure class="hero">{screen(args[0])}</figure>'
    if command == "code":
        return code_block(demos[args[0]]["code"], f"{args[0]}.lua")
    if command == "compare":
        return compare_block([a.replace("_", " ") for a in args])
    if command == "options":
        return fields_html(api.members(args[0], ("field", "callback", "function")), page, args[0], "values" not in args)
    if command == "create":
        item = next(i for i in api.classes["Cursed"]["items"] if i["name"] == args[0])
        return function_html({**item, "doc": item["doc"]}, "tui.", f"{page['id']}/tui-{slug(args[0])}")
    if command == "callbacks":
        return "".join(function_html(i, "tui.", f"{page['id']}/tui-{slug(i['name'])}")
                       for i in api.members("Cursed", ("callback",), inherited=False))
    if command == "functions":  # of tui itself: ::functions run quit
        return "".join(function_html(i, "tui.", f"{page['id']}/tui-{slug(i['name'])}")
                       for i in api.classes["Cursed"]["items"] if i["name"] in args)
    if command == "class":      # ::class Cursed.List list:
        name, prefix = args[0], args[1]
        items = api.members(name, ("function", "callback"), inherited=False)
        main = [i for i in items if i["name"] not in INTERNAL]
        rest_ = [i for i in items if i["name"] in INTERNAL]
        out = "".join(function_html(i, prefix, f"{page['id']}/{slug(prefix + i['name'])}") for i in main)
        fields = api.members(name, ("field",), inherited=False)
        if fields:
            out = fields_html(fields, page, name, required=False) + out
        if rest_:
            out += ('<details class="inner"><summary>For apps that handle input themselves</summary>'
                    "<p><code>tui.graphics.draw</code> calls these for you. You need them with "
                    "<code>tui.run({ draw = ... })</code>, or to pass on a key from somewhere else.</p>"
                    + "".join(function_html(i, prefix, f"{page['id']}/{slug(prefix + i['name'])}") for i in rest_)
                    + "</details>")
        return out
    if command == "module":     # ::module str
        name = args[0]
        out = []
        for item in api.members(MODULES[name], ("function",), inherited=False):
            demo = f"g-{item['name']}" if name == "graphics" and f"g-{item['name']}" in demos else None
            out.append(function_html(item, f"tui.{name}.", f"{page['id']}/{slug(f'tui.{name}.' + item['name'])}",
                                     f"{name}.{item['name']}", demo))
        return "".join(out)
    if command == "index":
        return '<ul class="index">' + "".join(
            f'<li><a href="#{ident}">{esc(name)}</a><span>{esc(text_)}</span></li>'
            for name, ident, _, text_ in page["functions"]) + "</ul>"
    if command == "gallery":
        cards = []
        for other in pages:
            if other["group"] in ("Widgets", "Charts and media") and other.get("thumb"):
                cards.append(f'<a class="tile" href="#{other["id"]}">{screen(*other["thumb"].split(" ", 1))}'
                             f'<b>{esc(other["nav"])}</b><span>{inline_plain(other["lead"])}</span></a>')
        return f'<div class="gallery">{"".join(cards)}</div>'
    if command == "apps":
        cards = []
        for other in pages:
            if other["group"] == "Cookbook" and other.get("thumb"):
                cards.append(f'<a class="tile" href="#{other["id"]}">{screen(*other["thumb"].split(" ", 1))}'
                             f'<b>{esc(other["nav"])}</b><span>{inline_plain(other["lead"])}</span></a>')
        return f'<div class="gallery wide">{"".join(cards)}</div>'
    if command == "colors":
        return '<div class="swatches">' + "".join(
            f'<button type="button" data-name="{name}" style="--c:#{packed & 0xffffff:06x}"><i></i>{name}</button>'
            for name, packed in tables["colors"] if packed & 0x2000000) + "</div>"
    if command == "raw":        # ::raw Cursed.Raw.Layout Cursed.Raw.Constraint
        out = []
        for name in args:
            cls = api.classes[name]
            title = short_type(name)
            title = {"FrameClass": "Frame", "VtScreenClass": "VtScreen", "ProgressModule": "Progress"}.get(title, title)
            ident = f"{page['id']}/{slug(name)}"
            body = markdown(cls["doc"]) if cls["doc"] else ""
            fields = api.members(name, ("field", "callback"), inherited=False)
            if fields:
                body += fields_html(fields, page, name, required=False)
            for item in api.members(name, ("function",), inherited=False):
                body += function_html(item, title + item["sep"], f"{ident}-{slug(item['name'])}")
            out.append(f'<details class="class" id="{ident}"><summary><code>{esc(title)}</code><span>{esc(summary(cls["doc"]))}</span></summary>{body}</details>')
        return "".join(out)
    problems.append(f"unknown directive {command}")
    return ""


def inline_plain(text):
    return esc(plain(text))


# Pages ---------------------------------------------------------------------------------------------

def read_pages():
    result = []
    for path in sorted((SRC / "content").glob("*.md")):
        head, _, body = path.read_text().partition("\n---\n")
        page = {"toc": [], "functions": [], "options": [], "body": body, "path": path.name}
        for line in head.split("\n"):
            key, _, value = line.partition(":")
            page[key.strip()] = value.strip()
        page.setdefault("nav", page["title"])
        result.append(page)
    result.sort(key=lambda p: GROUPS.index(p["group"]))
    return result


def collect_links():
    for page in pages:
        for line in page["body"].split("\n"):
            if not line.startswith("::"):
                continue
            command, *args = line[2:].split()
            if command == "module":
                register(page, MODULES[args[0]], f"tui.{args[0]}.", f"tui.{args[0]}.")
                type_page.setdefault(MODULES[args[0]], page["id"])
            elif command == "class":
                register(page, args[0], args[1], args[0] + ":")
                type_page.setdefault(args[0], page["id"])
            elif command == "options":
                before = re.findall(r"^#{2,3} (.+)$", page["body"].split(line)[0], re.M)
                anchor = heading(before[-1])[1] if before else ""
                type_page.setdefault(args[0], f"{page['id']}/{anchor}" if anchor else page["id"])
            elif command in ("create", "functions", "callbacks"):
                for item in api.classes["Cursed"]["items"]:
                    if item["name"] in args or command == "callbacks" and item["kind"] == "callback":
                        ident = f"{page['id']}/tui-{slug(item['name'])}"
                        links.setdefault("tui." + item["name"], (ident, signature(item, "tui."), summary(item["doc"])))
                        page["functions"].append((item["name"], ident, signature(item, "tui."), summary(item["doc"])))
            elif command == "raw":
                for name in args:
                    ident = f"{page['id']}/{slug(name)}"
                    type_page.setdefault(name, ident)
                    title = short_type(name)
                    links.setdefault("tui." + title, (ident, title, summary(api.classes[name]["doc"])))
                    for item in api.members(name, ("function",), inherited=False):
                        shown = signature(item, title + item["sep"])
                        page["functions"].append((f"{title}{item['sep']}{item['name']}", f"{ident}-{slug(item['name'])}", shown, summary(item["doc"])))


def render():
    nav, articles, search = [], [], []
    for group in GROUPS:
        members = [p for p in pages if p["group"] == group]
        if not members:
            continue
        nav.append(f'<details open><summary>{esc(group)}</summary><ul>' + "".join(
            f'<li><a href="#{p["id"]}">{esc(p["nav"])}</a></li>' for p in members) + "</ul></details>")
    for i, page in enumerate(pages):
        body = markdown(page["body"], page)
        head = "" if page.get("bare") else (
            f'<header class="head"><p class="eyebrow">{esc(page["group"])}</p><h1 id="{page["id"]}/top">{inline(page["title"])}</h1>'
            f'<p class="lead">{inline(page["lead"])}</p></header>')
        steps = []
        if i > 0:
            steps.append(f'<a class="prev" href="#{pages[i - 1]["id"]}"><small>Previous</small>{esc(pages[i - 1]["nav"])}</a>')
        if i + 1 < len(pages):
            steps.append(f'<a class="next" href="#{pages[i + 1]["id"]}"><small>Next</small>{esc(pages[i + 1]["nav"])}</a>')
        toc = "".join(f'<li class="l{level}"><a href="#{ident}">{esc(title)}</a></li>' for level, ident, title in page["toc"])
        aside = f'<nav class="toc" aria-label="On this page"><p>On this page</p><ul>{toc}</ul></nav>' if len(page["toc"]) > 1 else ""
        articles.append(f'<article id="{page["id"]}" data-title="{esc(plain(page["title"]))}"{" class=" + chr(34) + "bare" + chr(34) if page.get("bare") else ""}>'
                        f'<div class="body">{head}{body}<nav class="steps" aria-label="More pages">{"".join(steps)}</nav></div>{aside}</article>')
        words = re.sub(r"^(::.*|---.*)$|[<>][^>]*>|\]\([^)]*\)|[#|\[\]]", " ", page["body"], flags=re.M)
        search.append([page["nav"], page["id"], page["group"], plain(page["lead"]),
                       " ".join(sorted(set(re.findall(r"[a-z][a-z_]{2,}", plain(words).lower()))))])
        for _, ident, title in page["toc"]:
            search.append([title, ident, page["nav"], ""])
        search.extend(page["options"])
        seen = set()
        for _, ident, shown, text in page["functions"]:
            if ident not in seen:
                seen.add(ident)
                search.append([shown, ident, "API", text])
    return nav, articles, search


def pack(value):
    data = json.dumps(value, ensure_ascii=False, separators=(",", ":")).encode()
    squeeze = zlib.compressobj(9, zlib.DEFLATED, -15)
    return base64.b64encode(squeeze.compress(data) + squeeze.flush()).decode()


def check_links(page_html):
    ids = re.findall(r'\bid="([^"]+)"', page_html)
    for double in [i for i, count in Counter(ids).items() if count > 1]:
        problems.append(f"id used twice: {double}")
    known = set(ids)
    for target in set(re.findall(r'href="#([^"]+)"', page_html)):
        if target not in known:
            problems.append(f"link to nowhere: #{target}")


def main():
    nav, articles, search = render()
    unused = [n for n in demos if n not in used_demos]
    if unused:
        problems.append("examples on no page: " + " ".join(unused))
    shown = {name: {k: demo[k] for k in ("cols", "rows", "styles", "lines", "frames", "labels", "length", "inputs",
                                         "edges", "pixels") if demo.get(k)}
             for name, demo in demos.items() if name in used_demos}
    data = {"demos": shown, "octants": tables["octants"], "search": search,
            "api": {key: links[key] for key in sorted(used_links)}}
    fonts = "".join(
        f"@font-face{{font-family:'{family}';src:url(data:font/woff2;base64,{base64.b64encode((SRC / 'assets' / file).read_bytes()).decode()}) format('woff2');font-weight:{weight};font-display:swap}}\n"
        for family, file, weight in (("Atkinson", "atkinson-next.woff2", "200 800"), ("JetBrains", "jetbrains-mono.woff2", "100 800")))
    page = (SRC / "page.html").read_text()
    values = {"STYLE": fonts + (SRC / "style.css").read_text(), "NAV": "\n".join(nav),
              "ARTICLES": "\n".join(articles), "DATA": pack(data), "SCRIPT": (SRC / "app.js").read_text(),
              "VERSION": tables["version"]}
    page = re.sub(r"\{\{(\w+)\}\}", lambda m: values[m.group(1)], page)
    check_links(re.sub(r"<script.*?</script>", "", page, flags=re.S))
    (ROOT / "docs" / "index.html").write_text(page)
    print(f"docs/index.html: {len(page) // 1024} KB, {len(pages)} pages, {len(shown)} recordings, {len(search)} search entries")
    if problems:
        sys.exit("\n".join(problems))


if __name__ == "__main__":
    # To work on the texts and the design, keep the recordings: CURSED_DOCS_CACHE=/tmp/docs.json.
    # Names of examples on the command line are then recorded again.
    cache = os.environ.get("CURSED_DOCS_CACHE")
    record_only = sys.argv[1:]
    if cache and Path(cache).exists():
        demos, helpers, tables = json.loads(Path(cache).read_text())
        if record_only:
            demos.update(record_all()[0])
    else:
        record_only = []
        demos, helpers, tables = record_all()
    if cache:
        Path(cache).write_text(json.dumps([demos, helpers, tables]))
    pages = read_pages()
    collect_links()
    main()
