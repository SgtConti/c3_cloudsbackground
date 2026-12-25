#!/usr/bin/env python3
"""Draws clouds-noise.png, the tiling noise the effect reads when "Stored noise" is on.

    python3 tools/make_noise.py

Every channel wraps on all four edges, because every lattice it is built from does.

  R  puffs    cellular noise turned inside out: round heads that touch, with smaller
              heads on them. The body of cumulus and storm clouds.
  G  weather  slow gradient noise. Where there is cloud at all, and how it is bent.
  B  fibres   fine gradient noise, folded into soft creases. Edges and wisps.

Alpha stays at 1: Construct multiplies colour by alpha when it loads an image, which
would spoil the other three. Each channel is spread evenly over 0 to 1 (its histogram
is flat), so "density 60 %" in the shader really does mean about 60 % of the sky.
"""
from pathlib import Path

import numpy as np
from PIL import Image

N = 1024  # the shaders count on this size
rng = np.random.default_rng(20261224)
axis = (np.arange(N) + 0.5) / N
X, Y = np.meshgrid(axis, axis)


def gradient(cells):
    """Tiling gradient noise with `cells` lattice cells along each side."""
    angle = rng.uniform(0, 2 * np.pi, (cells, cells))
    gx, gy = np.cos(angle), np.sin(angle)
    u, v = X * cells, Y * cells
    x0, y0 = np.floor(u).astype(int), np.floor(v).astype(int)
    fx, fy = u - x0, v - y0

    def corner(dx, dy):
        i, j = (y0 + dy) % cells, (x0 + dx) % cells
        return gx[i, j] * (fx - dx) + gy[i, j] * (fy - dy)

    sx = fx * fx * fx * (fx * (fx * 6 - 15) + 10)
    sy = fy * fy * fy * (fy * (fy * 6 - 15) + 10)
    top = corner(0, 0) * (1 - sx) + corner(1, 0) * sx
    low = corner(0, 1) * (1 - sx) + corner(1, 1) * sx
    return top * (1 - sy) + low * sy


def cellular(cells):
    """Tiling distance to the nearest of one jittered point per cell, 0 at the point."""
    px, py = rng.uniform(0.05, 0.95, (2, cells, cells))
    u, v = X * cells, Y * cells
    x0, y0 = np.floor(u).astype(int), np.floor(v).astype(int)
    best = np.full((N, N), 9.0)
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            i, j = (y0 + dy) % cells, (x0 + dx) % cells
            best = np.minimum(best, (x0 + dx + px[i, j] - u) ** 2 + (y0 + dy + py[i, j] - v) ** 2)
    return np.sqrt(best)


def octaves(source, start, count, gain):
    total, amp = np.zeros((N, N)), 1.0
    for k in range(count):
        total += source(start << k) * amp
        amp *= gain
    return total


def flat(a):
    """Even out the histogram to 0..1."""
    order = np.empty(a.size)
    order[np.argsort(a, axis=None)] = np.linspace(0, 1, a.size)
    return order.reshape(a.shape)


puffs = flat(flat(-octaves(cellular, 6, 5, 0.52)) + 0.55 * flat(octaves(gradient, 5, 6, 0.55)))
weather = flat(octaves(gradient, 4, 5, 0.42))
fibres = flat(octaves(lambda c: -np.abs(gradient(c)), 8, 6, 0.62))

rgb = np.stack([puffs, weather, fibres], -1)
out = Path(__file__).resolve().parent.parent / "clouds-noise.png"
Image.fromarray((rgb * 255 + 0.5).astype(np.uint8), "RGB").save(out, optimize=True)
edge = max(np.abs(rgb[0] - rgb[-1]).mean(), np.abs(rgb[:, 0] - rgb[:, -1]).mean())
step = np.abs(np.diff(rgb, axis=0)).mean()
print(f"{out} {N}x{N}, {out.stat().st_size // 1024} KiB; wrap seam {edge:.4f} against {step:.4f} between ordinary rows")
