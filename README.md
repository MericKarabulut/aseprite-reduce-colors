# Reduce Colors — Aseprite script for AI pixel art cleanup

**Reduce Colors** is a free [Aseprite](https://www.aseprite.org/) script that cuts an image with hundreds of
near-identical colours down to a small, clean palette (for example 16, 24 or 32 colours) **without dithering**.
It is made for **AI-generated pixel art**: it turns noisy, over-shaded AI output into something that looks
**hand-drawn** and is ready to clean up by hand.

![Before and after: an AI-generated pixel art portrait reduced from 201 colours to 24 colours with the Reduce Colors Aseprite script, palettes shown below each image](images/before-after.png)

*Left: AI-generated sprite, 201 colours. Right: the same sprite after one click, 24 colours. Palettes below, sorted dark to light.*

## Why?

AI image generators (and downscaled paintings) produce "pixel art" that doesn't look hand-made. A pixel artist
uses a few tones per material, for example 3–5 shades for a coat, 4 for skin and 3 for a scarf. AI output uses
hundreds of almost-identical shades, mostly invisible noise from anti-aliasing and blending. The result looks
blurry, is hard to edit, and doesn't fit the palette limits of games and retro hardware.

This script finds the colours the image **actually needs** and merges the rest into them.

### What you can use it for

- **Make AI pixel art look hand-drawn:** turn Midjourney, Stable Diffusion, DALL·E or other AI sprites into a
  clean, limited palette with clear colour ramps.
- **Fit a palette limit:** retro consoles and engines often need 16 or 256 colours per sprite (PSP, Game Boy
  Advance, SNES, Genesis/Mega Drive, PICO-8-style projects, indexed-colour game formats).
- **Prepare art for indexed colour mode** (palette swaps, colour cycling, small texture formats).
- **Clean up downscaled art:** photos, paintings or 3D renders shrunk to pixel size.
- **Start a manual cleanup:** the palette comes out sorted dark to light, so ramps sit side by side in Aseprite's
  palette panel.

## Features

- **Perceptual colour matching in OKLab.** Colours are grouped by how different they *look*, not by raw RGB numbers.
- **Keeps real colours.** Each group becomes the colour it already uses most, never a muddy average.
- **Weighted by pixel count.** Big areas keep their exact colour; tiny stray shades merge into them.
- **Deterministic.** The same image and settings always give the same result (no random seed).
- **No dithering.** No noisy checkerboard patterns.
- **Optional lone-pixel cleanup.** Removes isolated single pixels that have no same-colour neighbour.
- **Indexed output.** Palette index 0 is transparent, then your N colours from dark to light.
- **One undo step.** `Ctrl+Z` reverts the whole thing.
- **Works on every layer and frame** (all cels share the new palette).
- **Batch / command line mode** for processing files without the GUI.

## Installation

1. Download [`reduce_colors.lua`](reduce_colors.lua).
2. In Aseprite: **File → Scripts → Open Scripts Folder**, and copy the file there.
3. **File → Scripts → Rescan Scripts Folder** (or restart Aseprite).

Requires Aseprite **v1.3 or newer** (the script uses Lua 5.4 integer operators).

## Usage

1. Open your sprite (RGB or indexed).
2. **File → Scripts → reduce_colors**.
3. Choose the number of colours (2–255) and press **Reduce**.

| Option | What it does |
|---|---|
| **Colours** | How many colours to keep, not counting transparency. 16–32 is a good start for a character. |
| **Lone pixels: Remove** | A pixel with no same-colour neighbour takes the most common neighbour colour. This removes AI noise, **but also single-pixel highlights such as eye shines**, so it is off by default. |

Pixels with alpha below 50% become transparent; all others become fully opaque.

### Command line (batch mode)

```sh
aseprite -b input.aseprite \
  --script-param colors=24 \
  --script-param clean=1 \
  --script-param out=output.aseprite \
  --script reduce_colors.lua
```

`clean=1` is optional. Output can be any format Aseprite saves (`.aseprite`, `.png`, ...). On Windows,
`aseprite.exe` is a GUI program, so in PowerShell run it with `Start-Process -Wait` if the next command needs
the output file.

## How it works

1. **Count** every visible colour and how many pixels use it.
2. **Convert** each colour to [OKLab](https://bottosson.github.io/posts/oklab/). In OKLab, the distance between
   two colours matches how different they look to the human eye, which works better than RGB or CIELAB,
   especially for blues and purples.
3. **Pick starting colours** (deterministic k-means++): first the most used colour, then each time the colour
   with the highest *distance to the nearest chosen colour × pixel count*. So the starting colours are both
   different from each other and common.
4. **k-means:** assign every colour to its nearest centre, move each centre to the pixel-weighted mean of its
   group, and repeat until nothing changes.
5. **Choose a representative:** every group is replaced by its **most used real colour**. Averages of brown and
   red look like neither; a real colour from the image keeps the artist's (or the model's) hue choices.
6. **Rebuild the palette** (index 0 transparent, rest sorted by OKLab lightness) and convert to indexed with
   dithering off.

## Tips for a hand-drawn look

The script does the rough part. To finish the sprite:

- Split the palette into **ramps per material** (skin, cloth, hair, outline) and delete tones that are too close.
- Right-click a palette colour → **Select Used Pixels** to see where a colour is used before you remove it.
- Fix broken or doubled **outlines** and stray pixels.
- Repaint **eyes and faces** by hand: they matter most and break most easily.

## License

[MIT](LICENSE). Free for personal and commercial use.

---

**Keywords:** Aseprite script, Aseprite Lua, reduce colors, color reduction, color quantization, palette
reduction, limit palette, indexed color, k-means, OKLab, AI pixel art, AI sprite cleanup, Midjourney pixel art,
Stable Diffusion pixel art, pixel art tool, game dev, retro palette, 16 colors, 256 colors, no dithering.
