#!/usr/bin/env python3
"""Reads how ElegooSlicer arranges its settings (pages, groups, lines) out of Tab.cpp, so that the app presents them
in the same place and new settings follow engine upgrades.

    extract-ui.py <elegooslicer sources> <output.json>
"""
import json
import re
import sys

SOURCE = "src/slic3r/GUI/Tab.cpp"
TABS = {"print": "TabPrint::build", "filament": "TabFilament::build", "printer": "TabPrinter::build_fff"}
CALLED = {"add_filament_overrides_page": "TabFilament::add_filament_overrides_page",
          "build_kinematics_page": "TabPrinter::build_kinematics_page",
          "build_unregular_pages": "TabPrinter::build_unregular_pages"}

STRING = r'"((?:[^"\\]|\\.)*)"'
L = r'_?L\(\s*' + STRING + r'\s*\)'
TOKENS = re.compile("|".join([
    r'(?P<page>add_options_page\(\s*(?:' + L + r'|(?P<page_var>\w+)))',
    r'(?P<group>new_optgroup\(\s*' + L + r')',
    r'(?P<single>append_single_option_line\(\s*(?:' + STRING + r'|(?P<single_var>\w+)))',
    r'(?P<widget>create_line_with_widget\(\s*[^,]+,\s*' + STRING + r')',
    r'(?P<line>\b\w*line\s*=\s*(?:Line\s*)?\{\s*(?:' + L + r'|L?"")\s*,[^{}]*\})',
    r'(?P<part>line\.append_option\(\s*(?:\w+->get_option\(\s*' + STRING + r'|(?P<part_var>\w+)))',
    r'(?P<end>append_line\(\s*\w*line\s*\))',
    r'(?P<list>std::vector<std::string>\s+(?P<list_name>\w+)\s*\{(?P<list_items>[^}]*)\})',
    r'(?P<loop_named>for\s*\(\s*const std::string\s*&\s*(?P<named_var>\w+)\s*:\s*(?P<named_list>\w+)\s*\))',
    r'(?P<var>(?P<var_name>\w+)\s*=\s*\w+->get_option\(\s*' + STRING + r')',
    r'(?P<loop>for\s*\(\s*(?:const\s+)?(?:auto|std::string|char)\s*[&*]?\s*(?P<loop_var>\w+)\s*:\s*\{(?P<loop_list>[^}]*)\})',
    r'(?P<call>\b(?P<called>' + "|".join(CALLED) + r')\(\s*[^)]*\)\s*;)',
    r'(?P<helper>append_(?:option_line\(\s*\w+\s*,|\w+_option\()\s*(?:' + STRING + r')?\s*\+?\s*(?P<helper_var>\w+)?\s*,)',
]))


KINDS = ("page", "group", "single", "widget", "line", "part", "end", "list", "loop_named", "var", "loop", "call", "helper")


def strip_comments(text):
    pattern = re.compile(r'"(?:[^"\\]|\\.)*"|/\*.*?\*/|//[^\n]*', re.S)
    return pattern.sub(lambda m: m.group(0) if m.group(0).startswith('"') else " ", text)


def body(source, name):
    start = re.search(r"^(?:void|PageShp) " + re.escape(name) + r"\([^)]*\)\s*\{", source, re.M)
    if not start:
        sys.exit(f"{name} not found in {SOURCE}")
    depth, i = 1, start.end()
    while depth:
        depth += {"{": 1, "}": -1}.get(source[i], 0)
        i += 1
    return source[start.end():i]


def text(match):
    """The first string captured inside the alternative that matched."""
    inner = re.search(STRING, match.group(0))
    return json.loads(f'"{inner.group(1)}"') if inner else ""


def extract(source, name, pages):
    options, loops, lists, line = {}, {}, {}, None
    for m in TOKENS.finditer(body(source, name)):
        kind = next(k for k in KINDS if m.group(k))
        if kind == "call":
            extract(source, CALLED[m.group("called")], pages)
        elif kind == "page":
            title = text(m) or m.group("page_var")
            pages.append({"title": "Extruder" if title == "page_name" else title, "groups": []})
        elif kind == "group":
            pages[-1]["groups"].append({"title": text(m), "lines": []})
        elif kind == "var":
            options[m.group("var_name")] = text(m)
        elif kind == "loop":
            loops[m.group("loop_var")] = re.findall(STRING, m.group("loop_list"))
        elif kind == "list":
            lists[m.group("list_name")] = re.findall(STRING, m.group("list_items"))
        elif kind == "loop_named":
            loops[m.group("named_var")] = lists.get(m.group("named_list"), [])
        elif kind in ("single", "widget", "helper"):
            variable = m.group("single_var") if kind == "single" else m.group("helper_var") if kind == "helper" else None
            prefix = text(m) if kind == "helper" else ""
            if variable in loops:
                keys = [prefix + item for item in loops[variable]]
            else:
                keys = [options.get(variable) if variable else text(m)]
            for key in filter(None, keys):
                pages[-1]["groups"][-1]["lines"].append({"keys": [key]})
        elif kind == "line":
            parts = [json.loads(f'"{s}"') for s in re.findall(L, m.group(0))]
            line = {"label": parts[0] if parts else "", "help": parts[1] if len(parts) > 1 else "", "keys": []}
        elif kind == "part" and line is not None:
            key = options.get(m.group("part_var")) if m.group("part_var") else text(m)
            if key:
                line["keys"].append(key)
        elif kind == "end" and line is not None:
            if line["keys"]:
                pages[-1]["groups"][-1]["lines"].append({k: v for k, v in line.items() if v})
            line = None
    return pages


def main():
    root, output = sys.argv[1:]
    with open(f"{root}/{SOURCE}", encoding="utf-8") as file:
        source = strip_comments(file.read())
    layout = {}
    for tab, name in TABS.items():
        pages = extract(source, name, [])
        for page in pages:
            page["groups"] = [g for g in page["groups"] if g["lines"]]
        layout[tab] = [p for p in pages if p["groups"]]
        lines = sum(len(line["keys"]) for p in layout[tab] for g in p["groups"] for line in g["lines"])
        print(f"{tab}: {len(layout[tab])} pages, {lines} settings", file=sys.stderr)
        if lines < 50:
            sys.exit(f"{name}: too few settings found, the parser needs an update")
    with open(output, "w", encoding="utf-8") as file:
        json.dump(layout, file, ensure_ascii=False, separators=(",", ":"))


if __name__ == "__main__":
    main()
