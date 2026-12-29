# File formats and exchange

All formats are plain JSON, CSV or folders that other programs can read. The app does **not** open After Effects projects (`.aep`) or presets (`.ffx`). To bring in your own work from another program, export its keyframes to one of the formats below, for example with a script in the software you own.

| File | Contents | Import | Export |
| --- | --- | --- | --- |
| `.zmfproject` | Whole project with its media | Yes | Yes |
| `.zmfstyle` | Editing style | Yes | Yes |
| `.zmfpreset` | Effects with settings and keyframes | Yes | Yes |
| `.zmfdna` | Analysis of a reference edit | Yes | Yes |
| `.csv` | Keyframes of one layer | Yes | Yes |
| `.json` (`zmf-animation`) | Keyframes of a whole composition | Yes | Yes |
| `.svg` | Paths, as shape layers or masks | Yes | No |
| `.cube` | 3D colour look-up table | Yes | No |

Files from a newer version of a format are refused with a message instead of being half read.

## Keyframe CSV

UTF-8, one keyframe per row. Commas, or semicolons when the row has no commas. Empty rows, rows starting with `#` and the header are skipped.

```csv
property,seconds,value,curve,x1,y1,x2,y2
transform.positionX,0,-200,bezier,0.3,0,0.1,1
transform.positionX,1.5,0,linear
effect.glow.intensity,0,0.8,hold
```

| Column | Meaning |
| --- | --- |
| `property` | See below |
| `seconds` | From the start of the layer |
| `value` | In the units below |
| `curve` | How to reach the **next** keyframe: `linear`, `hold`, `bezier`, `exponentialIn`, `exponentialOut`, `elasticOut`, `bounceOut`. Empty means `linear` |
| `x1,y1,x2,y2` | Only for `bezier`: control points as in CSS `cubic-bezier` |

**Properties**

| Name | Units |
| --- | --- |
| `transform.positionX`, `positionY`, `positionZ` | Composition pixels from the centre. Y points down, positive Z is further away |
| `transform.anchorX`, `anchorY` | Pixels from the layer's centre |
| `transform.scale`, `scaleX`, `scaleY` | Percent |
| `transform.rotation`, `rotationX`, `rotationY` | Degrees |
| `transform.skewX`, `skewY` | Degrees |
| `transform.opacity` | Percent |
| `volume` | 1 is unchanged |
| `timeRemap` | Seconds in the source file |
| `effect.<id>.<setting>` | See [REGISTRY.md](REGISTRY.md). A missing effect is added. `#2` addresses the second effect of a kind: `effect.glow#2.intensity` |
| `mask.<number>.<setting>` | `centerX`, `centerY`, `width`, `height`, `feather`, `expansion`, `opacity`. The mask must exist |

Unknown properties are listed after the import and skipped. A row that can't be read stops the import and nothing changes.

After Effects measures position from the top-left corner. Subtract half the composition's width and height.

## Animation JSON

```json
{
  "format": "zmf-animation",
  "version": 1,
  "content": {
    "width": 1080, "height": 1920, "frameRate": 30,
    "layers": [
      { "name": "Title", "start": 0.5, "duration": 3,
        "tracks": [
          { "property": "transform.opacity",
            "keys": [ { "t": 0, "v": 0, "curve": "bezier", "bezier": [0.3, 0, 0.1, 1] }, { "t": 0.4, "v": 100 } ] } ] } ] } }
```

Tracks go to layers with the same name. A layer that isn't in the composition arrives as a null object with its movement. X and Y positions are scaled when the composition has another size. Unsupported properties and curves are listed after the import.

**Not carried over:** media, text, shapes, masks' shapes, blend modes, parenting, mattes, expressions (bake them to keyframes first) and spatial motion-path handles.

## ZMF packages

`.zmfstyle`, `.zmfpreset` and `.zmfdna` are JSON files. The last two have this outer form:

```json
{ "format": "zmfpreset", "version": 1, "content": { } }
```

A `.zmfproject` is a folder:

| Item | Contents |
| --- | --- |
| `project.json` | `schemaVersion`, assets, compositions, layers, keyframes |
| `media/` | The imported files |
| `luts/`, `proxies/`, `backups/` | Look-up tables, small copies for the preview, earlier versions |

`Tests/CoreTests/Fixtures` has a small example, and `Core/Project.swift` defines every field.
