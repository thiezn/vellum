# Vellum: assets, sources and licences

Everything in the app is made in code, in the public domain (CC0), or, for the body model, under the Apache License 2.0. The app names all sources in the studio under Credits.

## In the app
| Item | Files | Source | Licence |
|---|---|---|---|
| Chair | `SceneCore/Resources/Props/wooden_chair.vmesh` | Poly Haven, Painted Wooden Chair 01, https://polyhaven.com/a/painted_wooden_chair_01 | CC0 1.0 |
| Jug | `ceramic_jug.vmesh` | Poly Haven, Jug 01, https://polyhaven.com/a/jug_01 | CC0 1.0 |
| Vase | `ceramic_vase.vmesh` | Poly Haven, Ceramic Vase 01, https://polyhaven.com/a/ceramic_vase_01 | CC0 1.0 |
| Alarm clock | `alarm_clock.vmesh` | Poly Haven, Alarm Clock 01, https://polyhaven.com/a/alarm_clock_01 | CC0 1.0 |
| Books | `book_set.vmesh` | Poly Haven, Decorative Book Set 01, https://polyhaven.com/a/decorative_book_set_01 | CC0 1.0 |
| Mug, bottle, bowl, all basic forms | made in code | Vellum | own work |
| App icon | `vellum/AppIcon.icon`, made with `Tools/icon.py` | Vellum | own work |
| Settled cloths | `Exercises/Resources/Drapes`, made with `vellum-render bake-drapes` | Vellum; the figures under them come from the body model below | own work |

The `.vmesh` files are made from `assets/props/*.usdz` (origins and conversion notes in `assets/manifest.json`):

    Tools/kit.sh run vellum-render pack-props src/vellum/VellumKit/Sources/SceneCore/Resources/Props assets/props

## Human body
| Item | Files | Source | Licence |
|---|---|---|---|
| Body model: code that defines shapes, joints and skinning | `Figure/Resources/body.vbody` (data exported with it), reimplemented in Swift and Metal | Anny 0.6.2, https://github.com/naver/anny | Apache 2.0 |
| Base mesh, blendshapes, skeleton, skin weights | in `body.vbody` | MakeHuman (MPFB2) data that comes with Anny. The relief for toned bodies is computed from its strong and lean shapes | CC0 1.0 |
| Regions, names, notes, landmarks, muscles, construction forms, joint limits, poses | `Figure/Resources/anatomy.json`, `Figure/*.swift` | Vellum | own work |

Required notice: Anny, Copyright (c) 2025 NAVER Corp., licensed under the Apache License, Version 2.0 (https://www.apache.org/licenses/LICENSE-2.0). Changed for this app: data converted to a compact form, code rewritten. The full licence text ships with the app (`vellum/Licenses/Anny-LICENSE.txt`) and opens from the credits.

The smplx and smpl topologies and the "smpl" extra are not free. They were never downloaded, and `Tools/anny/export.py` blocks them. The optional face units pack is not used either.

Joint limits follow Greene and Heckman 1994 (AAOS), Norkin and White 2016, Soucie et al. 2011 and White and Panjabi 1990; see `Figure/Joints.swift`.

To make the data again (needs `uv` and a network connection): see the head of `Tools/anny/export.py`.

## Supplied, not in the app
- `assets/props/wooden_bowl` is a scan with an uneven rim and knot holes. It does not teach an ellipse, so the bowl is made in code.
- `assets/props/desk_lamp` and `vintage_camera` have many small parts that turn to noise as line drawings.
- `assets/characters` and `assets/anatomy` (MakeHuman through MPFB 2.0.18, and a skeleton from Grab3D, all CC0) were not needed: Anny gives an adjustable body with finer hands and head.
