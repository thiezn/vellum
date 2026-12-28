# /// script
# requires-python = ">=3.11,<3.14"
# dependencies = ["anny==0.6.2", "torch==2.9.1", "numpy==2.3.5"]
# ///
"""Exports the adult body of Anny as one compact file for the app, and reference meshes for the tests.

    uv run --script Tools/anny/export.py

Build time only: the app never contains Python or PyTorch. Uses Anny's Apache 2.0 code and the CC0 MakeHuman data
that comes with it. The smplx and smpl topologies and the "smpl" extra are not free and are blocked below.

File layout, little endian: "VBDY", UInt32 version, UInt32 header length, a JSON header, then a raw deflate stream with
the arrays in the header's order. Axes: Y up, facing +Z, the body's left at +X, metres.
"""
import json, os, struct, sys, tempfile, zlib
from pathlib import Path

root = Path(__file__).resolve().parents[2]
os.environ.setdefault("ANNY_CACHE_DIR", str(Path(tempfile.gettempdir()) / "vellum-anny-cache"))

import numpy as np
import torch
import anny, anny.paths
from anny.face_segmentation import get_face_segmentation_mask
from anny.models.model_data import PHENOTYPE_VARIATIONS


def blocked(*_):
    sys.exit("Anny asked for its non-commercial data. Vellum may not use it.")


anny.paths.download_noncommercial_data = blocked
anny.paths.get_anny2smplx_data_path = blocked
anny.paths.get_anny2smpl_data_path = blocked

# The body's proportion controls: a name, and the MakeHuman changes that it moves together.
CONTROLS = {
    "shoulders": ["measure-shoulder-dist-incr"],
    "chest": ["torso-scale-depth-incr", "torso-scale-horiz-incr"],
    "waist": ["measure-waist-circ-incr"],
    "hips": ["measure-hips-circ-incr"],
    "torso": ["torso-scale-vert-incr"],
    "legs": ["upperlegs-height-incr", "lowerlegs-height-incr"],
    "arms": ["measure-upperarm-length-incr", "measure-lowerarm-length-incr"],
    "neck": ["neck-scale-vert-incr"],
    "head": ["head-scale-vert-incr", "head-scale-horiz-incr", "head-scale-depth-incr"],
    "hands": ["l-hand-scale-incr", "r-hand-scale-incr"],
    "feet": ["l-foot-scale-incr", "r-foot-scale-incr"],
    "fingers": ["l-hand-fingers-length-incr", "r-hand-fingers-length-incr"],
    "jaw": ["chin-width-incr"],
    "chin": ["chin-height-incr", "chin-prominent-incr"],
    "forehead": ["forehead-scale-vert-incr"],
    "cheekbones": ["l-cheek-bones-incr", "r-cheek-bones-incr"],
}
# Children, and the variations that stay at their middle, are left out of the detailed body.
LEFT_OUT = {"newborn", "baby", "child", "mincup", "maxcup", "minfirmness", "maxfirmness"}
CONSTANT = {"african": 1 / 3, "asian": 1 / 3, "caucasian": 1 / 3, "averagecup": 1.0, "averagefirmness": 1.0}

axes = np.array([[1, 0, 0], [0, 0, 1], [0, -1, 0]], dtype=float)  # from Anny's x left, z up, facing -y
turn = lambda a: np.asarray(a, dtype=float) @ axes.T

common = dict(rig="anny", topology="anny-quads", phenotypes="all", phenotype_blendshapes="original", skinning_method="lbs")
model = anny.Anny(local_changes="default", **common)
V, B = len(model.template_vertices), model.bone_count
labels = [k for v in PHENOTYPE_VARIATIONS.values() for k in v]

# Mesh points and joint heads change with the body in the same way, so they are kept in one list.
template = turn(torch.cat([model.template_vertices, model.template_bone_heads]))
shapes = turn(torch.cat([model.blendshapes, model.bone_heads_blendshapes], dim=1))

# 1. Body shapes: products of factors, with races averaged.
mask = model.stacked_phenotype_blend_shapes_mask.numpy()
merged: dict[tuple[str, ...], np.ndarray] = {}
for i, row in enumerate(mask):
    factors = [labels[j] for j in np.flatnonzero(row > 0)]
    if LEFT_OUT & set(factors):
        continue
    weight = np.prod([CONSTANT.get(f, 1.0) for f in factors])
    key = tuple(f for f in factors if f not in CONSTANT)
    merged[key] = merged.get(key, 0) + weight * shapes[i]
keys, stack = list(merged), np.stack(list(merged.values()))

# 2. The same shapes in a smaller basis. The error is bounded over every corner of the controls.
K = len(keys)
u, s, vt = np.linalg.svd(stack.reshape(K, -1), full_matrices=False)
groups = {tuple(f for f in ("height", "proportions") if any(f in x for x in k)) for k in keys}


def coefficients(values: dict[str, float]) -> np.ndarray:
    """The weight of every shape. Mirrored in Swift by BodyShape.coefficients."""
    w = {}
    for name in ("gender", "muscle", "weight", "height", "proportions"):
        names = PHENOTYPE_VARIATIONS[name]
        x = np.clip(values[name], 0, 1) * (len(names) - 1)
        w |= {n: max(0.0, 1 - abs(x - i)) for i, n in enumerate(names)}
    w |= {"young": 1 - values["age"], "old": values["age"]}
    return np.array([np.prod([w[f] for f in k]) for k in keys])


rng = np.random.default_rng(1)
names = ("gender", "muscle", "weight", "height", "proportions", "age")
corners = [dict(zip(names, rng.choice([0, 0.5, 1], 6))) for _ in range(300)] + [dict(zip(names, rng.random(6))) for _ in range(100)]
C = np.stack([coefficients(c) for c in corners])
exact = (C @ stack.reshape(K, -1)).reshape(len(corners), -1, 3)
for rank in range(12, K + 1, 6):
    reduced = ((C @ u[:, :rank] * s[:rank]) @ vt[:rank]).reshape(exact.shape)
    error = np.linalg.norm(reduced - exact, axis=2).max()
    if error < 0.0002:
        break
print(f"{K} body shapes in a basis of {rank}, largest error {error * 1000:.3f} mm")
projection, basis = u[:, :rank] * s[:rank], vt[:rank].reshape(rank, -1, 3)

# 3. Proportion controls: one shape for more and one for less.
order, first = model.local_change_labels, len(mask)
local = []
for parts in CONTROLS.values():
    for side in (0, 1):
        local.append(sum(shapes[first + 2 * order.index(p) + side] for p in parts))
local = np.stack(local)

# 4. Skin weights, as many per point as it has.
weights, bones = model.vertex_bone_weights.numpy(), model.vertex_bone_indices.numpy()
keep = weights > 5e-4
counts = keep.sum(1)
weights = np.where(keep, weights, 0)
weights /= weights.sum(1, keepdims=True)

# 5. Which part of the body each face belongs to, from Anny's segmentation.
parts = ["head", "hand.L", "hand.R", "foot.L", "foot.R", "eye_front.L", "eye_back.L", "eye_front.R", "eye_back.R", "eye_cavity.L", "eye_cavity.R", "mouth_cavity", "tongue"]
part = np.zeros(len(model.faces), dtype=np.uint8)
for i, name in enumerate(parts):
    part[get_face_segmentation_mask(model, [name]).numpy()] = i + 1

arrays: list[tuple[str, np.ndarray]] = []


def quantised(name: str, a: np.ndarray):
    """16-bit steps, with a scale for each shape."""
    scale = np.maximum(np.abs(a).reshape(len(a), -1).max(1), 1e-9) / 32767
    arrays.append((name + "Scale", scale.astype("<f4")))
    arrays.append((name, np.round(a / scale[:, None, None]).astype("<i2")))


arrays.append(("template", template.astype("<f4")))
arrays.append(("faces", model.faces.numpy().astype("<u2")))
arrays.append(("facePart", part))
arrays.append(("projection", projection.astype("<f4")))
quantised("basis", basis)
quantised("controls", local)
arrays.append(("weightCounts", counts.astype(np.uint8)))
arrays.append(("weightBones", bones[keep].astype(np.uint8)))
arrays.append(("weightValues", np.round(weights[keep] * 65535).astype("<u2")))
arrays.append(("sourceVertices", np.asarray(model.base_mesh_vertex_indices).astype("<u2")))


def write(path: Path, header: dict, arrays):
    header["arrays"] = [{"name": n, "type": a.dtype.str.lstrip("<|"), "shape": list(a.shape)} for n, a in arrays]
    packer = zlib.compressobj(9, zlib.DEFLATED, -15)
    body = packer.compress(b"".join(a.tobytes() for _, a in arrays)) + packer.flush()
    text = json.dumps(header, separators=(",", ":")).encode()
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(b"VBDY" + struct.pack("<II", 1, len(text)) + text + body)
    print(path.relative_to(root), f"{path.stat().st_size / 1e6:.2f} MB")


kit = root / "src/vellum/VellumKit"
write(kit / "Sources/Figure/Resources/body.vbody", {
    "source": f"Anny {anny.__version__ if hasattr(anny, '__version__') else '0.6.2'} (Apache 2.0), MakeHuman data (CC0 1.0)",
    "vertices": V, "bones": model.bone_labels, "parents": [int(p) for p in model.bone_parents],
    "factors": [list(k) for k in keys], "controls": list(CONTROLS), "parts": ["body"] + parts,
}, arrays)

# 6. Reference meshes made by Anny itself, for Tests/FigureTests.
cases = []
meshes = []
rotations = []
rest = dict(gender=0.5, muscle=0.5, weight=0.5, height=0.5, proportions=0.5, age=0.0)
for i in range(14):
    values, moved, D = dict(rest), {}, np.tile(np.eye(3), (B, 1, 1))
    if i > 0:
        values = {k: round(float(x), 3) for k, x in zip(rest, rng.random(6))}
    if i in (1, 2, 3, 4):  # extremes
        values = {k: float(x) for k, x in zip(rest, rng.choice([0, 1], 6))}
    if i % 2:
        moved = {c: round(float(x), 3) for c, x in zip(CONTROLS, rng.uniform(-1, 1, len(CONTROLS)))}
    if i > 1:  # every joint turned, up to about 45 degrees; the root freely
        for b in range(B):
            a = rng.normal(size=3)
            a *= rng.uniform(0, 3.0 if b == 0 else 0.8) / np.linalg.norm(a)
            D[b] = torch.linalg.matrix_exp(torch.tensor([[0, -a[2], a[1]], [a[2], 0, -a[0]], [-a[1], a[0], 0]])).numpy()
    phenotype = {k: values[k] for k in ("gender", "muscle", "weight", "height", "proportions")} | {"age": 2 / 3 + values["age"] / 3}
    # Equal shares of the three groups, and the middle for the rest: Anny's defaults.
    changes = {p: x for c, x in moved.items() for p in CONTROLS[c]}
    at_rest = model(phenotype_kwargs=phenotype, local_changes_kwargs=changes)
    frames = at_rest["rest_bone_poses"][0].numpy()
    # Vellum turns each joint about its head in the body's own axes; Anny wants world orientations.
    G = [None] * B
    pose = np.tile(np.eye(4), (B, 1, 1))
    for b in range(B):
        p = int(model.bone_parents[b])
        own = axes.T @ D[b] @ axes
        G[b] = own if p < 0 else G[p] @ own
        pose[b, :3, :3] = G[b] @ frames[b, :3, :3]
    pose[0, :3, 3] = frames[0, :3, 3]
    out = model(pose_parameters=torch.tensor(pose)[None], phenotype_kwargs=phenotype, local_changes_kwargs=changes, pose_parameterization="world-orient")
    meshes.append(turn(out["vertices"][0]))
    rotations.append(D)
    cases.append({"values": values, "controls": moved})
meshes = np.stack(meshes)
write(kit / "Tests/FigureTests/Resources/anny-reference.vbody", {"cases": cases},
      [("rotations", np.stack(rotations).astype("<f4")), ("meshes", meshes.astype("<f4"))])
