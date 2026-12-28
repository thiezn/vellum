# Vellum: assets, sources and licences

Everything in the app is either made in code or in the public domain (CC0). No CC0 item requires attribution; the app names its sources anyway, in the studio under Credits.

## In the app
| Item | Files | Source | Licence |
|---|---|---|---|
| Chair | `SceneCore/Resources/Props/wooden_chair.vmesh` | Poly Haven, Painted Wooden Chair 01, https://polyhaven.com/a/painted_wooden_chair_01 | CC0 1.0 |
| Jug | `ceramic_jug.vmesh` | Poly Haven, Jug 01, https://polyhaven.com/a/jug_01 | CC0 1.0 |
| Vase | `ceramic_vase.vmesh` | Poly Haven, Ceramic Vase 01, https://polyhaven.com/a/ceramic_vase_01 | CC0 1.0 |
| Alarm clock | `alarm_clock.vmesh` | Poly Haven, Alarm Clock 01, https://polyhaven.com/a/alarm_clock_01 | CC0 1.0 |
| Books | `book_set.vmesh` | Poly Haven, Decorative Book Set 01, https://polyhaven.com/a/decorative_book_set_01 | CC0 1.0 |
| Mug, bottle, bowl, all basic forms | made in code | Vellum | own work |

The `.vmesh` files are made from `assets/props/*.usdz` (origins and conversion notes in `assets/manifest.json`):

    Tools/kit.sh run vellum-render pack-props src/vellum/VellumKit/Sources/SceneCore/Resources/Props assets/props

## Supplied, not in the app
- `assets/props/wooden_bowl` is a scan with an uneven rim and knot holes. It does not teach an ellipse, so the bowl is made in code.
- `assets/props/desk_lamp` and `vintage_camera` have many small parts that turn to noise as line drawings.
- `assets/characters` and `assets/anatomy` (MakeHuman through MPFB 2.0.18, and a skeleton from Grab3D, all CC0) are candidates for M4.
