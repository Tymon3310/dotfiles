#!/usr/bin/env python3
"""Live OCR worker for the screenshot tool's text mode.

    ocr.py IMAGE

Reads requests (image pixels) on stdin, one per line, and prints one JSON
line per answer:

    SEQ X Y W H        -> {"seq": N, "text": "..."}
    SEQ words X Y W H  -> {"seq": N, "words": [{"x", "y", "w", "h", "text",
                                                "line", "block"}, ...]}
    either, on failure -> {"seq": N, "error": "..."}

Text requests answer the live selection, so only the newest is worked on;
word requests (Live Text, one per monitor) are all answered, after any
pending text request. Text is reflowed: wrapped lines of a paragraph are
joined, paragraphs get a blank line, lists and code keep their line breaks
(and code its indentation). Word boxes are in reading order; "line" counts
lines across the whole request.

Settings follow hyprscreenshot (hyprwm's screenshot tool): page segmentation
3 (others mix up columns), 192 dpi (otherwise tesseract guesses), and a 1.5x
upscale for scale-1 captures. Languages: $QS_OCR_LANGS, default pol+eng
(whichever of them is installed).
"""
import ctypes
import ctypes.util
import json
import re
import statistics
import os
import subprocess
import sys
import threading
from collections import deque

from PIL import Image

PSM_AUTO = 3
# Live Text covers whole screens: sparse mode finds ~20% more UI words
# (buttons, chips) at the same speed, but loses paragraph order.
PSM_SPARSE = 11
DPI = "192"
UPSCALE = 1.5
# Past this many pixels the upscale costs more than it gains.
UPSCALE_MAX_PIXELS = 3_000_000
MIN_CONFIDENCE = 30
BULLET = re.compile(r"^([-*•·◦▪‣–]|\d{1,3}[.)]|[a-zA-Z][.)]|\[[ xX]?\])(\s|$)")
CODE_END = re.compile(r"[;{}()\[\],:=>]$")
TESSDATA_DIRS = [os.environ.get("TESSDATA_PREFIX", ""), "/usr/share/tessdata"]


def languages():
    wanted = os.environ.get("QS_OCR_LANGS")
    if wanted:
        return wanted
    installed = [lang for lang in ("pol", "eng")
                 if any(d and os.path.exists(os.path.join(d, f"{lang}.traineddata"))
                        for d in TESSDATA_DIRS)]
    return "+".join(installed) or "eng"


def parse_tsv(tsv):
    """Tesseract TSV -> words with their block/paragraph/line numbers."""
    words = []
    for row in tsv.splitlines():
        cols = row.split("\t")
        if len(cols) < 12 or cols[0] != "5":
            continue
        text = cols[11].strip()
        try:
            conf = float(cols[10])
        except ValueError:
            continue
        if not text or conf < MIN_CONFIDENCE:
            continue
        left, top, width, height = (int(c) for c in cols[6:10])
        words.append({"block": int(cols[2]), "par": int(cols[3]), "line": int(cols[4]),
                      "x": left, "y": top, "w": width, "h": height, "text": text})
    return words


class LibraryEngine:
    """libtesseract through its C API: the model stays loaded between runs."""

    def __init__(self, langs):
        path = ctypes.util.find_library("tesseract") or "libtesseract.so.5"
        lib = ctypes.CDLL(path)
        lib.TessBaseAPICreate.restype = ctypes.c_void_p
        lib.TessBaseAPIInit3.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p]
        lib.TessBaseAPISetVariable.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p]
        lib.TessBaseAPISetPageSegMode.argtypes = [ctypes.c_void_p, ctypes.c_int]
        lib.TessBaseAPISetImage.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int,
                                            ctypes.c_int, ctypes.c_int, ctypes.c_int]
        lib.TessBaseAPISetSourceResolution.argtypes = [ctypes.c_void_p, ctypes.c_int]
        lib.TessBaseAPIGetTsvText.argtypes = [ctypes.c_void_p, ctypes.c_int]
        lib.TessBaseAPIGetTsvText.restype = ctypes.c_void_p
        lib.TessDeleteText.argtypes = [ctypes.c_void_p]
        self.lib = lib
        self.api = lib.TessBaseAPICreate()
        lib.TessBaseAPISetVariable(self.api, b"debug_file", b"/dev/null")
        if lib.TessBaseAPIInit3(self.api, None, langs.encode()) != 0:
            raise RuntimeError(f"tesseract could not load {langs}")
        lib.TessBaseAPISetVariable(self.api, b"debug_file", b"/dev/null")

    def words(self, image, psm=PSM_AUTO):
        self.lib.TessBaseAPISetPageSegMode(self.api, psm)
        data = image.tobytes()
        self.lib.TessBaseAPISetImage(self.api, data, image.width, image.height, 3, image.width * 3)
        self.lib.TessBaseAPISetSourceResolution(self.api, int(DPI))
        ptr = self.lib.TessBaseAPIGetTsvText(self.api, 0)
        if not ptr:
            raise RuntimeError("tesseract returned nothing")
        try:
            return parse_tsv(ctypes.string_at(ptr).decode("utf-8", errors="replace"))
        finally:
            self.lib.TessDeleteText(ptr)


class ProcessEngine:
    """The tesseract binary, when the library can't be loaded."""

    def __init__(self, langs):
        self.langs = langs

    def words(self, image, psm=PSM_AUTO):
        import io
        png = io.BytesIO()
        image.save(png, format="PNG")
        result = subprocess.run(
            ["tesseract", "-", "-", "-l", self.langs, "--psm", str(psm), "--dpi", DPI, "tsv"],
            input=png.getvalue(), capture_output=True, check=False,
        )
        if result.returncode != 0:
            raise RuntimeError(result.stderr.decode(errors="replace").strip() or "tesseract failed")
        return parse_tsv(result.stdout.decode("utf-8", errors="replace"))


def group_lines(words):
    lines = {}
    for word in words:
        lines.setdefault((word["block"], word["par"], word["line"]), []).append(word)
    result = []
    for key, items in lines.items():
        items.sort(key=lambda w: w["x"])
        result.append({
            "block": key[0], "words": items,
            "x0": min(w["x"] for w in items), "x1": max(w["x"] + w["w"] for w in items),
            "y0": min(w["y"] for w in items), "y1": max(w["y"] + w["h"] for w in items),
            # Tallest word: a median drops to 4 px on a line like `return ""`.
            "height": max(w["h"] for w in items),
            "text": " ".join(w["text"] for w in items),
        })
    return result


def visual_lines(words):
    """Sparse mode splits a line into fragments: merge those that share a
    baseline and sit close together, then order top to bottom, left to right."""
    merged = []
    for line in sorted(group_lines(words), key=lambda l: (l["y0"], l["x0"])):
        for other in merged:
            overlap = min(line["y1"], other["y1"]) - max(line["y0"], other["y0"])
            gap = line["x0"] - other["x1"]
            if overlap > 0.5 * min(line["y1"] - line["y0"], other["y1"] - other["y0"]) \
                    and -2 < gap < 1.5 * max(line["height"], other["height"]):
                other["words"] += line["words"]
                other["x1"] = max(other["x1"], line["x1"])
                other["y0"], other["y1"] = min(other["y0"], line["y0"]), max(other["y1"], line["y1"])
                break
        else:
            merged.append(dict(line, words=list(line["words"])))
    rows = []
    for line in sorted(merged, key=lambda l: (l["y0"] + l["y1"]) / 2):
        center = (line["y0"] + line["y1"]) / 2
        if rows and abs(center - rows[-1][0]) < 0.5 * line["height"]:
            rows[-1][1].append(line)
        else:
            rows.append((center, [line]))
    return [line for _, row in rows for line in sorted(row, key=lambda l: l["x0"])]


def plausible(words):
    """Sparse mode also "reads" swatches and icons: drop symbol-only words and
    boxes far taller or wider per character than the text around them."""
    words = [w for w in words if any(c.isalnum() for c in w["text"])]
    if len(words) < 3:
        return words
    height = statistics.median(w["h"] for w in words)
    width = statistics.median(w["w"] / len(w["text"]) for w in words)
    return [w for w in words if w["h"] <= 2.5 * height and w["w"] / len(w["text"]) <= 3 * width]


def cjk(char):
    return "⺀" <= char <= "鿿" or "가" <= char <= "힯" or "＀" <= char <= "￯"


def code_like(line):
    text = line["text"]
    symbols = sum(not c.isalnum() and not c.isspace() for c in text)
    return bool(CODE_END.search(text)) or symbols >= max(3, 0.25 * len(text))


def split_paragraphs(lines):
    """Paragraph breaks from geometry: tesseract's own are unreliable on UIs."""
    paragraphs = []
    for line in lines:
        prev = paragraphs[-1][-1] if paragraphs else None
        if prev is None or line["block"] != prev["block"] \
                or line["y0"] - prev["y1"] > max(line["height"], prev["height"]) \
                or max(line["height"], prev["height"]) > 1.5 * min(line["height"], prev["height"]):
            paragraphs.append([line])
        else:
            paragraphs[-1].append(line)
    return paragraphs


def advance(words):
    """Monospace advance: the slope of ink width over length. Ink width alone
    runs short of n advances by about one glyph's side bearings."""
    points = [(len(w["text"]), w["w"]) for w in words]
    if len({n for n, _ in points}) < 3:
        return char_width(words)
    mean_n = sum(n for n, _ in points) / len(points)
    mean_w = sum(w for _, w in points) / len(points)
    spread = sum((n - mean_n) ** 2 for n, _ in points)
    slope = sum((n - mean_n) * (w - mean_w) for n, w in points) / spread
    return slope if slope > 1 else char_width(words)


def render_code(paragraph, char_width):
    left = min(line["x0"] for line in paragraph)
    out = []
    for line in paragraph:
        text = " " * round((line["x0"] - left) / char_width)
        for i, word in enumerate(line["words"]):
            if i:
                gap = word["x"] - (line["words"][i - 1]["x"] + line["words"][i - 1]["w"])
                # The gap's ink-to-ink width includes side bearings too.
                text += " " * max(1, int(gap / char_width + 0.3))
            text += word["text"]
        out.append(text)
    return "\n".join(out)


def char_width(words):
    sized = [w["w"] / len(w["text"]) for w in words if len(w["text"]) >= 3] \
        or [w["w"] / len(w["text"]) for w in words]
    return statistics.median(sized) or 1


def render_prose(paragraph, char_width, right):
    left = min(line["x0"] for line in paragraph)
    text = ""
    item_x = None
    for i, line in enumerate(paragraph):
        chunk = line["text"]
        bullet = BULLET.match(chunk)
        # A list item's wrapped lines hang under its text, right of the bullet.
        hanging = not bullet and item_x is not None and line["x0"] > item_x + char_width / 2
        if bullet:
            item_x = line["x0"]
        elif not hanging:
            item_x = None
        if bullet:
            # Nested lists: keep the bullet's indent relative to the paragraph.
            chunk = "  " * round((line["x0"] - left) / (2 * char_width)) + chunk
        if i == 0:
            text = chunk
            continue
        prev = paragraph[i - 1]
        # A line wraps only when the next line's first word did not fit on it.
        room = right - prev["x1"] - char_width
        wrapped = line["words"][0]["w"] > room - 2 * char_width
        if bullet or not (wrapped or hanging):
            text += "\n" + chunk
        elif text.endswith("-") and len(text) > 1 and text[-2].isalpha() and chunk[:1].islower():
            text = text[:-1] + chunk
        elif cjk(text[-1]) and cjk(chunk[0]):
            text += chunk
        else:
            text += " " + chunk
    return text


def reflow(words):
    lines = group_lines(words)
    if not lines:
        return ""
    width = char_width(words)
    out = []
    for paragraph in split_paragraphs(lines):
        left = min(line["x0"] for line in paragraph)
        # The column's right edge, not the paragraph's: otherwise two short
        # lines on their own look like a wrapped paragraph.
        right = max(line["x1"] for line in lines if abs(line["x0"] - left) <= 2 * width)
        indents = {round((line["x0"] - paragraph[0]["x0"]) / width) for line in paragraph}
        coded = sum(code_like(line) for line in paragraph)
        is_code = coded >= max(1, 0.4 * len(paragraph)) and (len(paragraph) > 1 or coded) \
            and (len(indents) > 1 or coded >= 0.6 * len(paragraph))
        if is_code:
            # Code is usually monospace, at its own size.
            out.append(render_code(paragraph, advance([w for line in paragraph for w in line["words"]])))
        else:
            out.append(render_prose(paragraph, width, max(right, max(line["x1"] for line in paragraph))))
    return "\n\n".join(out)


class Requests:
    """The newest text request plus every word request from stdin."""

    def __init__(self):
        self.cond = threading.Condition()
        self.text = None
        self.words = deque()
        self.closed = False

    def feed(self, stream):
        for line in stream:
            parts = line.split()
            kind = "text"
            if len(parts) == 6 and parts[1] == "words":
                kind = "words"
                del parts[1]
            if len(parts) != 5:
                continue
            try:
                request = [int(float(p)) for p in parts]
            except ValueError:
                continue
            with self.cond:
                if kind == "words":
                    self.words.append(request)
                else:
                    self.text = request
                self.cond.notify()
        with self.cond:
            self.closed = True
            self.cond.notify()

    def take(self):
        """(kind, request), the live text one first; None once stdin closes."""
        with self.cond:
            while self.text is None and not self.words and not self.closed:
                self.cond.wait()
            if self.text is not None:
                request, self.text = self.text, None
                return "text", request
            if self.words:
                return "words", self.words.popleft()
            return None



def emit(payload):
    print(json.dumps(payload, ensure_ascii=False), flush=True)


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    image = Image.open(sys.argv[1])
    if image.mode.startswith("I"):
        # 16-bit grayscale: a plain convert("RGB") clips it to white.
        image = image.point(lambda v: v / 256).convert("L")
    image = image.convert("RGB")
    langs = languages()
    try:
        engine = LibraryEngine(langs)
    except (OSError, AttributeError, RuntimeError):
        engine = ProcessEngine(langs)

    requests = Requests()
    threading.Thread(target=requests.feed, args=(sys.stdin,), daemon=True).start()

    while (taken := requests.take()) is not None:
        kind, (seq, x, y, w, h) = taken
        box = (max(0, x), max(0, y), min(image.width, x + w), min(image.height, y + h))
        if box[2] - box[0] < 4 or box[3] - box[1] < 4:
            emit({"seq": seq, kind: "" if kind == "text" else []})
            continue
        crop = image.crop(box)
        scale = 1.0
        if crop.width * crop.height * UPSCALE * UPSCALE <= UPSCALE_MAX_PIXELS:
            scale = UPSCALE
            crop = crop.resize((round(crop.width * UPSCALE), round(crop.height * UPSCALE)),
                               Image.Resampling.BILINEAR)
        try:
            words = engine.words(crop, PSM_AUTO if kind == "text" else PSM_SPARSE)
        except Exception as error:  # noqa: BLE001 - reported to the UI
            emit({"seq": seq, "error": str(error)})
            continue
        if kind == "text":
            emit({"seq": seq, "text": reflow(words).strip()})
            continue
        boxes = []
        for index, line in enumerate(visual_lines(plausible(words))):
            for word in line["words"]:
                boxes.append({
                    "x": round(box[0] + word["x"] / scale), "y": round(box[1] + word["y"] / scale),
                    "w": round(word["w"] / scale), "h": round(word["h"] / scale),
                    "text": word["text"], "line": index, "block": word["block"],
                })
        emit({"seq": seq, "words": boxes})


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, BrokenPipeError):
        pass
