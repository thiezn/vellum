#!/usr/bin/env python3
"""Draws the app icon's layers: a cube in two-point perspective whose construction lines run on to their vanishing points.

    python3 Tools/icon.py src/vellum/vellum/AppIcon.icon
"""
import json, math, sys
from pathlib import Path

out = Path(sys.argv[1]); (out / 'Assets').mkdir(parents=True, exist_ok=True)
yaw, pitch, far, wide = math.radians(35), 0.50, 7.6, 540

def film(x, y, z):
    """The cube (each side -1..1) seen from above through an upright picture plane, so that uprights stay upright."""
    X, Z = x * math.cos(yaw) - z * math.sin(yaw), x * math.sin(yaw) + z * math.cos(yaw)
    return X / (far - Z), (pitch * far - y) / (far - Z)

_corners = [film(x, y, z) for x in (-1, 1) for y in (-1, 1) for z in (-1, 1)]
_lo, _hi = [min(c[i] for c in _corners) for i in (0, 1)], [max(c[i] for c in _corners) for i in (0, 1)]
_k = wide / (_hi[0] - _lo[0])
def see(x, y, z):
    """The same, fitted to the middle of the icon, 1024 wide."""
    u, v = film(x, y, z)
    return 512 + (u - (_lo[0] + _hi[0]) / 2) * _k, 516 + (v - (_lo[1] + _hi[1]) / 2) * _k

near, right, left, back = (1, 1), (1, -1), (-1, 1), (-1, -1)
P = lambda c, y: see(c[0], y, c[1])
def along(a, b, before, after):
    dx, dy = b[0] - a[0], b[1] - a[1]
    return (a[0] - dx * before, a[1] - dy * before), (b[0] + dx * after, b[1] + dy * after)
def f(v): return f'{v:.1f}'
def poly(points, fill, opacity): return f'<polygon points="{" ".join(f(x) + "," + f(y) for x, y in points)}" fill="{fill}" fill-opacity="{opacity}"/>'
def mark(a, b, wide, thin, colour, opacity=1):
    """A pencil stroke that is pressed in the middle and lifts at its ends."""
    dx, dy = b[0] - a[0], b[1] - a[1]; l = math.hypot(dx, dy); nx, ny = -dy / l, dx / l
    side = lambda s: [(a[0] + dx * t + nx * s * (thin + (wide - thin) * math.sin(math.pi * t) ** 0.6) / 2, a[1] + dy * t + ny * s * (thin + (wide - thin) * math.sin(math.pi * t) ** 0.6) / 2) for t in [i / 16 for i in range(17)]]
    return poly(side(1) + side(-1)[::-1], colour, opacity)
def svg(name, body): (out / 'Assets' / f'{name}.svg').write_text(f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">\n' + '\n'.join(body) + '\n</svg>\n')

ink, red = '#26262B', '#A8432B'
top, low = 1, -1
edges = [(near, right, top), (near, left, top), (near, right, low), (near, left, low), (left, back, top), (right, back, top)]
guides = [mark(*along(P(a, y), P(b, y), 0.32, 1.5), 9, 5, ink, 0.42) for a, b, y in edges[:4]]
guides += [mark(*along(P(a, y), P(b, y), 0.2, 0.5), 9, 5, ink, 0.42) for a, b, y in edges[4:]]
guides += [mark(*along(P(c, top), P(c, low), 0.2, 0.2), 9, 5, ink, 0.42) for c in (near, left, right)]
svg('construction', guides)
svg('shade', [poly([P(near, top), P(right, top), P(right, low), P(near, low)], red, 1)])
svg('contour', [mark(*along(P(a, y), P(b, y), 0.02, 0.02), 27, 15, ink) for a, b, y in edges] + [mark(*along(P(c, top), P(c, low), 0.02, 0.02), w, 15, ink) for c, w in ((near, 24), (left, 30), (right, 30))])

def layer(name, dark=None):
    """On a dark icon the graphite becomes white pencil."""
    return {'image-name': f'{name}.svg', 'name': name, **({'fill-specializations': [{'appearance': 'dark', 'value': {'solid': dark}}, {'appearance': 'tinted', 'value': {'solid': dark}}]} if dark else {})}
white = 'srgb:0.95000,0.93000,0.88000,1.00000'
(out / 'icon.json').write_text(json.dumps({
    'fill-specializations': [
        {'value': {'linear-gradient': ['srgb:0.99000,0.98200,0.96000,1.00000', 'srgb:0.93500,0.91000,0.86500,1.00000']}},
        {'appearance': 'dark', 'value': {'linear-gradient': ['srgb:0.19000,0.18500,0.18000,1.00000', 'srgb:0.10500,0.10200,0.10000,1.00000']}},
    ],
    'groups': [
        {'layers': [layer('contour', white)], 'shadow': {'kind': 'neutral', 'opacity': 0.35}, 'translucency': {'enabled': False, 'value': 0.5}, 'specular': False},
        {'layers': [layer('shade')], 'shadow': {'kind': 'neutral', 'opacity': 0.25}, 'translucency': {'enabled': True, 'value': 0.25}},
        {'layers': [layer('construction', white)], 'shadow': {'kind': 'none', 'opacity': 0.5}, 'translucency': {'enabled': False, 'value': 0.5}, 'specular': False},
    ],
    'supported-platforms': {'squares': 'shared'},
}, indent=2) + '\n')
