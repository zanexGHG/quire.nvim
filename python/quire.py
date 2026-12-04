#!/usr/bin/env python3
"""quire — render Markdown the way a browser does, right in the terminal.

  quire README.md              show it in the terminal (Ghostty / kitty)
  quire README.md --browser    open it in your browser
  quire - --json ...           used by the Neovim plugin
"""

from __future__ import annotations

import argparse
import fcntl
import json
import math
import os
import pathlib
import re
import shlex
import shutil
import struct
import subprocess
import sys
import tempfile
import termios
import time
from html import escape

ROOT = pathlib.Path(__file__).resolve().parent.parent
DATA = pathlib.Path(os.environ.get("XDG_DATA_HOME") or pathlib.Path.home() / ".local" / "share") / "quire"
DEPS = DATA / "site-packages"
REQUIREMENTS = ROOT / "python" / "requirements.txt"
MISSING_DEPS = 3  # exit code the Neovim plugin reacts to by installing


def install_deps() -> None:
    """pip-install requirements.txt into DEPS, using a throwaway venv so no system pip is needed."""
    def log(msg: str) -> None:
        print(f"quire: {msg}", file=sys.stderr, flush=True)

    DATA.mkdir(parents=True, exist_ok=True)
    venv, staging = DATA / "pip-venv", DATA / "site-packages.new"
    try:
        log("preparing pip")
        subprocess.run([sys.executable, "-m", "venv", "--clear", str(venv)], check=True)
        shutil.rmtree(staging, ignore_errors=True)
        log("downloading " + ", ".join(l.strip() for l in REQUIREMENTS.read_text().splitlines()
                                       if l.strip() and not l.startswith("#")))
        subprocess.run([str(venv / "bin" / "python"), "-m", "pip", "install", "--quiet", "--disable-pip-version-check",
                        "--target", str(staging), "-r", str(REQUIREMENTS)], check=True)
        shutil.rmtree(DEPS, ignore_errors=True)
        staging.rename(DEPS)
    except (subprocess.CalledProcessError, OSError) as e:
        print(f"quire: installing dependencies failed: {e}\n"
              "(on Debian/Ubuntu you may need the python3-venv package)", file=sys.stderr)
        sys.exit(1)
    finally:
        shutil.rmtree(venv, ignore_errors=True)
        shutil.rmtree(staging, ignore_errors=True)
    log(f"installed into {DEPS}")


if __name__ == "__main__" and "--install" in sys.argv[1:]:
    install_deps()
    sys.exit(0)

# packages installed by --install win over system-wide ones
sys.path.insert(0, str(DEPS))
try:
    import markdown
    import pygments
    from markdown.extensions import Extension
    from markdown.extensions.extra import extensions as EXTRA
    from markdown.inlinepatterns import SimpleTagInlineProcessor
except ImportError as e:
    print(f"quire: missing Python package {e.name!r}; run `quire --install` (or :QuireInstall in Neovim)",
          file=sys.stderr)
    sys.exit(MISSING_DEPS)

CSS_FILE = ROOT / "assets" / "quire.css"
THEME_DIR = ROOT / "assets" / "themes"
DEFAULT_THEME = "catppuccin-mocha"
CACHE = pathlib.Path(os.environ.get("XDG_CACHE_HOME", pathlib.Path.home() / ".cache")) / "quire"

COLOR = re.compile(r"#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})")
THEME_KEYS = (
    "bg", "text", "muted", "faint", "surface", "border", "quote", "shade",
    "h1", "h2", "h3", "h4", "h5", "h6", "strong", "em", "link", "code", "marker",
    "note", "tip", "important", "warning", "caution",
)
# theme syntax key -> Pygments token CSS classes
SYNTAX = {
    "comment": "c ch cm cpf c1 cs",
    "keyword": "k kd kn kp kr ow cp",
    "type": "kt nc nn ne",
    "constant": "kc no",
    "string": "s sa sb sc dl sd s2 sh sx s1 ss",
    "escape": "se si sr",
    "number": "m mb mf mh mi il mo",
    "function": "nf fm",
    "builtin": "nb bp",
    "property": "na",
    "tag": "nt",
    "attribute": "nd",
    "variable": "nv vc vg vi vm",
    "operator": "o",
    "punctuation": "p pm",
}
ALERTS = {
    "note": ("󰋽", "Note"),
    "tip": ("󰌶", "Tip"),
    "important": ("󰅾", "Important"),
    "warning": ("󰀪", "Warning"),
    "caution": ("󰳦", "Caution"),
}
LIST_ITEM = re.compile(r"^( +)([-*+]|\d+[.)])(\s)")
FENCE = re.compile(r"^\s*(```|~~~)")


def die(msg: str) -> None:
    print(f"quire: {msg}", file=sys.stderr)
    sys.exit(1)


def tool(name: str) -> str:
    path = shutil.which(name)
    if not path:
        die(f"{name} is required")
    return path


# Markdown → HTML


def normalize(text: str) -> str:
    """GitHub-isms Python-Markdown doesn't handle: 2-space nested lists, adjacent quotes."""
    out: list[str] = []
    in_fence = False
    after_quote = False
    for line in text.splitlines():
        if FENCE.match(line):
            in_fence = not in_fence
        elif not in_fence:
            m = LIST_ITEM.match(line)
            if m and len(m.group(1)) % 4:
                line = " " * (len(m.group(1)) // 2 * 4) + line[len(m.group(1)):]
            if line.startswith(">") and after_quote:
                out += ["<!-- -->", ""]
        after_quote = not in_fence and not line.strip() and bool(out) and (out[-1].startswith(">") or after_quote)
        out.append(line)
    return "\n".join(out) + "\n"


class Strikethrough(Extension):
    """GitHub's ~~strikethrough~~ (code spans win, they have higher priority)."""

    def extendMarkdown(self, md):
        md.inlinePatterns.register(SimpleTagInlineProcessor(r"(~~)(?!\s)(.+?)(?<!\s)~~", "del"), "del", 65)


def md_body(text: str) -> str:
    md = markdown.Markdown(
        # full module paths: short names need the entry points of an installed Markdown package
        extensions=[f"markdown.extensions.{e}" for e in (*EXTRA, "sane_lists", "toc", "admonition", "codehilite")] + [Strikethrough()],
        extension_configs={"markdown.extensions.codehilite": {"guess_lang": False, "css_class": "hl"}},
    )
    body = md.convert(normalize(text))

    def task(m: re.Match) -> str:
        checked = " checked" if m.group(2) in "xX" else ""
        return f'<li class="task">{m.group(1) or ""}<input type="checkbox" disabled{checked}> '

    def alert(m: re.Match) -> str:
        kind = m.group(1).lower()
        icon, label = ALERTS[kind]
        return (f'<blockquote class="alert alert-{kind}">\n'
                f'<p class="alert-title"><span class="icon">{icon}</span>{label}</p>\n<p>')

    body = re.sub(r"<li>(<p>)?\[([ xX])\]\s*", task, body)
    body = re.sub(r"<blockquote>\s*<p>\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]\s*(?:<br\s*/?>)?\s*",
                  alert, body, flags=re.I)
    return body.replace("<p></p>", "")


# themes


def theme_index() -> dict[str, pathlib.Path]:
    """Theme names and aliases -> file."""
    index = {}
    for f in sorted(THEME_DIR.glob("*.json")):
        index[f.stem] = f
        for alias in json.loads(f.read_text(encoding="utf-8")).get("aliases", []):
            index.setdefault(alias, f)
    return index


def load_theme(name: str, overrides: dict) -> dict:
    """A built-in theme with overrides (same keys, plus a partial `syntax` table) merged on top."""
    index = theme_index()
    if name not in index:
        die(f"unknown theme {name!r}; available: {', '.join(f.stem for f in sorted(set(index.values())))}")
    theme = json.loads(index[name].read_text(encoding="utf-8"))
    syntax = dict(theme.get("syntax", {}))
    if isinstance(overrides.get("syntax"), dict):
        syntax.update(overrides["syntax"])
    theme.update({k: v for k, v in overrides.items() if k in THEME_KEYS})
    theme["syntax"] = syntax
    return theme


def theme_css(theme: dict) -> str:
    def ok(v: object) -> bool:
        return isinstance(v, str) and COLOR.fullmatch(v) is not None

    css = [":root { " + "".join(f"--{k}:{theme[k]};" for k in THEME_KEYS if ok(theme.get(k))) + " }"]
    for key, classes in SYNTAX.items():
        if ok(theme["syntax"].get(key)):
            css.append(", ".join(f".hl .{c}" for c in classes.split()) + f" {{ color: {theme['syntax'][key]}; }}")
    css.append(".hl .c, .hl .ch, .hl .cm, .hl .c1, .hl .cs { font-style: italic; }")
    css.append(".hl .gd { color: var(--caution); } .hl .gi { color: var(--tip); } .hl .gh, .hl .gu { color: var(--h2); }")
    return "\n".join(css)


def page(body: str, base_dir: pathlib.Path, theme: dict, scale: float, page_bg: str,
         browser: str | None = None) -> str:
    """The HTML page; `browser` is the title when it is meant for a real browser window."""
    return f"""<!DOCTYPE html>
<html{' class="browser"' if browser else ''}>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{escape(browser or "quire")}</title>
<base href="{escape(base_dir.resolve().as_uri() + '/')}">
<style>{CSS_FILE.read_text(encoding="utf-8")}</style>
<style>{theme_css(theme)}
.hl, .hl pre, .hl span {{ background: transparent !important; }}
:root {{ --page-bg: {page_bg}; }}
html {{ zoom: {scale:g}; }}</style>
</head>
<body><article class="markdown-body">
{body}
</article>
<script>
  const mark = () => document.documentElement.setAttribute("data-quire-height",
    Math.ceil(document.documentElement.getBoundingClientRect().height * (parseFloat(getComputedStyle(document.documentElement).zoom) || 1)));
  mark(); addEventListener("load", mark);
</script></body>
</html>
"""


# HTML → transparent PNG


# browsers: any Gecko (Firefox) or Chromium build can render headless; Safari can't

GECKO = ("firefox", "librewolf", "waterfox", "floorp", "zen", "mullvad", "icecat")
CHROMIUM = ("chrome", "chromium", "brave", "edge", "vivaldi", "helium", "opera", "thorium", "cromite", "yandex")
# tried in this order when the default browser can't render
CANDIDATES = (
    "firefox", "librewolf", "zen-browser", "zen", "floorp", "waterfox",
    "google-chrome-stable", "google-chrome", "chromium", "chromium-browser", "brave", "brave-browser",
    "helium-browser", "helium", "vivaldi-stable", "vivaldi", "microsoft-edge-stable", "microsoft-edge",
    "thorium-browser",
)


def engine_kind(path: str) -> str | None:
    name = pathlib.Path(path).name.lower()
    if any(k in name for k in GECKO):
        return "gecko"
    if any(k in name for k in CHROMIUM):
        return "chromium"
    return None


def mac_app_binary(app: pathlib.Path) -> str | None:
    import plistlib
    try:
        with open(app / "Contents" / "Info.plist", "rb") as f:
            exe = app / "Contents" / "MacOS" / plistlib.load(f)["CFBundleExecutable"]
        return str(exe) if exe.is_file() else None
    except (OSError, KeyError, ValueError):
        return None


def default_browser() -> str | None:
    """Executable of the system's default web browser, if it can be found."""
    try:
        if sys.platform == "darwin":
            import plistlib
            prefs = pathlib.Path.home() / "Library/Preferences/com.apple.LaunchServices/com.apple.launchservices.secure.plist"
            with open(prefs, "rb") as f:
                handlers = plistlib.load(f).get("LSHandlers", [])
            bundle = next((h.get("LSHandlerRoleAll") for h in handlers if h.get("LSHandlerURLScheme") == "https"), None)
            if not bundle:
                return None
            apps = subprocess.run(["mdfind", f"kMDItemCFBundleIdentifier == '{bundle}'"],
                                  capture_output=True, text=True, timeout=5).stdout.split("\n")
            return next((b for a in apps if a.endswith(".app") and (b := mac_app_binary(pathlib.Path(a)))), None)
        desktop = subprocess.run(["xdg-settings", "get", "default-web-browser"],
                                 capture_output=True, text=True, timeout=5).stdout.strip()
    except (OSError, subprocess.SubprocessError, ValueError):
        return None
    if not desktop.endswith(".desktop"):
        return None
    dirs = [os.environ.get("XDG_DATA_HOME") or str(pathlib.Path.home() / ".local/share")]
    dirs += (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":")
    for d in dirs:
        f = pathlib.Path(d) / "applications" / desktop
        if f.is_file():
            for line in f.read_text(encoding="utf-8", errors="replace").splitlines():
                if line.startswith("Exec="):
                    words = [w for w in shlex.split(line[5:]) if w != "env" and "=" not in w]
                    return shutil.which(words[0]) if words else None
    return None


def find_engine(explicit: str | None = None) -> tuple[str, str] | None:
    """(kind, executable) of the browser used for headless rendering."""
    if explicit:
        path = shutil.which(explicit) or (explicit if pathlib.Path(explicit).is_file() else None)
        if not path:
            die(f"browser not found: {explicit}")
        return engine_kind(path) or "chromium", path
    default = default_browser()
    if default and engine_kind(default):
        return engine_kind(default), default
    for name in CANDIDATES:
        if path := shutil.which(name):
            return engine_kind(path), path
    if sys.platform == "darwin":
        for app in sorted(pathlib.Path("/Applications").glob("*.app")):
            if engine_kind(app.stem) and (exe := mac_app_binary(app)):
                return engine_kind(app.stem), exe
    return None


class Profile:
    """A browser profile directory, locked so concurrent renders don't share it."""

    def __init__(self, name: str):
        self.dir = CACHE / name
        self.lock = None

    def __enter__(self) -> pathlib.Path:
        self.dir.mkdir(parents=True, exist_ok=True)
        self.lock = open(self.dir.with_suffix(".lock"), "w")
        fcntl.flock(self.lock, fcntl.LOCK_EX)
        return self.dir

    def __exit__(self, *_):
        self.lock.close()


def run_all(cmds: list[list[str]], pngs: list[pathlib.Path], what: str) -> None:
    procs = [subprocess.Popen(c, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True) for c in cmds]
    for proc, png in zip(procs, pngs):
        _, err = proc.communicate(timeout=60)
        if proc.returncode != 0 or not png.exists():
            die(f"{what} screenshot failed: {err.strip()[-500:]}")


def screenshots(engine: tuple[str, str], jobs: list[tuple[pathlib.Path, pathlib.Path]], width: int) -> None:
    """Headless full-page screenshots of each (html, png) job, in parallel."""
    kind, exe = engine
    from contextlib import ExitStack
    with ExitStack() as stack:
        profiles = [stack.enter_context(Profile(f"{kind}-p{i}")) for i in range(len(jobs))]
        if kind == "gecko":
            for prof in profiles:
                (prof / "user.js").write_text(
                    'user_pref("browser.shell.checkDefaultBrowser", false);\n'
                    'user_pref("browser.aboutwelcome.enabled", false);\n'
                    'user_pref("datareporting.policy.dataSubmissionEnabled", false);\n')
            run_all([[exe, "--headless", "--no-remote", "--profile", str(prof), "--screenshot", str(png),
                      f"--window-size={width}", html.resolve().as_uri()] for prof, (html, png) in zip(profiles, jobs)],
                    [png for _, png in jobs], "browser")
            return
        # Chromium only screenshots the window, so measure the page height first
        flags = ["--headless", "--disable-gpu", "--no-first-run", "--no-default-browser-check", "--hide-scrollbars",
                 "--force-device-scale-factor=1", "--disable-extensions", "--mute-audio", "--virtual-time-budget=5000"]
        dom = subprocess.run([exe, *flags, f"--user-data-dir={profiles[0]}", f"--window-size={width},600",
                              "--dump-dom", jobs[0][0].resolve().as_uri()],
                             capture_output=True, text=True, timeout=60)
        m = re.search(r'data-quire-height="(\d+)"', dom.stdout)
        if not m:
            die(f"browser could not lay out the page: {dom.stderr.strip()[-500:]}")
        height = max(1, int(m.group(1)))
        run_all([[exe, *flags, f"--user-data-dir={prof}", f"--window-size={width},{height}",
                  f"--screenshot={png}", html.resolve().as_uri()] for prof, (html, png) in zip(profiles, jobs)],
                [png for _, png in jobs], "browser")


def open_in_browser(uri: str, command: str | None) -> None:
    """Open a page in the user's browser: --open-with, else the system default."""
    if command:
        cmd = [*shlex.split(command), uri]
    elif sys.platform == "darwin":
        cmd = ["open", uri]
    elif shutil.which("xdg-open"):
        cmd = ["xdg-open", uri]
    else:
        engine = find_engine() or die("no browser found")
        cmd = [engine[1], uri]
    subprocess.Popen(cmd, start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def matte(black: pathlib.Path, white: pathlib.Path, out: pathlib.Path) -> None:
    """Exact alpha from renders on black and white: a = 1 - (white - black), rgb = black / a."""
    subprocess.run(
        [tool("magick"), str(black), str(white), "-alpha", "off",
         "(", "-clone", "0,1", "-compose", "difference", "-composite", "-negate",
         "-grayscale", "Rec709Luminance", ")",
         "(", "-clone", "0,2", "-compose", "divide_src", "-composite", ")",
         "-delete", "0,1", "+swap", "-compose", "CopyAlpha", "-composite",
         "-define", "png:color-type=6", str(out)],
        check=True, capture_output=True)


def chunk(png: pathlib.Path, out: pathlib.Path, width: int, cell_h: float, chunk_rows: int) -> list[dict]:
    """Cut into images spanning whole terminal rows (placeholders address at most 297 rows)."""
    magick = tool("magick")
    height, bbox = subprocess.run([magick, str(png), "-format", "%h %@", "info:"],
                                  check=True, capture_output=True, text=True).stdout.split()
    height = int(height)
    # drop the empty (fully transparent) space below the content
    m = re.fullmatch(r"(\d+)x(\d+)\+(-?\d+)\+(-?\d+)", bbox)
    if m and int(m.group(2)) > 1:
        height = min(height, int(m.group(4)) + int(m.group(2)) + round(cell_h))
    total_rows = max(1, math.ceil(height / cell_h))
    args = [magick, str(png), "-background", "none", "-define", "png:color-type=6"]
    chunks = []
    row = 0
    while row < total_rows:
        rows = min(chunk_rows, total_rows - row)
        y0 = round(row * cell_h)
        h = round((row + rows) * cell_h) - y0
        f = out / f"chunk-{len(chunks):03d}.png"
        args += ["(", "+clone", "-crop", f"{width}x{h}+0+{y0}", "+repage",
                 "-gravity", "north", "-extent", f"{width}x{h}", "-write", str(f), "+delete", ")"]
        chunks.append({"file": str(f), "rows": rows})
        row += rows
    subprocess.run(args + ["null:"], check=True, capture_output=True)
    return chunks


# terminal


def terminal_cells() -> tuple[int, float, float]:
    for fd in (sys.stdout.fileno(), sys.stdin.fileno(), sys.stderr.fileno()):
        try:
            rows, cols, xp, yp = struct.unpack("HHHH", fcntl.ioctl(fd, termios.TIOCGWINSZ, b"\0" * 8))
        except OSError:
            continue
        if cols and xp and yp:
            return cols, xp / cols, yp / rows
        if cols:
            return cols, 9.0, 18.0
    return 100, 9.0, 18.0


def show(chunks: list[dict], cols: int) -> None:
    chafa = tool("chafa")
    for c in chunks:
        sys.stdout.flush()
        subprocess.run([chafa, "-f", "kitty", "--animate=off", "--polite=on",
                        "-s", f"{cols}x{c['rows']}", c["file"]], check=True)
    sys.stdout.flush()


def main() -> None:
    ap = argparse.ArgumentParser(prog="quire", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("file", nargs="?", help="Markdown file, or - for stdin")
    ap.add_argument("--browser", action="store_true", help="open in your browser instead")
    ap.add_argument("--title", help="page title for --browser")
    ap.add_argument("--open-with", help="browser command for --browser (default: the system default)")
    ap.add_argument("--engine", help="browser used for rendering: Firefox or Chromium-based (default: auto)")
    ap.add_argument("--theme", default=DEFAULT_THEME, help=f"built-in theme (default {DEFAULT_THEME}, see --list-themes)")
    ap.add_argument("--list-themes", action="store_true", help="print the built-in themes")
    ap.add_argument("--install", action="store_true", help=f"download the Python dependencies into {DEPS}")
    ap.add_argument("--doctor", action="store_true", help="print dependency versions as JSON")
    ap.add_argument("--zoom", type=float, default=1.0, help="text size multiplier")
    ap.add_argument("--cols", type=int, help="page width in terminal columns")
    ap.add_argument("--json", action="store_true", help="write chunks to --out and print them as JSON")
    ap.add_argument("--out", help="output directory")
    ap.add_argument("--base-dir", help="directory relative links resolve against")
    ap.add_argument("--cell", help="terminal cell size in pixels, WxH")
    ap.add_argument("--palette", help="JSON object of theme overrides (see assets/themes/*.json)")
    args = ap.parse_args()

    if args.list_themes:
        print("\n".join(sorted({f.stem for f in theme_index().values()})))
        return
    if args.doctor:
        engine = find_engine(args.engine)
        print(json.dumps({"python": sys.executable, "markdown": markdown.__version__, "pygments": pygments.__version__,
                          "location": str(pathlib.Path(markdown.__file__).parent.parent),
                          "engine": {"kind": engine[0], "path": engine[1]} if engine else None}))
        return
    if not args.file:
        ap.error("a Markdown file (or -) is required")

    started = time.monotonic()
    if args.file == "-":
        text = sys.stdin.read()
        base_dir = pathlib.Path(args.base_dir or os.getcwd())
    else:
        src = pathlib.Path(args.file)
        if not src.is_file():
            die(f"no such file: {src}")
        text = src.read_text(encoding="utf-8", errors="replace")
        base_dir = pathlib.Path(args.base_dir or src.resolve().parent)

    term_cols, cw, ch = terminal_cells()
    if args.cell:
        cw, ch = (float(v) for v in args.cell.lower().split("x"))
    cols = args.cols or min(term_cols, 110)
    width = max(200, round(cols * cw))
    scale = max(1.0, cw / 9) * args.zoom
    overrides = json.loads(args.palette) if args.palette else {}
    theme = load_theme(args.theme, overrides if isinstance(overrides, dict) else {})

    CACHE.mkdir(parents=True, exist_ok=True)
    out = pathlib.Path(args.out) if args.out else pathlib.Path(tempfile.mkdtemp(prefix="render-", dir=CACHE))
    out.mkdir(parents=True, exist_ok=True)
    for old in out.glob("chunk-*.png"):
        old.unlink()

    body = md_body(text)

    if args.browser:
        html_file = out / "page.html"
        html_file.write_text(page(body, base_dir, theme, 1.0, theme["bg"],
                                   browser=args.title or (src.name if args.file != "-" else "quire")), encoding="utf-8")
        open_in_browser(html_file.resolve().as_uri(), args.open_with)
        return

    engine = find_engine(args.engine)
    if not engine:
        die("no browser to render with: install Firefox or a Chromium-based browser "
            "(Chrome, Chromium, Brave, Helium, ...); Safari cannot render headless")

    jobs = []
    for name, bg in (("black", "#000000"), ("white", "#ffffff")):
        html_file = out / f"page-{name}.html"
        html_file.write_text(page(body, base_dir, theme, scale, bg), encoding="utf-8")
        jobs.append((html_file, out / f"page-{name}.png"))
    screenshots(engine, jobs, width)
    matte(jobs[0][1], jobs[1][1], out / "page.png")
    chunks = chunk(out / "page.png", out, width, ch, 256)

    if args.json:
        print(json.dumps({"chunks": chunks, "cols": cols, "ms": round((time.monotonic() - started) * 1000)}))
        return
    try:
        show(chunks, cols)
    finally:
        if not args.out:
            shutil.rmtree(out, ignore_errors=True)


if __name__ == "__main__":
    main()
