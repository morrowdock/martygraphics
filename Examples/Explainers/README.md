# Explainer examples

Three explainer documents: the authoring card's examples in [docs/EXPLAINER.md](../../docs/EXPLAINER.md). Each is one
JSON file that the engine checks with `--strict` (tests X1 and D2 keep the files, the card and the expected captions
equal). They are synthetic, hand-written examples (Apache-2.0), not the output of an AI model.

| File | Views | What it shows | Legend |
| --- | --- | --- | --- |
| [`planets-2d.explainer.json`](planets-2d.explainer.json) | 2D | A table of typed data with a `basis` note; one beat highlights two rows. | Given 1 |
| [`gears-3d.explainer.json`](gears-3d.explainer.json) | 3D | Two meshing gears; captions filled from engine facts (`{w.speed\|abs\|frac}`), a sign check, a spin. | Solved 5 (2 animation ratios) |
| [`gears-mixed.explainer.json`](gears-mixed.explainer.json) | both | The same gears plus a table whose cells show the 3D facts; each beat highlights a table row and a gear together. | Solved 6 (2 animation ratios) |

```sh
swift build --package-path Examples/Solid3D
B=Examples/Solid3D/.build/debug
$B/marty-solid check --strict Examples/Explainers/gears-mixed.explainer.json
$B/marty-solid render Examples/Explainers/gears-mixed.explainer.json /tmp/gears-mixed
```

![Beat 1 of the mixed example](https://raw.githubusercontent.com/morrowdock/martygraphics/8d1ab5e7982e059f1f675514968a5c732a1f7e6c/docs/assets/explainer/gears-mixed-beat-1.png)

The still above is `beat-1.png` of `marty-solid render` on `gears-mixed.explainer.json` (receipt:
[`docs/assets/explainer/provenance.json`](../../docs/assets/explainer/provenance.json)).

The 3D example in the open-vocabulary spec also shows a motion arrow and a centre-distance dimension. 3D annotations
(open-vocabulary PR 3a) now work in explainers; this card example keeps its facts in captions so the card stays small
(tests cover an explainer with a label and a dimension).

## ML explainer examples

These 2D lessons use the [opt-in ML format](../../docs/ML-EXPLAINER.md).
The vision example includes a paper citation and labels the embedding width and layout as illustrative.

| File | What it shows |
| --- | --- |
| [Vision pipeline](ml-vision-pipeline.json) | Image patches, visual and text tokens, and the route through the language model. |
| [Next-token probabilities](ml-next-token-probabilities.json) | Logits, softmax, temperature, top-k, top-p and the chosen token. |
| [Agent loop](ml-agent-loop.json) | Tool result, human review, approval, rejection and the step budget. |
| [Combined](ml-combined.json) | An illustrative vision pipeline followed by the probability and agent-loop boards. |
| [Meaning map](ml-meaning-map.json) | Illustrative positions for words and a dog thumbnail, with links based on distance on the map. |
| [Picture to numbers](ml-picture-to-numbers.json) | The patch grid, decoded RGB values of a highlighted patch and its flattened length. |
| [Generation loop](ml-generation-loop.json) | Iterative logits, softmax, greedy picks and an appended answer. |
| [Temperature sweep](ml-temperature-sweep.json) | One set of logits at four temperatures, with labels held through each tween. |
| [Simplified attention](ml-attention.json) | A query patch with weight-proportional attention links. |

See [ML sample artwork](ML-ASSETS.md) for image provenance and licensing.

To use the bundled sample typography, set `MARTY_ML_FONT_DIR` to the absolute path
of `Examples/Explainers/MLFonts` before running `marty-ml-render`. The fonts and
their SIL OFL 1.1 licenses live alongside the samples.
