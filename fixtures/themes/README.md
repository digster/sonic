# Colour themes

The six palettes of the plan (`docs/plan.html`, "Colour themes", the classes `th-<name>-l`
and `th-<name>-d`), as both apps must have them. `palettes.json` holds them, each for light
and for dark. The apps keep them in code (`Palettes.kt`, `Palette.swift`), and their tests
compare that with this file and check that text on every surface keeps the contrast WCAG AA
asks for (4.5 to 1), as the plan's design rules promise.

| Colour | For |
| --- | --- |
| `background`, `surface`, `raised` | The page, what lies on it (cards, bars), and what lies on that |
| `ink`, `secondaryInk`, `line` | Text, quieter text, and the lines between things |
| `accent`, `onAccent` | What can be pressed or is going on, and text on it |
| `softAccent`, `onSoftAccent` | A quieter fill of the same colour, and text on it |
| `tint`, `onTint` | The second colour, for what stands out from the first |

A change to a palette is made in the plan first, then here, then in both apps.

**True black** is a setting beside the palettes: in dark mode the background is black,
whatever the palette, and what lies on it keeps its own colour.
