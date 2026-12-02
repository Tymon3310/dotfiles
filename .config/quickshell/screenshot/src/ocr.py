#!/usr/bin/env python3
"""Live OCR worker for the screenshot tool's text mode.

    ocr.py IMAGE

Reads "SEQ X Y W H" lines (image pixels) on stdin and prints one JSON line
per answered request: {"seq": N, "text": "..."} or {"seq": N, "error": "..."}.
Only the newest request is worked on; older ones still queued are dropped.

Settings follow hyprscreenshot (hyprwm's screenshot tool): page segmentation
3 (others mix up columns), 192 dpi (otherwise tesseract guesses), and a 1.5x
upscale for scale-1 captures. Languages: $QS_OCR_LANGS, default pol+eng
(whichever of them is installed).
"""
import ctypes
import ctypes.util
import json
import os
import subprocess
import sys
import threading

from PIL import Image

PSM_AUTO = 3
DPI = "192"
UPSCALE = 1.5
# Past this many pixels the upscale costs more than it gains.
UPSCALE_MAX_PIXELS = 3_000_000
TESSDATA_DIRS = [os.environ.get("TESSDATA_PREFIX", ""), "/usr/share/tessdata"]


def languages():
    wanted = os.environ.get("QS_OCR_LANGS")
    if wanted:
        return wanted
    installed = [lang for lang in ("pol", "eng")
                 if any(d and os.path.exists(os.path.join(d, f"{lang}.traineddata"))
                        for d in TESSDATA_DIRS)]
    return "+".join(installed) or "eng"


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
        lib.TessBaseAPIGetUTF8Text.argtypes = [ctypes.c_void_p]
        lib.TessBaseAPIGetUTF8Text.restype = ctypes.c_void_p
        lib.TessDeleteText.argtypes = [ctypes.c_void_p]
        self.lib = lib
        self.api = lib.TessBaseAPICreate()
        lib.TessBaseAPISetVariable(self.api, b"debug_file", b"/dev/null")
        if lib.TessBaseAPIInit3(self.api, None, langs.encode()) != 0:
            raise RuntimeError(f"tesseract could not load {langs}")
        lib.TessBaseAPISetVariable(self.api, b"debug_file", b"/dev/null")
        lib.TessBaseAPISetPageSegMode(self.api, PSM_AUTO)

    def read(self, image):
        data = image.tobytes()
        self.lib.TessBaseAPISetImage(self.api, data, image.width, image.height, 3, image.width * 3)
        self.lib.TessBaseAPISetSourceResolution(self.api, int(DPI))
        ptr = self.lib.TessBaseAPIGetUTF8Text(self.api)
        if not ptr:
            raise RuntimeError("tesseract returned nothing")
        try:
            return ctypes.string_at(ptr).decode("utf-8", errors="replace")
        finally:
            self.lib.TessDeleteText(ptr)


class ProcessEngine:
    """The tesseract binary, when the library can't be loaded."""

    def __init__(self, langs):
        self.langs = langs

    def read(self, image):
        import io
        png = io.BytesIO()
        image.save(png, format="PNG")
        result = subprocess.run(
            ["tesseract", "-", "-", "-l", self.langs, "--psm", str(PSM_AUTO), "--dpi", DPI],
            input=png.getvalue(), capture_output=True, check=False,
        )
        if result.returncode != 0:
            raise RuntimeError(result.stderr.decode(errors="replace").strip() or "tesseract failed")
        return result.stdout.decode("utf-8", errors="replace")


class Latest:
    """The newest request from stdin; older unanswered ones are overwritten."""

    def __init__(self):
        self.cond = threading.Condition()
        self.request = None
        self.closed = False

    def feed(self, stream):
        for line in stream:
            parts = line.split()
            if len(parts) != 5:
                continue
            try:
                request = [int(float(p)) for p in parts]
            except ValueError:
                continue
            with self.cond:
                self.request = request
                self.cond.notify()
        with self.cond:
            self.closed = True
            self.cond.notify()

    def take(self):
        with self.cond:
            while self.request is None and not self.closed:
                self.cond.wait()
            request, self.request = self.request, None
            return request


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

    latest = Latest()
    threading.Thread(target=latest.feed, args=(sys.stdin,), daemon=True).start()

    while (request := latest.take()) is not None:
        seq, x, y, w, h = request
        box = (max(0, x), max(0, y), min(image.width, x + w), min(image.height, y + h))
        if box[2] - box[0] < 4 or box[3] - box[1] < 4:
            emit({"seq": seq, "text": ""})
            continue
        crop = image.crop(box)
        if crop.width * crop.height * UPSCALE * UPSCALE <= UPSCALE_MAX_PIXELS:
            crop = crop.resize((round(crop.width * UPSCALE), round(crop.height * UPSCALE)),
                               Image.Resampling.BILINEAR)
        try:
            emit({"seq": seq, "text": engine.read(crop).strip()})
        except Exception as error:  # noqa: BLE001 - reported to the UI
            emit({"seq": seq, "error": str(error)})


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, BrokenPipeError):
        pass
