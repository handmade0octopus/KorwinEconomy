"""Runs KorwinEconomy's test-suite inside an embedded Lua 5.1, the dialect the WoW client uses.

    py -3.13 tests\\run.py            (or: python tests\\run.py)

Needs the `lupa` package, which embeds Lua:

    py -3.13 -m pip install lupa

If it sits in some other folder instead, name that folder in KORWIN_ECONOMY_PYTOOLS, or on the
one line of tests\\pytools.txt (a local note, not published).
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def pytools_dir():
    """The folder holding `lupa` when it is not in the interpreter, or None."""
    folder = os.environ.get("KORWIN_ECONOMY_PYTOOLS")
    if not folder:
        try:
            with open(os.path.join(HERE, "pytools.txt"), encoding="utf-8") as handle:
                folder = handle.read().strip()
        except OSError:
            return None
    return folder if folder and os.path.isdir(folder) else None


def load_runtime():
    """Returns (lua51 module, Lua runtime), preferring a genuine Lua 5.1."""
    try:
        import lupa  # noqa: F401
    except ImportError:
        pytools = pytools_dir()
        if pytools:
            sys.path.insert(0, pytools)
        try:
            import lupa  # noqa: F401
        except ImportError:
            raise SystemExit(
                "the lupa package is not installed: py -3.13 -m pip install lupa, or name a folder "
                "that holds it in KORWIN_ECONOMY_PYTOOLS or tests\\pytools.txt")

    for name in ("lua51", "luajit21", "luajit20", "lua52"):
        try:
            module = __import__("lupa." + name, fromlist=["LuaRuntime"])
        except ImportError:
            continue
        runtime = module.LuaRuntime(unpack_returned_tuples=False)
        if name != "lua51":
            print(f"note: genuine Lua 5.1 not embedded in this lupa build; using {name} "
                  f"({runtime.eval('_VERSION')})")
        return module, runtime
    raise SystemExit("no Lua runtime in this lupa build; install lupa with bundled runtimes")


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    addon_dir = os.path.dirname(here).replace("\\", "/")
    _, runtime = load_runtime()
    runtime.globals()["ADDON_DIR"] = addon_dir
    runtime.globals()["__log"] = lambda text: sys.stdout.write(text + "\n")
    with open(os.path.join(here, "spec.lua"), encoding="utf-8") as handle:
        source = handle.read()
    runtime.execute(source)
    failures = runtime.globals().FAILURES
    if failures:
        sys.exit(1)


if __name__ == "__main__":
    main()
