#!/usr/bin/env python3
"""CI helper: audit the sample DXF with ezdxf and render it to PNG."""
import sys
import ezdxf
from ezdxf.addons.drawing import matplotlib as mdraw

path = sys.argv[1]
doc = ezdxf.readfile(path)
auditor = doc.audit()
print(f"DXF {doc.dxfversion}: {len(auditor.errors)} errors, {len(auditor.fixes)} fixes")
for e in auditor.errors:
    print("  error:", e.message)
msp = doc.modelspace()
counts = {}
for e in msp:
    counts[(e.dxftype(), e.dxf.layer)] = counts.get((e.dxftype(), e.dxf.layer), 0) + 1
for k in sorted(counts):
    print(f"  {k[0]:6s} {k[1]:16s} {counts[k]}")
mdraw.qsave(msp, path.replace(".dxf", "_dxf.png"), bg="#FFFFFF", dpi=110)
if auditor.errors:
    sys.exit(1)
