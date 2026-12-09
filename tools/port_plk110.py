"""Builds module/payload/camera_unit_config from the OnePlus 15 stock file.

The stock config has no gr_mode / retro_camera_mode: the GR and POP modes are not part of
this device's camera policy. Everything else (lens groups, usecases, streams) must stay exactly
as the device ships it, so this script edits the stock JSON in place instead of replacing it
with the Find X9 Ultra file.

Usage: python tools/port_plk110.py <stock-dir> <payload-dir>
  stock-dir   extracted stock /odm tree (contains etc/camera/config/...)
  payload-dir module/payload
"""
import json
import os
import sys

# Mode ids the camera resolves through mode_operation_mode. professional_mode uses 8009, and the
# ported GR mode rides the same operation (see docs/MODULE.md).
MODE_IDS = {
    "gr_mode": "8009",
    "retro_camera_mode": "8001",
}

# Lenses that may open the ported modes. Only keys already present in mode_type_list are extended.
GR_LENSES = ["rear_main", "rear_wide", "rear_tele", "rear_sat"]


def load(path):
    with open(path, encoding="utf-8") as fh:
        return json.load(fh)


def add_modes(cfg):
    ops = cfg.setdefault("mode_operation_mode", {})
    added = []
    for name, mid in MODE_IDS.items():
        if name not in ops:
            ops[name] = mid
            added.append(name)

    lists = cfg.get("mode_type_list", {})
    for lens in GR_LENSES:
        modes = lists.get(lens)
        if modes is None:
            continue
        for name in MODE_IDS:
            if name not in modes:
                modes.append(name)
    return added


def add_capture_streams(cfg):
    """POP and GR capture like photo_mode, so point them at the same stream numbers."""
    streams = cfg.get("capture_stream_number")
    if not isinstance(streams, dict):
        return []
    base = streams.get("photo_mode")
    if base is None:
        return []
    added = []
    for name in MODE_IDS:
        if name not in streams:
            streams[name] = json.loads(json.dumps(base))
            added.append(name)
    return added


def render(cfg, indent=2):
    """Same shape as the stock file: two-space indent, blank line between sections,
    inline arrays for the flat lists the camera writes that way."""
    lines = []
    keys = list(cfg.keys())
    for idx, key in enumerate(keys):
        value = cfg[key]
        body = json.dumps(value, ensure_ascii=False, indent=indent)
        body = _inline_leaf_arrays(body, indent)
        body = body.replace("\n", "\n" + " " * indent)
        comma = "," if idx < len(keys) - 1 else ""
        lines.append(" " * indent + json.dumps(key) + ":" + body + comma)
        if idx < len(keys) - 1:
            lines.append("")
    return "{\n" + "\n".join(lines) + "\n}"


def _inline_leaf_arrays(text, indent):
    """Collapse arrays that contain only scalars into a single line, matching the stock layout."""
    import re

    pattern = re.compile(r"\[\s*\n((?:\s*\"[^\"\n]*\"\s*,?\s*\n)+)\s*\]")

    def collapse(match):
        items = [s.strip().rstrip(",") for s in match.group(1).strip().split("\n") if s.strip()]
        return "[" + ", ".join(items) + "]"

    prev = None
    while prev != text:
        prev = text
        text = pattern.sub(collapse, text)
    return text


def main():
    stock_dir, payload_dir = sys.argv[1], sys.argv[2]
    stock = os.path.join(stock_dir, "etc", "camera", "config", "camera_unit_config")
    out = os.path.join(payload_dir, "camera_unit_config")

    cfg = load(stock)
    a1 = add_modes(cfg)
    a2 = add_capture_streams(cfg)

    os.makedirs(payload_dir, exist_ok=True)
    with open(out, "w", encoding="utf-8") as fh:
        fh.write(render(cfg) + "\n")

    print("stock bytes :", os.path.getsize(stock))
    print("output bytes:", os.path.getsize(out))
    print("mode_operation_mode added:", a1)
    print("capture_stream_number added:", a2)

    reparsed = load(out)
    assert reparsed["mode_operation_mode"]["gr_mode"] == "8009"
    print("reparse ok")
