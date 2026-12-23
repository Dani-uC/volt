#!/usr/bin/env python3
"""Writes samples/sample_board.json in the same format the VoltSim editor
sends, so the renderer can be tried without Flutter."""
import json, math

W, H = 60.0, 40.0
cu, op, silk = {"caps": [], "rects": []}, {"caps": [], "rects": []}, {"caps": [], "rects": []}
holes, parts = [], []

def turn(rot, x, y):
    return {0: (x, y), 90: (-y, x), 180: (-x, -y), 270: (y, -x)}[rot % 360]

def add_pad(x, y, d, w, h, shape):
    if shape == 'rect':
        cu["rects"].append([x - w/2, y - h/2, x + w/2, y + h/2])
        op["rects"].append([x - w/2 - .05, y - h/2 - .05, x + w/2 + .05, y + h/2 + .05])
    else:
        r = min(w, h) / 2
        cu["caps"].append([x, y, x, y, r]); op["caps"].append([x, y, x, y, r + .05])
    holes.append([x, y, d])

def part(ref, fp, value, x, y, rot, pads, shape_first='circle', silk_rect=None):
    out = []
    for i, (px, py, d, w, h) in enumerate(pads):
        rx, ry = turn(rot, px, py)
        shape = 'rect' if (i == 0 and shape_first == 'rect') else 'circle'
        add_pad(x + rx, y + ry, d, w, h, shape)
        out.append([x + rx, y + ry, d, w, h])
    if silk_rect:
        hw, hh = silk_rect
        pts = [(-hw, -hh), (hw, -hh), (hw, hh), (-hw, hh), (-hw, -hh)]
        pts = [turn(rot, *p) for p in pts]
        for a, b in zip(pts, pts[1:]):
            silk["caps"].append([x + a[0], y + a[1], x + b[0], y + b[1], .075])
    parts.append({"ref": ref, "fp": fp, "value": value, "rot": rot, "x": x, "y": y, "pads": out})
    return out

def track(pts, w=0.4):
    for a, b in zip(pts, pts[1:]):
        cu["caps"].append([a[0], a[1], b[0], b[1], w / 2])

r2 = [(-5.08, 0, .9, 1.8, 1.8), (5.08, 0, .9, 1.8, 1.8)]
part("R1", "R_Axial", "1k", 14, 8, 0, r2, 'rect', (3.15, 1.25))
part("R2", "R_Axial", "4.7k", 14, 15, 0, r2, 'rect', (3.15, 1.25))
part("R3", "R_Axial", "220", 14, 22, 0, r2, 'rect', (3.15, 1.25))
part("D1", "D_DO-35", "1N4148", 14, 29, 0, [(-3.81, 0, .9, 1.8, 1.8), (3.81, 0, .9, 1.8, 1.8)], 'rect', (2, 1))
part("C1", "C_Disc", "100n", 36, 8, 0, [(-2.5, 0, .9, 1.8, 1.8), (2.5, 0, .9, 1.8, 1.8)], 'rect', (2.5, 1.25))
part("D2", "LED_D5.0mm", "red", 36, 17, 0, [(-1.27, 0, .9, 1.8, 1.8), (1.27, 0, .9, 1.8, 1.8)], 'rect')
part("Q1", "TO-92", "2N3904", 36, 26, 0, [(-2.54, 0, 1, 1.6, 1.9), (0, 0, 1, 1.6, 1.9), (2.54, 0, 1, 1.6, 1.9)], 'rect', (2.5, 2))
part("U1", "TO-220", "7805", 50, 12, 0, [(-2.54, 0, 1, 1.6, 1.9), (0, 0, 1, 1.6, 1.9), (2.54, 0, 1, 1.6, 1.9)], 'rect', (5, 2.25))
hdr = [(0, (i - 1.5) * 2.54, 1, 1.7, 1.7) for i in range(4)]
part("J1", "PinHeader_1x4", "conn", 53, 29, 0, hdr, 'rect', (1.27, 5.08))
part("R4", "R_Axial", "10k", 46, 36, 90, r2, 'rect', (3.15, 1.25))

track([(19.08, 8), (19.08, 15)], 0.5)
track([(8.92, 15), (6, 15), (6, 22), (8.92, 22)], 0.4)
track([(19.08, 22), (24, 22), (24, 12), (33.5, 12), (33.5, 8)], 0.6)
track([(38.5, 8), (42, 8), (42, 17), (37.27, 17)], 0.3)
track([(33.46, 26), (28, 26), (28, 29), (17.81, 29)], 0.25)

json.dump({"w": W, "h": H, "t": 1.6, "cu_top": cu, "cu_bot": {"caps": [], "rects": []},
           "open_top": op, "open_bot": op, "silk": silk, "holes": holes, "parts": parts},
          open("samples/sample_board.json", "w"))
print("ok", len(parts), "parts")
