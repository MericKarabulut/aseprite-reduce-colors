-- Reduce Colors: turns a sprite with many near-identical colours (typical of
-- AI-generated or downscaled art) into one with a small, hand-picked-looking
-- palette, ready to be cleaned up by hand.
--
-- How it works (details in README.md):
--   1. Every distinct colour is counted (how many pixels use it).
--   2. Colours are compared in OKLab, a colour space where distance matches how
--      different two colours look to a human eye.
--   3. k-means groups them into N clusters, weighted by pixel count.
--   4. Each cluster is replaced by the colour it uses MOST - a real colour from
--      the image, never an average (averages look muddy).
--   5. Flatten noise: speckles of near-identical tones in flat areas take the
--      colour that surrounds them (strong contrasts are kept). On by default.
--   6. Optionally, lone pixels (no 8-neighbour of the same colour) take the most
--      common neighbour colour. This also eats eye highlights, so it is off by default.
--   7. The sprite becomes indexed: index 0 = transparent, then the N colours
--      sorted dark to light.
-- Everything is one undo step.
--
-- Use in Aseprite: File > Scripts > reduce_colors (copy this file into the
-- folder shown by File > Scripts > Open Scripts Folder).
--
-- Batch use (no window; flatten 0-20, default 7):
--   aseprite -b IN.aseprite --script-param colors=24 [--script-param flatten=7] [--script-param clean=1]
--            --script-param out=OUT.aseprite --script reduce_colors.lua

local pc = app.pixelColor

-- sRGB (0-255) -> OKLab (Bjorn Ottosson, 2020).
local function to_linear(c)
  c = c / 255
  if c <= 0.04045 then return c / 12.92 end
  return ((c + 0.055) / 1.055) ^ 2.4
end

local function oklab(r, g, b)
  r, g, b = to_linear(r), to_linear(g), to_linear(b)
  local l = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b) ^ (1 / 3)
  local m = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b) ^ (1 / 3)
  local s = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b) ^ (1 / 3)
  return {
    0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
    1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
    0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
  }
end

local function dist2(a, b)
  local x, y, z = a[1] - b[1], a[2] - b[2], a[3] - b[3]
  return x * x + y * y + z * z
end

-- A pixel counts as visible when its alpha is at least half.
local function visible(px) return pc.rgbaA(px) >= 128 end
local function rgb_key(px) return px & 0x00FFFFFF end

-- Returns a table: rgb key -> rgb key of the colour that replaces it.
local function build_map(colors, counts, k)
  local n = #colors
  local lab = {}
  for i = 1, n do
    local c = colors[i]
    lab[i] = oklab(c & 0xFF, (c >> 8) & 0xFF, (c >> 16) & 0xFF)
  end

  -- Seeding (deterministic, like k-means++ but always taking the best choice):
  -- start with the most used colour, then keep adding the colour that is far
  -- from every centre AND used a lot.
  local first = 1
  for i = 2, n do if counts[i] > counts[first] then first = i end end
  local centers = { { lab[first][1], lab[first][2], lab[first][3] } }
  local nearest = {}
  for i = 1, n do nearest[i] = dist2(lab[i], centers[1]) end
  while #centers < k do
    local best, best_score = 1, -1
    for i = 1, n do
      local score = nearest[i] * counts[i]
      if score > best_score then best, best_score = i, score end
    end
    local c = { lab[best][1], lab[best][2], lab[best][3] }
    centers[#centers + 1] = c
    for i = 1, n do
      local d = dist2(lab[i], c)
      if d < nearest[i] then nearest[i] = d end
    end
  end

  -- k-means: assign each colour to its nearest centre, move each centre to the
  -- weighted mean of its colours, repeat until nothing moves.
  local group = {}
  for iteration = 1, 60 do
    local moved = false
    for i = 1, n do
      local best, best_d = 1, math.huge
      for j = 1, k do
        local d = dist2(lab[i], centers[j])
        if d < best_d then best, best_d = j, d end
      end
      if group[i] ~= best then group[i] = best; moved = true end
    end
    if not moved then break end
    local sum = {}
    for j = 1, k do sum[j] = { 0, 0, 0, 0 } end
    for i = 1, n do
      local s, w = sum[group[i]], counts[i]
      s[1] = s[1] + lab[i][1] * w
      s[2] = s[2] + lab[i][2] * w
      s[3] = s[3] + lab[i][3] * w
      s[4] = s[4] + w
    end
    for j = 1, k do
      local s = sum[j]
      if s[4] > 0 then centers[j] = { s[1] / s[4], s[2] / s[4], s[3] / s[4] } end
    end
  end

  -- Each group is represented by its most used real colour.
  local rep = {}
  for i = 1, n do
    local j = group[i]
    if rep[j] == nil or counts[i] > counts[rep[j]] then rep[j] = i end
  end
  local map = {}
  for i = 1, n do map[colors[i]] = colors[rep[group[i]]] end

  local result = {}
  for j = 1, k do
    if rep[j] then result[#result + 1] = { color = colors[rep[j]], L = lab[rep[j]][1] } end
  end
  table.sort(result, function(a, b) return a.L < b.L end)
  return map, result
end

-- Flatten noise: AI art speckles flat areas with two or three very close tones.
-- A pixel whose 8 neighbours contain MORE pixels of some other colour than of
-- its own takes that colour - but only when the two colours look alike (OKLab
-- distance below `limit`). Strong contrasts (outlines, eye shines) are never
-- touched. Repeated until nothing changes, so small clumps melt too.
local function flatten_noise(img, lab_of, limit)
  local w, h = img.width, img.height
  local limit2 = limit * limit
  for pass = 1, 8 do
    local src = img:clone()
    local changed = 0
    for y = 0, h - 1 do
      for x = 0, w - 1 do
        local px = src:getPixel(x, y)
        if visible(px) then
          local seen = {}
          for dy = -1, 1 do
            for dx = -1, 1 do
              local nx, ny = x + dx, y + dy
              if (dx ~= 0 or dy ~= 0) and nx >= 0 and ny >= 0 and nx < w and ny < h then
                local q = src:getPixel(nx, ny)
                if visible(q) then seen[q] = (seen[q] or 0) + 1 end
              end
            end
          end
          local best, best_n = nil, 0
          for q, cnt in pairs(seen) do
            if cnt > best_n or (cnt == best_n and q < best) then best, best_n = q, cnt end
          end
          if best and best ~= px and best_n > (seen[px] or 0)
              and dist2(lab_of[rgb_key(px)], lab_of[rgb_key(best)]) < limit2 then
            img:drawPixel(x, y, best)
            changed = changed + 1
          end
        end
      end
    end
    if changed == 0 then break end
  end
end

-- Lone pixels take the most common colour among their 8 neighbours.
local function remove_lone_pixels(img)
  local w, h = img.width, img.height
  local src = img:clone()
  local function at(x, y)
    if x < 0 or y < 0 or x >= w or y >= h then return 0 end
    return src:getPixel(x, y)
  end
  for y = 0, h - 1 do
    for x = 0, w - 1 do
      local px = at(x, y)
      if visible(px) then
        local seen, alone = {}, true
        for dy = -1, 1 do
          for dx = -1, 1 do
            if dx ~= 0 or dy ~= 0 then
              local q = at(x + dx, y + dy)
              if q == px then alone = false end
              if visible(q) then seen[q] = (seen[q] or 0) + 1 end
            end
          end
        end
        if alone then
          local best, best_n = nil, 0
          for q, cnt in pairs(seen) do
            if cnt > best_n or (cnt == best_n and q < best) then best, best_n = q, cnt end
          end
          if best then img:drawPixel(x, y, best) end
        end
      end
    end
  end
end

local function reduce(sprite, k, flatten, clean)
  local before, after
  app.transaction("Reduce Colors", function()
    if sprite.colorMode ~= ColorMode.RGB then
      app.command.ChangePixelFormat { format = "rgb" }
    end

    -- Count every visible colour over all cels.
    local index, colors, counts = {}, {}, {}
    for _, cel in ipairs(sprite.cels) do
      for it in cel.image:pixels() do
        local px = it()
        if visible(px) then
          local key = rgb_key(px)
          local i = index[key]
          if not i then
            i = #colors + 1
            index[key], colors[i], counts[i] = i, key, 0
          end
          counts[i] = counts[i] + 1
        end
      end
    end
    before = #colors
    if k > before then k = before end

    local map, palette = build_map(colors, counts, k)
    local lab_of = {}
    for _, entry in ipairs(palette) do
      local c = entry.color
      lab_of[c] = oklab(c & 0xFF, (c >> 8) & 0xFF, (c >> 16) & 0xFF)
    end

    for _, cel in ipairs(sprite.cels) do
      local img = cel.image:clone()
      for it in img:pixels() do
        local px = it()
        if visible(px) then
          it(map[rgb_key(px)] | 0xFF000000)
        else
          it(0)
        end
      end
      if flatten > 0 then flatten_noise(img, lab_of, flatten / 100) end
      if clean then remove_lone_pixels(img) end
      cel.image = img
    end

    -- Index 0 transparent, then the colours from dark to light.
    local pal = Palette(#palette + 1)
    pal:setColor(0, Color { r = 0, g = 0, b = 0, a = 0 })
    for i, entry in ipairs(palette) do
      local c = entry.color
      pal:setColor(i, Color { r = c & 0xFF, g = (c >> 8) & 0xFF, b = (c >> 16) & 0xFF, a = 255 })
    end
    sprite:setPalette(pal)
    sprite.transparentColor = 0
    app.command.ChangePixelFormat { format = "indexed", dithering = "none" }

    -- Count what is really left (lone-pixel cleanup can drop a colour).
    local used = {}
    after = 0
    for _, cel in ipairs(sprite.cels) do
      for it in cel.image:pixels() do
        local i = it()
        if i ~= 0 and not used[i] then used[i] = true; after = after + 1 end
      end
    end
  end)
  return before, after
end

local sprite = app.sprite or app.activeSprite
if not sprite then
  if app.isUIAvailable then app.alert("Open a sprite first.") else print("No sprite.") end
  return
end

if not app.isUIAvailable then
  local k = tonumber(app.params.colors or "24")
  local flatten = tonumber(app.params.flatten or "7")
  local clean = app.params.clean == "1"
  local before, after = reduce(sprite, k, flatten, clean)
  print(string.format("%d -> %d colours", before, after))
  if app.params.out then sprite:saveCopyAs(app.params.out) end
  return
end

local dlg = Dialog { title = "Reduce Colors" }
dlg:slider { id = "colors", label = "Colours:", min = 2, max = 255, value = 24 }
dlg:slider { id = "flatten", label = "Flatten noise:", min = 0, max = 20, value = 7 }
dlg:label { text = "0 = off. Higher merges more different tones; above ~9 outlines may break." }
dlg:check { id = "clean", label = "Lone pixels:", text = "Remove (also removes eye highlights!)", selected = false }
dlg:separator()
dlg:button { id = "ok", text = "Reduce", focus = true }
dlg:button { id = "cancel", text = "Cancel" }
dlg:show()

if dlg.data.ok then
  local before, after = reduce(sprite, dlg.data.colors, dlg.data.flatten, dlg.data.clean)
  app.refresh()
  app.alert(string.format("%d colours -> %d colours. Ctrl+Z undoes it.", before, after))
end
