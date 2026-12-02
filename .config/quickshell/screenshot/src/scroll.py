#!/usr/bin/env python3
"""Scrolling-screenshot stitcher for the screenshot tool.

    scroll.py [--preview PATH] [--preview-height N]

The tool captures the same screen region over and over while the user
scrolls the app underneath, and feeds the frames here. Commands on stdin,
one JSON reply line each on stdout:

  frame PATH          -> {"ok": true, "height": H, "width": W, "frames": N,
                          "shift": S, "preview": PATH_OR_EMPTY}
                         S is the number of rows added (0: no movement, or
                         scrolled back up). With --preview, a fresh preview
                         is written after every frame that added rows.
                      -> {"ok": false, "reason": "lost" | "full" | "size" | "read"}
                         lost: no overlap with the last accepted frame (jumped
                         too far, or scrolled up past it); nothing is appended
                         and the next frame is matched against the same
                         reference again.
  preview PATH MAXH   -> {"preview": PATH}  downscaled PNG, height <= MAXH
  done OUT            -> {"done": OUT}      full PNG, then exit

Scrolling back up is ignored: a frame whose content sits above the last
accepted frame adds nothing and the reference stays put, so scrolling down
again continues where the stitch ends.

Rows that stay identical at the top and bottom on the first movement are a
sticky header / footer: they are left out of matching and appending, and the
result is the first frame's header + the scrolled body + the last frame's
footer. A fixed side column can't be removed this way; it is only left out of
matching, so it repeats down the result.
"""
import json
import sys

import cv2
import numpy as np

BINS = 128              # columns of the per-row signature
MAX_HEIGHT = 30000
EQUAL_ROW = 1.0         # mean |diff| below which two signature rows are "the same"
MATCH_LIMIT = 5.0       # mean |diff| over the overlap above which a shift is rejected
TRIM = 0.75             # share of best-matching overlap rows the error is taken over
MIN_OVERLAP = 24
PREVIEW_WIDTH = 320


def signature(img):
    """Per-row column means: exact in y, cheap and blur-tolerant in x."""
    gray = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY)
    return cv2.resize(gray, (BINS, gray.shape[0]), interpolation=cv2.INTER_AREA).astype(np.float32)


def row_diff(a, b, cols):
    return np.abs(a[:, cols] - b[:, cols]).mean(axis=1)


def overlap_error(a, b):
    """Mean row difference over the best TRIM of the rows: a hover highlight,
    an animation or a header that turned sticky changes a band of rows, and
    must not outweigh the rest of the overlap."""
    rows = np.abs(a - b).mean(axis=1)
    keep = max(1, int(rows.size * TRIM))
    return np.partition(rows, keep - 1)[:keep].mean()


class Stitcher:
    def __init__(self):
        self.first = None        # full first frame, until the layout is known
        self.ref = None          # last accepted frame (BGR)
        self.ref_sig = None
        self.header = self.footer = None   # row counts, set on first movement
        self.cols = np.arange(BINS)
        self.chunks = []         # body rows, full resolution
        self.small = []          # the same chunks at PREVIEW_WIDTH
        self.height = 0          # body height
        self.frames = 0
        self.last_shift = 0
        self.last = None         # last accepted frame, for its footer

    def total_height(self):
        if self.header is None:
            return self.first.shape[0] if self.first is not None else 0
        return self.header + self.height + self.footer

    def width(self):
        return self.first.shape[1] if self.first is not None else 0

    def _append(self, rows):
        self.chunks.append(rows)
        h = max(1, round(rows.shape[0] * PREVIEW_WIDTH / rows.shape[1]))
        self.small.append(cv2.resize(rows, (PREVIEW_WIDTH, h), interpolation=cv2.INTER_AREA))
        self.height += rows.shape[0]

    def _learn_layout(self, sig, new_sig):
        """Header/footer and static columns, from the first pair that differs."""
        h = sig.shape[0]
        same = row_diff(sig, new_sig, self.cols) < EQUAL_ROW
        cap = int(h * 0.4)
        header = int(np.argmin(same)) if not same.all() else 0
        footer = int(np.argmin(same[::-1])) if not same.all() else 0
        self.header, self.footer = min(header, cap), min(footer, cap)
        body = slice(self.header, h - self.footer)
        moving = np.abs(sig[body] - new_sig[body]).max(axis=0) >= EQUAL_ROW
        if moving.sum() >= BINS // 8:
            self.cols = np.nonzero(moving)[0]
        self._append(self.first[body])

    def _shift(self, p, n):
        """Rows the body moved up between bodies p and n (negative: down)."""
        hb = p.shape[0]
        t = int(min(160, max(32, hb // 6)))
        if hb < t + MIN_OVERLAP:
            return None
        window = np.convolve(n.std(axis=1), np.ones(t), "valid")
        if window.max() < t * 2.0:
            # Featureless frame: only "unchanged" is provable.
            return 0 if np.abs(p - n).mean() < EQUAL_ROW else None
        # Strips of the new frame are looked up in the reference; one high up
        # reaches the largest shifts, so try a few, favouring the top and
        # skipping blank ones.
        weight = window * (1.0 - 0.5 * np.arange(window.size) / max(1, window.size - 1))
        strips = []
        for b in np.argsort(weight)[::-1]:
            if window[b] < t * 2.0 or len(strips) == 3:
                break
            if all(abs(int(b) - c) >= t for c in strips):
                strips.append(int(b))
        shifts = set()
        for b in strips:
            res = cv2.matchTemplate(p, n[b:b + t], cv2.TM_SQDIFF)[:, 0]
            # Several minima: a repeated pattern (identical list rows) matches
            # more than once; the whole-overlap check below picks the copy.
            taken = []
            for y in np.argsort(res)[:48]:
                if all(abs(int(y) - c) > 3 for c in taken):
                    taken.append(int(y))
                if len(taken) == 4:
                    break
            shifts.update(y - b for y in taken)
        best, best_err = None, None
        for s in shifts:
            if hb - abs(s) < MIN_OVERLAP:
                continue
            err = overlap_error(p[s:], n[:hb - s]) if s >= 0 else overlap_error(p[:hb + s], n[-s:])
            if best_err is None or err < best_err - 0.05 or (
                    abs(err - best_err) <= 0.05 and abs(s - self.last_shift) < abs(best - self.last_shift)):
                best, best_err = s, err
        if best is None or best_err > MATCH_LIMIT:
            return None
        return best

    def frame(self, path):
        img = cv2.imread(path, cv2.IMREAD_COLOR)
        if img is None:
            return {"ok": False, "reason": "read"}
        if self.first is None:
            self.first = self.ref = self.last = img
            self.ref_sig = signature(img)
            self.frames = 1
            return self._ok(0)
        if img.shape != self.first.shape:
            return {"ok": False, "reason": "size"}
        sig = signature(img)
        if self.header is None:
            if (row_diff(self.ref_sig, sig, self.cols) < EQUAL_ROW).all():
                return self._ok(0)
            self._learn_layout(self.ref_sig, sig)
        body = slice(self.header, img.shape[0] - self.footer)
        p = self.ref_sig[body][:, self.cols]
        n = sig[body][:, self.cols]
        s = self._shift(p, n)
        if s is None:
            return {"ok": False, "reason": "lost"}
        if s <= 0:
            return self._ok(0)
        if self.total_height() + s > MAX_HEIGHT:
            return {"ok": False, "reason": "full"}
        hb = p.shape[0]
        self._append(img[body][hb - s:])
        self.ref, self.ref_sig, self.last = img, sig, img
        self.last_shift = s
        self.frames += 1
        return self._ok(s)

    def _ok(self, shift):
        preview = ""
        if shift and PREVIEW_PATH:
            preview = self.preview(PREVIEW_PATH, PREVIEW_HEIGHT)
        return {"ok": True, "height": self.total_height(), "width": self.width(),
                "frames": self.frames, "shift": shift, "preview": preview}

    def _parts(self, small):
        """Header, body chunks and footer, in order."""
        if self.header is None:
            return [self.first]
        h = self.last.shape[0]
        head = self.first[:self.header]
        foot = self.last[h - self.footer:]
        if small:
            scale = PREVIEW_WIDTH / self.first.shape[1]
            fit = lambda im: cv2.resize(im, (PREVIEW_WIDTH, max(1, round(im.shape[0] * scale))),
                                        interpolation=cv2.INTER_AREA) if im.shape[0] else im[:, :PREVIEW_WIDTH]
            return [fit(head)] + self.small + [fit(foot)]
        return [head] + self.chunks + [foot]

    def preview(self, path, max_h):
        if self.first is None:
            return ""
        parts = self._parts(small=True)
        if self.header is None:
            im = parts[0]
            parts = [cv2.resize(im, (PREVIEW_WIDTH, max(1, round(im.shape[0] * PREVIEW_WIDTH / im.shape[1]))),
                                interpolation=cv2.INTER_AREA)]
        img = np.vstack([p for p in parts if p.shape[0]])
        if img.shape[0] > max_h:
            img = cv2.resize(img, (max(1, round(img.shape[1] * max_h / img.shape[0])), max_h),
                             interpolation=cv2.INTER_AREA)
        cv2.imwrite(path, img, [cv2.IMWRITE_PNG_COMPRESSION, 1])
        return path

    def save(self, path):
        if self.first is None:
            return False
        img = np.vstack([p for p in self._parts(small=False) if p.shape[0]])
        return cv2.imwrite(path, img, [cv2.IMWRITE_PNG_COMPRESSION, 1])


PREVIEW_PATH = ""
PREVIEW_HEIGHT = 600


def emit(payload):
    print(json.dumps(payload), flush=True)


def main():
    global PREVIEW_PATH, PREVIEW_HEIGHT
    args = sys.argv[1:]
    while args:
        flag = args.pop(0)
        if flag == "--preview" and args:
            PREVIEW_PATH = args.pop(0)
        elif flag == "--preview-height" and args:
            PREVIEW_HEIGHT = int(args.pop(0))
        else:
            sys.exit(__doc__)
    stitcher = Stitcher()
    for line in sys.stdin:
        cmd, _, rest = line.strip().partition(" ")
        if cmd == "frame" and rest:
            emit(stitcher.frame(rest))
        elif cmd == "preview":
            path, _, max_h = rest.rpartition(" ")
            try:
                emit({"preview": stitcher.preview(path, int(max_h))})
            except ValueError:
                emit({"error": "usage: preview PATH MAXH"})
        elif cmd == "done" and rest:
            emit({"done": rest if stitcher.save(rest) else ""})
            return


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, BrokenPipeError):
        pass
