"""Prints what KorwinEconomy saved: its log, the professions it remembers, the vendor prices.

    py -3.13 tools\\read_saved.py                 the KorwinEconomy.lua under the game's WTF folder
    py -3.13 tools\\read_saved.py <file>          any KorwinEconomy.lua

The game folder is WoW: Forever's usual one unless KORWIN_ECONOMY_GAME_ROOT names another. Where
several accounts have the file, the one written last is read.
The client writes the file only at a /reload or logout. It is a Lua table literal, which this
reads without a Lua interpreter.
"""
import datetime
import glob
import os
import re
import sys

GAME_ROOT = r"E:\Games\World of Warcraft\_forever_"

TOKEN = re.compile(
    r"""
      (?P<space>\s+)
    | (?P<comment>--[^\n]*)
    | (?P<string>"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*')
    | (?P<number>-?(?:0[xX][0-9a-fA-F]+|\d+(?:\.\d+)?(?:[eE][-+]?\d+)?))
    | (?P<name>[A-Za-z_]\w*)
    | (?P<punct>[{}\[\]=,;])
    """,
    re.VERBOSE,
)

ESCAPES = {"n": "\n", "r": "\r", "t": "\t", "a": "\a", "b": "\b", "f": "\f", "v": "\v",
           "\\": "\\", '"': '"', "'": "'"}


def unescape(body):
    out, index = [], 0
    while index < len(body):
        char = body[index]
        if char != "\\":
            out.append(char)
            index += 1
            continue
        nxt = body[index + 1]
        if nxt in ESCAPES:
            out.append(ESCAPES[nxt])
            index += 2
        elif nxt.isdigit():  # \ddd, a byte by its decimal code
            digits = re.match(r"\d{1,3}", body[index + 1:])
            out.append(chr(int(digits.group())))
            index += 1 + digits.end()
        else:
            out.append(nxt)
            index += 2
    return "".join(out)


def tokenize(text):
    tokens, position = [], 0
    while position < len(text):
        match = TOKEN.match(text, position)
        if not match:
            raise ValueError(f"cannot read the file at offset {position}: {text[position:position + 40]!r}")
        position = match.end()
        if match.lastgroup not in ("space", "comment"):
            tokens.append((match.lastgroup, match.group()))
    return tokens


class Parser:
    def __init__(self, tokens):
        self.tokens, self.position = tokens, 0

    def peek(self, ahead=0):
        index = self.position + ahead
        return self.tokens[index] if index < len(self.tokens) else (None, None)

    def take(self, expected=None):
        kind, text = self.peek()
        if expected is not None and text != expected:
            raise ValueError(f"expected {expected!r}, found {text!r}")
        self.position += 1
        return text

    def value(self):
        kind, text = self.peek()
        if text == "{":
            return self.table()
        if kind == "string":
            self.position += 1
            return unescape(text[1:-1])
        if kind == "number":
            self.position += 1
            return int(text) if re.fullmatch(r"-?\d+", text) else float(text)
        if text in ("true", "false", "nil"):
            self.position += 1
            return {"true": True, "false": False, "nil": None}[text]
        raise ValueError(f"not a value: {text!r}")

    def table(self):
        self.take("{")
        table, next_index = {}, 1
        while True:
            kind, text = self.peek()
            if text == "}":
                self.take("}")
                return table
            if text == "[":
                self.take("[")
                key = self.value()
                self.take("]")
                self.take("=")
                table[key] = self.value()
            elif kind == "name" and self.peek(1)[1] == "=":
                self.position += 2
                table[text] = self.value()
            else:
                table[next_index] = self.value()
                next_index += 1
            if self.peek()[1] in (",", ";"):
                self.take()

    def file(self):
        saved = {}
        while self.peek()[0] is not None:
            name = self.take()
            self.take("=")
            saved[name] = self.value()
            if self.peek()[1] == ";":
                self.take()
        return saved


def as_list(table):
    if not isinstance(table, dict):
        return []
    return [table[index] for index in range(1, len(table) + 1) if index in table]


def when(stamp):
    if isinstance(stamp, (int, float)):
        return datetime.datetime.fromtimestamp(stamp).strftime("%Y-%m-%d %H:%M")
    return "unknown when"


def money(price):
    copper = int(round(price))
    gold, silver, coins = copper // 10000, copper % 10000 // 100, copper % 100
    parts = []
    if gold:
        parts.append(f"{gold}g")
    if silver or gold:
        parts.append(f"{silver:02d}s")
    if coins or not parts:
        parts.append(f"{coins:02d}c")
    return " ".join(parts)


def show(saved):
    database = saved.get("KORWIN_ECONOMY_DB")
    if not isinstance(database, dict):
        print(f"KORWIN_ECONOMY_DB is {database!r}: the add-on saved nothing (early builds of 0.9.0 did that).")
        return
    print(f"version {database.get('version')}, options {database.get('opts')}")

    log = as_list(database.get("log"))
    print(f"\nlog, oldest first ({len(log)} lines):")
    for line in log:
        print(f"  {line}")

    print("\nremembered professions:")
    recipes = database.get("recipes") or {}
    for character in sorted(recipes):
        lines = sorted((key, entry) for key, entry in recipes[character].items() if isinstance(entry, dict))
        if not lines:
            print(f"  {character}: nothing")
        for skill_line, entry in lines:
            print(f"  {character}: {entry.get('name')} (id {skill_line}): {len(as_list(entry.get('ids')))} recipes, "
                  f"read {when(entry.get('time'))}")

    vendors = [(key, entry) for key, entry in (database.get("vendor") or {}).items() if isinstance(entry, dict)]
    vendors.sort(key=lambda pair: pair[1].get("time") or 0, reverse=True)
    print(f"\nvendor prices recorded: {len(vendors)}; the 15 most recent:")
    for item_id, entry in vendors[:15]:
        print(f"  item {item_id}: {money(entry.get('price') or 0)}, recorded {when(entry.get('time'))}")


def default_file():
    """The KorwinEconomy.lua under the game's WTF folder that was written last, if there is one."""
    root = os.environ.get("KORWIN_ECONOMY_GAME_ROOT") or GAME_ROOT
    pattern = os.path.join(root, "WTF", "Account", "*", "SavedVariables", "KorwinEconomy.lua")
    files = glob.glob(pattern)
    if not files:
        sys.exit(f"no {pattern}: pass the path of a KorwinEconomy.lua")
    return max(files, key=os.path.getmtime)


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else default_file()
    with open(path, encoding="utf-8", errors="replace") as handle:
        text = handle.read()
    if not text.strip():
        sys.exit(f"{path} is empty")
    tokens = tokenize(text)
    if tokens and tokens[0][1] == "nil":
        sys.exit(f"{path} says nil: the add-on saved nothing (early builds of 0.9.0 did that).")
    show(Parser(tokens).file())


if __name__ == "__main__":
    main()
