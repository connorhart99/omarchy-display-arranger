function clampBrightness(value) {
  var n = Number(value)
  if (!isFinite(n)) return 1
  return Math.max(1, Math.min(100, Math.round(n)))
}

function normalizeScale(scale) {
  var n = parseFloat(String(scale || ""))
  if (!isFinite(n)) return ""
  return String(Math.round(n * 100) / 100)
}

function gcd(a, b) {
  while (b) {
    var remainder = a % b
    a = b
    b = remainder
  }
  return a
}

function cleanScale(scale, width, height) {
  var requested = Number(scale)
  var modeWidth = Number(width)
  var modeHeight = Number(height)
  if (!isFinite(requested) || !isFinite(modeWidth) || !isFinite(modeHeight)
      || requested <= 0 || modeWidth <= 0 || modeHeight <= 0) return ""

  var divisor = gcd(Math.round(modeWidth * 120), Math.round(modeHeight * 120))
  var scaleUnits = Math.round(requested * 120)
  if (scaleUnits < 60) scaleUnits = 60
  if (scaleUnits > divisor) scaleUnits = divisor
  while (divisor % scaleUnits !== 0) scaleUnits++
  return normalizeScale(scaleUnits / 120)
}

function matchingScaleIndex(scales, currentScale, width, height) {
  var current = Number(currentScale)
  if (!Array.isArray(scales) || !isFinite(current)) return -1

  var bestIndex = -1
  var bestDistance = Infinity
  var normalizedCurrent = normalizeScale(current)
  for (var i = 0; i < scales.length; i++) {
    if (cleanScale(scales[i], width, height) !== normalizedCurrent) continue

    var distance = Math.abs(Number(scales[i]) - current)
    if (distance < bestDistance) {
      bestIndex = i
      bestDistance = distance
    }
  }
  return bestIndex
}

function availableScales(scales, width, height) {
  if (!Array.isArray(scales) || Number(width) <= 0 || Number(height) <= 0) return scales || []

  var byEffectiveScale = {}
  for (var i = 0; i < scales.length; i++) {
    var requested = Number(scales[i])
    var effective = Number(cleanScale(requested, width, height))

    if (!isFinite(requested) || !isFinite(effective)) continue

    var key = normalizeScale(effective)
    var existing = byEffectiveScale[key]
    if (!existing || Math.abs(requested - effective) < existing.distance) {
      byEffectiveScale[key] = {
        value: String(scales[i]),
        index: i,
        distance: Math.abs(requested - effective)
      }
    }
  }

  return Object.keys(byEffectiveScale)
    .map(function(key) { return byEffectiveScale[key] })
    .sort(function(a, b) { return a.index - b.index })
    .map(function(candidate) { return candidate.value })
}

function brightnessName(percent, tr) {
  var t = typeof tr === "function" ? tr : function(key, english) { return english }
  var p = Math.round(percent)
  if (p >= 95) return t("monitor.level.sunBlast", "Sun blast")
  if (p >= 80) return t("monitor.level.solarFlare", "Solar flare")
  if (p >= 65) return t("monitor.level.goldenHour", "Golden hour")
  if (p >= 45) return t("monitor.level.evenDay", "Even day")
  if (p >= 30) return t("monitor.level.softGlow", "Soft glow")
  if (p >= 20) return t("monitor.level.lampLight", "Lamp light")
  if (p >= 10) return t("monitor.level.candlelit", "Candlelit")
  return t("monitor.level.nightOwl", "Night owl")
}

// Neutralize any HTML/markup-shaped text from EDID or command output.
function sanitizeText(value) {
  return String(value === undefined || value === null ? "" : value)
    .replace(/[<>]/g, "")
    .replace(/[\r\n\t]+/g, " ")
    .trim()
}

function parseDisplays(raw) {
  var displays = []
  try {
    displays = raw ? JSON.parse(String(raw)) : []
  } catch (e) {
    displays = []
  }
  if (!Array.isArray(displays)) displays = []

  var count = 0
  for (var i = 0; i < displays.length; i++) {
    if (displays[i] && displays[i].enabled) count++
  }

  return {
    displays: displays,
    enabledDisplayCount: count
  }
}

function logicalSize(display) {
  if (!display) return { width: 1920, height: 1080 }
  var w = Number(display.width) || 1920
  var h = Number(display.height) || 1080
  var s = Number(display.scale)
  if (!isFinite(s) || s <= 0) s = 1
  var t = Math.round(Number(display.transform) || 0) % 8
  if (t < 0) t += 8
  var rotated = (t % 2) === 1
  return {
    width: Math.max(1, Math.round((rotated ? h : w) / s)),
    height: Math.max(1, Math.round((rotated ? w : h) / s))
  }
}

function orientationLabel(transform) {
  var t = Math.round(Number(transform) || 0) % 4
  if (t === 1) return "90°"
  if (t === 2) return "180°"
  if (t === 3) return "270°"
  return "0°"
}

function formatModeValue(width, height, refresh) {
  var w = Math.round(Number(width) || 1920)
  var h = Math.round(Number(height) || 1080)
  var r = Number(refresh) || 60
  return w + "x" + h + "@" + r.toFixed(2)
}

function formatResolutionValue(width, height) {
  return Math.round(Number(width) || 1920) + "x" + Math.round(Number(height) || 1080)
}

function formatResolutionLabel(width, height) {
  return Math.round(Number(width) || 1920) + "×" + Math.round(Number(height) || 1080)
}

function formatRefreshValue(refresh) {
  return (Number(refresh) || 60).toFixed(2)
}

function formatRefreshLabel(refresh) {
  return Math.round(Number(refresh) || 60) + " Hz"
}

function parseModeString(str) {
  var m = String(str || "").match(/^(\d+)x(\d+)@(\d+(?:\.\d+)?)(?:Hz)?$/i)
  if (!m) return null
  var width = parseInt(m[1], 10)
  var height = parseInt(m[2], 10)
  var refresh = parseFloat(m[3])
  if (!isFinite(width) || !isFinite(height) || !isFinite(refresh) || width <= 0 || height <= 0) return null
  return {
    width: width,
    height: height,
    refresh: refresh,
    value: formatModeValue(width, height, refresh),
    resolution: formatResolutionValue(width, height),
    refreshValue: formatRefreshValue(refresh)
  }
}

function parseResolutionString(str) {
  var m = String(str || "").match(/^(\d+)x(\d+)$/i)
  if (!m) return null
  var width = parseInt(m[1], 10)
  var height = parseInt(m[2], 10)
  if (!isFinite(width) || !isFinite(height) || width <= 0 || height <= 0) return null
  return { width: width, height: height }
}

function parseModeOptions(availableModes, currentWidth, currentHeight, currentRefresh) {
  var seen = {}
  var list = []

  if (Array.isArray(availableModes)) {
    for (var i = 0; i < availableModes.length; i++) {
      var parsed = parseModeString(availableModes[i])
      if (!parsed) continue
      var dedupeKey = parsed.width + "x" + parsed.height + "@" + Math.round(parsed.refresh)
      if (seen[dedupeKey]) continue
      seen[dedupeKey] = true
      list.push(parsed)
    }
  }

  var curVal = formatModeValue(currentWidth, currentHeight, currentRefresh)
  var hasCurrent = false
  for (var j = 0; j < list.length; j++) {
    if (list[j].width === Math.round(Number(currentWidth))
        && list[j].height === Math.round(Number(currentHeight))
        && Math.abs(list[j].refresh - Number(currentRefresh)) < 0.5) {
      hasCurrent = true
      break
    }
  }
  if (!hasCurrent && Number(currentWidth) > 0 && Number(currentHeight) > 0) {
    list.push({
      width: Math.round(Number(currentWidth)),
      height: Math.round(Number(currentHeight)),
      refresh: Number(currentRefresh) || 60,
      value: curVal,
      resolution: formatResolutionValue(currentWidth, currentHeight),
      refreshValue: formatRefreshValue(currentRefresh)
    })
  }

  list.sort(function(a, b) {
    var areaDiff = (b.width * b.height) - (a.width * a.height)
    if (areaDiff !== 0) return areaDiff
    if (b.width !== a.width) return b.width - a.width
    return b.refresh - a.refresh
  })

  return list
}

function resolutionOptionsFor(modeOptions, currentWidth, currentHeight) {
  var seen = {}
  var list = []

  if (Array.isArray(modeOptions)) {
    for (var i = 0; i < modeOptions.length; i++) {
      var m = modeOptions[i]
      if (!m) continue
      var key = formatResolutionValue(m.width, m.height)
      if (seen[key]) continue
      seen[key] = true
      list.push({
        value: key,
        label: formatResolutionLabel(m.width, m.height),
        width: m.width,
        height: m.height
      })
    }
  }

  var curKey = formatResolutionValue(currentWidth, currentHeight)
  if (!seen[curKey] && Number(currentWidth) > 0 && Number(currentHeight) > 0) {
    list.push({
      value: curKey,
      label: formatResolutionLabel(currentWidth, currentHeight),
      width: Math.round(Number(currentWidth)),
      height: Math.round(Number(currentHeight))
    })
  }

  list.sort(function(a, b) {
    var areaDiff = (b.width * b.height) - (a.width * a.height)
    if (areaDiff !== 0) return areaDiff
    return b.width - a.width
  })

  return list
}

function refreshOptionsFor(modeOptions, width, height, currentRefresh) {
  var w = Math.round(Number(width) || 1920)
  var h = Math.round(Number(height) || 1080)
  var seen = {}
  var list = []

  if (Array.isArray(modeOptions)) {
    for (var i = 0; i < modeOptions.length; i++) {
      var m = modeOptions[i]
      if (!m || m.width !== w || m.height !== h) continue
      var rounded = Math.round(m.refresh)
      if (seen[rounded]) continue
      seen[rounded] = true
      list.push({
        value: formatRefreshValue(m.refresh),
        label: formatRefreshLabel(m.refresh),
        refresh: m.refresh
      })
    }
  }

  var curRounded = Math.round(Number(currentRefresh) || 60)
  if (!seen[curRounded] && list.length === 0) {
    list.push({
      value: formatRefreshValue(currentRefresh),
      label: formatRefreshLabel(currentRefresh),
      refresh: Number(currentRefresh) || 60
    })
  }

  list.sort(function(a, b) { return b.refresh - a.refresh })
  return list
}

function pickRefreshForResolution(modeOptions, width, height, preferredRefresh) {
  var rates = refreshOptionsFor(modeOptions, width, height, preferredRefresh)
  if (rates.length === 0) return Number(preferredRefresh) || 60
  for (var i = 0; i < rates.length; i++) {
    if (Math.abs(rates[i].refresh - Number(preferredRefresh)) < 0.5) return rates[i].refresh
  }
  return rates[0].refresh
}

function detectPrimaryName(displays, xrandrPrimary) {
  if (!Array.isArray(displays) || displays.length === 0) return ""
  var i

  if (xrandrPrimary) {
    for (i = 0; i < displays.length; i++) {
      if (displays[i].enabled && displays[i].name === xrandrPrimary) return xrandrPrimary
    }
  }

  for (i = 0; i < displays.length; i++) {
    if (displays[i].enabled && Math.round(displays[i].x) === 0 && Math.round(displays[i].y) === 0) {
      return displays[i].name
    }
  }

  for (i = 0; i < displays.length; i++) {
    if (displays[i].enabled && displays[i].focused) return displays[i].name
  }

  for (i = 0; i < displays.length; i++) {
    if (displays[i].enabled) return displays[i].name
  }

  return displays[0].name || ""
}

function parseState(raw) {
  var data = null
  try {
    data = raw ? JSON.parse(String(raw)) : null
  } catch (e) {
    data = null
  }
  if (!data || typeof data !== "object") {
    return {
      brightnessAvailable: false,
      brightnessPercent: 0,
      brightnessOverrides: {},
      brightnessCapableCount: 0,
      focusedMonitor: "",
      displays: [],
      enabledDisplayCount: 0
    }
  }

  var brightnessStr = String(data.brightness || "").trim()
  var legacyBrightnessAvailable = brightnessStr !== "" && brightnessStr !== "unavailable" && isFinite(parseInt(brightnessStr, 10))
  var legacyBrightnessPercent = legacyBrightnessAvailable ? Math.max(0, Math.min(100, parseInt(brightnessStr, 10))) : 0

  var savedState = (data.brightnessState && typeof data.brightnessState === "object") ? data.brightnessState : {}
  var savedOverridesRaw = (savedState.overrides && typeof savedState.overrides === "object") ? savedState.overrides : {}
  var savedMaster = Number(savedState.master)
  var hasSavedMaster = isFinite(savedMaster) && savedMaster >= 1 && savedMaster <= 100

  var rawDisplays = Array.isArray(data.displays) ? data.displays : []
  var displays = []
  var enabledCount = 0
  var brightnessCapableCount = 0
  var cleanOverrides = {}

  for (var i = 0; i < rawDisplays.length; i++) {
    var d = rawDisplays[i]
    if (!d || !d.name) continue
    var enabled = d.enabled !== false
    if (enabled) enabledCount++
    var width = Math.round(Number(d.width) || 1920)
    var height = Math.round(Number(d.height) || 1080)
    var refreshRate = Number(d.refreshRate) || 60
    var scale = Number(d.scale)
    if (!isFinite(scale) || scale <= 0) scale = 1
    var transform = Math.round(Number(d.transform) || 0) % 4
    if (transform < 0) transform += 4

    var modeOptions = parseModeOptions(d.availableModes, width, height, refreshRate)
    // Snap reported float refresh (e.g. 144.00101) to the matching availableMode entry
    var matchedRefresh = refreshRate
    for (var m = 0; m < modeOptions.length; m++) {
      if (modeOptions[m].width === width && modeOptions[m].height === height
          && Math.abs(modeOptions[m].refresh - refreshRate) < 0.5) {
        matchedRefresh = modeOptions[m].refresh
        break
      }
    }

    var cleanName = sanitizeText(d.name)
    var hasDispBrightness = d.brightnessAvailable === true
      && d.brightness !== null
      && d.brightness !== undefined
      && isFinite(Number(d.brightness))
    var dispBrightness = hasDispBrightness
      ? Math.max(0, Math.min(100, Math.round(Number(d.brightness))))
      : 0
    if (enabled && hasDispBrightness) brightnessCapableCount++
    var isOverridden = savedOverridesRaw[cleanName] === true
    if (isOverridden) cleanOverrides[cleanName] = true

    displays.push({
      name: cleanName,
      model: sanitizeText(d.model || ""),
      description: sanitizeText(d.description || ""),
      width: width,
      height: height,
      refreshRate: matchedRefresh,
      resolution: formatResolutionValue(width, height),
      refreshValue: formatRefreshValue(matchedRefresh),
      mode: formatModeValue(width, height, matchedRefresh),
      modeOptions: modeOptions,
      x: Math.round(Number(d.x) || 0),
      y: Math.round(Number(d.y) || 0),
      scale: Number(normalizeScale(scale)) || 1,
      transform: transform,
      focused: d.focused === true,
      enabled: enabled,
      primary: false,
      brightnessAvailable: hasDispBrightness,
      brightness: dispBrightness,
      brightnessOverride: isOverridden
    })
  }

  var primaryName = detectPrimaryName(displays, sanitizeText(data.xrandrPrimary || ""))
  for (var j = 0; j < displays.length; j++) {
    displays[j].primary = (displays[j].name === primaryName)
  }

  var brightnessAvailable = brightnessCapableCount > 0 || legacyBrightnessAvailable
  var masterBrightness = legacyBrightnessPercent
  var pickedMaster = false

  // Prefer live brightness of a non-overridden enabled display (focused, then primary, then first).
  for (var p1 = 0; p1 < displays.length; p1++) {
    if (displays[p1].enabled && displays[p1].brightnessAvailable && !displays[p1].brightnessOverride && displays[p1].focused) {
      masterBrightness = displays[p1].brightness
      pickedMaster = true
      break
    }
  }
  if (!pickedMaster) {
    for (var p2 = 0; p2 < displays.length; p2++) {
      if (displays[p2].enabled && displays[p2].brightnessAvailable && !displays[p2].brightnessOverride && displays[p2].primary) {
        masterBrightness = displays[p2].brightness
        pickedMaster = true
        break
      }
    }
  }
  if (!pickedMaster) {
    for (var p3 = 0; p3 < displays.length; p3++) {
      if (displays[p3].enabled && displays[p3].brightnessAvailable && !displays[p3].brightnessOverride) {
        masterBrightness = displays[p3].brightness
        pickedMaster = true
        break
      }
    }
  }
  if (!pickedMaster) {
    if (hasSavedMaster) {
      masterBrightness = Math.round(savedMaster)
    } else {
      for (var p4 = 0; p4 < displays.length; p4++) {
        if (displays[p4].enabled && displays[p4].brightnessAvailable) {
          masterBrightness = displays[p4].brightness
          break
        }
      }
    }
  }

  return {
    brightnessAvailable: brightnessAvailable,
    brightnessPercent: masterBrightness,
    brightnessOverrides: cleanOverrides,
    brightnessCapableCount: brightnessCapableCount,
    focusedMonitor: sanitizeText(data.focusedMonitor || ""),
    displays: displays,
    enabledDisplayCount: enabledCount
  }
}

function cloneDisplays(displays) {
  if (!Array.isArray(displays)) return []
  return displays.map(function(d) {
    return {
      name: d.name,
      model: d.model,
      description: d.description,
      width: d.width,
      height: d.height,
      refreshRate: d.refreshRate,
      resolution: d.resolution || formatResolutionValue(d.width, d.height),
      refreshValue: d.refreshValue || formatRefreshValue(d.refreshRate),
      mode: d.mode || formatModeValue(d.width, d.height, d.refreshRate),
      modeOptions: d.modeOptions,
      x: Math.round(Number(d.x) || 0),
      y: Math.round(Number(d.y) || 0),
      scale: Number(d.scale) || 1,
      transform: Math.round(Number(d.transform) || 0) % 4,
      focused: !!d.focused,
      enabled: !!d.enabled,
      primary: !!d.primary,
      brightnessAvailable: !!d.brightnessAvailable,
      brightness: Math.max(0, Math.min(100, Math.round(Number(d.brightness) || 0))),
      brightnessOverride: !!d.brightnessOverride
    }
  })
}

function layoutsEqual(a, b) {
  if (!Array.isArray(a) || !Array.isArray(b) || a.length !== b.length) return false
  for (var i = 0; i < a.length; i++) {
    var da = a[i]
    var db = b[i]
    if (!da || !db) return false
    if (da.name !== db.name) return false
    if (!!da.enabled !== !!db.enabled) return false
    if (!!da.primary !== !!db.primary) return false
    if (Math.round(da.x) !== Math.round(db.x)) return false
    if (Math.round(da.y) !== Math.round(db.y)) return false
    if (Math.round(da.transform) !== Math.round(db.transform)) return false
    if (normalizeScale(da.scale) !== normalizeScale(db.scale)) return false
    if (String(da.mode || "") !== String(db.mode || "")) return false
  }
  return true
}

function computeViewport(displays, canvasWidth, canvasHeight, padding) {
  var pad = Number(padding) || 20
  var cw = Math.max(100, Number(canvasWidth) || 360)
  var ch = Math.max(80, Number(canvasHeight) || 180)

  var minX = Infinity
  var minY = Infinity
  var maxX = -Infinity
  var maxY = -Infinity
  var count = 0

  if (Array.isArray(displays)) {
    for (var i = 0; i < displays.length; i++) {
      var d = displays[i]
      if (!d || !d.enabled) continue
      var sz = logicalSize(d)
      if (d.x < minX) minX = d.x
      if (d.y < minY) minY = d.y
      if (d.x + sz.width > maxX) maxX = d.x + sz.width
      if (d.y + sz.height > maxY) maxY = d.y + sz.height
      count++
    }
  }

  if (count === 0) {
    return { scale: 0.05, offsetX: cw / 2, offsetY: ch / 2, minX: 0, minY: 0, maxX: 1920, maxY: 1080 }
  }

  var spanW = Math.max(600, maxX - minX)
  var spanH = Math.max(400, maxY - minY)
  var availW = Math.max(40, cw - pad * 2)
  var availH = Math.max(40, ch - pad * 2)

  var scale = Math.min(availW / spanW, availH / spanH)
  if (count === 1) scale = scale * 0.78
  else scale = scale * 0.84

  var centerX = (minX + maxX) / 2
  var centerY = (minY + maxY) / 2

  return {
    scale: scale,
    offsetX: cw / 2 - centerX * scale,
    offsetY: ch / 2 - centerY * scale,
    minX: minX,
    minY: minY,
    maxX: maxX,
    maxY: maxY
  }
}

function rectsOverlap(ax, ay, aw, ah, bx, by, bw, bh) {
  return ax < bx + bw && ax + aw > bx && ay < by + bh && ay + ah > by
}

function clampOverlapRange(pos, size, otherPos, otherSize, minContact) {
  var contact = Math.min(minContact, size * 0.5, otherSize * 0.5)
  var lo = otherPos - size + contact
  var hi = otherPos + otherSize - contact
  if (pos < lo) return Math.round(lo)
  if (pos > hi) return Math.round(hi)
  return Math.round(pos)
}

function overlapsAnyOther(x, y, size, others) {
  for (var i = 0; i < others.length; i++) {
    var o = others[i]
    var os = logicalSize(o)
    if (rectsOverlap(x, y, size.width, size.height, o.x, o.y, os.width, os.height)) {
      return true
    }
  }
  return false
}

// Find the closest non-overlapping edge-contact position for a box of `size`
// near `(targetX, targetY)` against `others`.
function nearestEdgePosition(targetX, targetY, size, others) {
  var minContact = 120
  var best = null
  var bestDistSq = Infinity

  for (var j = 0; j < others.length; j++) {
    var o = others[j]
    var os = logicalSize(o)

    var candidates = [
      { x: o.x + os.width, y: clampOverlapRange(targetY, size.height, o.y, os.height, minContact) },
      { x: o.x - size.width, y: clampOverlapRange(targetY, size.height, o.y, os.height, minContact) },
      { x: clampOverlapRange(targetX, size.width, o.x, os.width, minContact), y: o.y + os.height },
      { x: clampOverlapRange(targetX, size.width, o.x, os.width, minContact), y: o.y - size.height }
    ]

    for (var c = 0; c < candidates.length; c++) {
      var cand = candidates[c]
      if (overlapsAnyOther(cand.x, cand.y, size, others)) continue
      var dx = cand.x - targetX
      var dy = cand.y - targetY
      var distSq = dx * dx + dy * dy
      if (distSq < bestDistSq) {
        bestDistSq = distSq
        best = cand
      }
    }
  }

  return best
}

// Live drag snapping that ALSO prevents overlapping other monitors while dragging.
function snapPosition(displays, draggedName, rawX, rawY, threshold) {
  var snapDist = Number(threshold) > 0 ? Number(threshold) : 140
  var dragged = null
  var others = []

  for (var i = 0; i < displays.length; i++) {
    var d = displays[i]
    if (!d || !d.enabled) continue
    if (d.name === draggedName) dragged = d
    else others.push(d)
  }

  if (!dragged || others.length === 0) {
    return { x: Math.round(rawX), y: Math.round(rawY), guides: [] }
  }

  var ds = logicalSize(dragged)

  // First, if the raw drag position overlaps any other display, slide it out
  // onto the nearest non-overlapping neighbor edge (like Windows Display Settings).
  var baseX = rawX
  var baseY = rawY
  if (overlapsAnyOther(baseX, baseY, ds, others)) {
    var pushed = nearestEdgePosition(baseX, baseY, ds, others)
    if (pushed) {
      baseX = pushed.x
      baseY = pushed.y
    }
  }

  var bestDx = snapDist + 1
  var snappedX = baseX
  var xGuide = null

  var bestDy = snapDist + 1
  var snappedY = baseY
  var yGuide = null

  for (var j = 0; j < others.length; j++) {
    var o = others[j]
    var os = logicalSize(o)

    var xCandidates = [
      { target: o.x + os.width, guide: o.x + os.width },
      { target: o.x - ds.width, guide: o.x },
      { target: o.x, guide: o.x },
      { target: o.x + os.width - ds.width, guide: o.x + os.width },
      { target: o.x + (os.width - ds.width) / 2, guide: o.x + os.width / 2 }
    ]

    for (var xi = 0; xi < xCandidates.length; xi++) {
      var dx = Math.abs(baseX - xCandidates[xi].target)
      if (dx < bestDx) {
        bestDx = dx
        snappedX = xCandidates[xi].target
        xGuide = xCandidates[xi].guide
      }
    }

    var yCandidates = [
      { target: o.y + os.height, guide: o.y + os.height },
      { target: o.y - ds.height, guide: o.y },
      { target: o.y, guide: o.y },
      { target: o.y + os.height - ds.height, guide: o.y + os.height },
      { target: o.y + (os.height - ds.height) / 2, guide: o.y + os.height / 2 }
    ]

    for (var yi = 0; yi < yCandidates.length; yi++) {
      var dy = Math.abs(baseY - yCandidates[yi].target)
      if (dy < bestDy) {
        bestDy = dy
        snappedY = yCandidates[yi].target
        yGuide = yCandidates[yi].guide
      }
    }
  }

  var finalX = Math.round(bestDx <= snapDist ? snappedX : baseX)
  var finalY = Math.round(bestDy <= snapDist ? snappedY : baseY)

  // Ensure snapping itself didn't pull the tile into an overlap.
  if (overlapsAnyOther(finalX, finalY, ds, others)) {
    var safe = nearestEdgePosition(finalX, finalY, ds, others)
    if (safe) {
      finalX = Math.round(safe.x)
      finalY = Math.round(safe.y)
    }
  }

  var guides = []
  if (bestDx <= snapDist && xGuide !== null && Math.abs(finalX - snappedX) <= 1) {
    guides.push({ orientation: "v", pos: Math.round(xGuide) })
  }
  if (bestDy <= snapDist && yGuide !== null && Math.abs(finalY - snappedY) <= 1) {
    guides.push({ orientation: "h", pos: Math.round(yGuide) })
  }

  return { x: finalX, y: finalY, guides: guides }
}

// Snap movedName cleanly flush against its nearest neighbor with zero overlap
// and guaranteed edge contact so the pointer can always cross between displays.
function resolveDropLayout(displays, movedName) {
  var list = cloneDisplays(displays)
  var moved = null
  var others = []

  for (var i = 0; i < list.length; i++) {
    if (!list[i].enabled) continue
    if (list[i].name === movedName) moved = list[i]
    else others.push(list[i])
  }

  if (!moved || others.length === 0) return list

  var ms = logicalSize(moved)
  var best = nearestEdgePosition(moved.x, moved.y, ms, others)
  if (best) {
    moved.x = Math.round(best.x)
    moved.y = Math.round(best.y)
  }

  return list
}

function hasAnyOverlap(displays) {
  var enabled = []
  for (var i = 0; i < displays.length; i++) {
    if (displays[i] && displays[i].enabled) enabled.push(displays[i])
  }
  for (var a = 0; a < enabled.length; a++) {
    var sa = logicalSize(enabled[a])
    for (var b = a + 1; b < enabled.length; b++) {
      var sb = logicalSize(enabled[b])
      if (rectsOverlap(enabled[a].x, enabled[a].y, sa.width, sa.height, enabled[b].x, enabled[b].y, sb.width, sb.height)) {
        return true
      }
    }
  }
  return false
}

// Guarantee zero overlaps across all enabled monitors (anchoring primary first).
function resolveAllOverlaps(displays) {
  var list = cloneDisplays(displays)
  if (!hasAnyOverlap(list)) return list

  var placed = []
  // Place primary first, then remaining enabled displays
  var order = []
  for (var i = 0; i < list.length; i++) {
    if (list[i].enabled && list[i].primary) order.push(list[i])
  }
  for (var j = 0; j < list.length; j++) {
    if (list[j].enabled && !list[j].primary) order.push(list[j])
  }

  for (var k = 0; k < order.length; k++) {
    var cur = order[k]
    var sz = logicalSize(cur)
    if (placed.length > 0 && overlapsAnyOther(cur.x, cur.y, sz, placed)) {
      var safe = nearestEdgePosition(cur.x, cur.y, sz, placed)
      if (safe) {
        cur.x = Math.round(safe.x)
        cur.y = Math.round(safe.y)
      }
    }
    placed.push(cur)
  }

  return list
}

function normalizeOrigin(displays) {
  var list = resolveAllOverlaps(displays)
  var anchor = null

  for (var i = 0; i < list.length; i++) {
    if (list[i].enabled && list[i].primary) {
      anchor = list[i]
      break
    }
  }
  if (!anchor) {
    for (var j = 0; j < list.length; j++) {
      if (list[j].enabled) {
        anchor = list[j]
        list[j].primary = true
        break
      }
    }
  }
  if (!anchor) return list

  var ox = Math.round(anchor.x)
  var oy = Math.round(anchor.y)
  for (var k = 0; k < list.length; k++) {
    if (!list[k].enabled) continue
    list[k].x = Math.round(list[k].x - ox)
    list[k].y = Math.round(list[k].y - oy)
  }
  return list
}

function serializeForApply(displays) {
  var normalized = normalizeOrigin(displays)
  return JSON.stringify(normalized.map(function(d) {
    return {
      name: d.name,
      enabled: !!d.enabled,
      primary: !!d.primary,
      x: Math.round(d.x),
      y: Math.round(d.y),
      width: Math.round(d.width),
      height: Math.round(d.height),
      refreshRate: Number(d.refreshRate) || 60,
      mode: formatModeValue(d.width, d.height, d.refreshRate),
      scale: Number(d.scale) || 1,
      transform: Math.round(d.transform) % 4
    }
  }))
}

function masterBrightnessTargets(displays, overridesMap) {
  var targets = []
  if (!Array.isArray(displays)) return targets
  var ov = (overridesMap && typeof overridesMap === "object") ? overridesMap : {}
  for (var i = 0; i < displays.length; i++) {
    var d = displays[i]
    if (!d || !d.enabled || !d.brightnessAvailable) continue
    if (ov[d.name] === true) continue
    targets.push(d.name)
  }
  return targets
}

function countBrightnessOverrides(displays, overridesMap) {
  var count = 0
  if (!Array.isArray(displays)) return 0
  var ov = (overridesMap && typeof overridesMap === "object") ? overridesMap : {}
  for (var i = 0; i < displays.length; i++) {
    var d = displays[i]
    if (!d || !d.enabled || !d.brightnessAvailable) continue
    if (ov[d.name] === true) count++
  }
  return count
}

function buildBrightnessPayload(masterPercent, overridesMap, targetsMap) {
  var cleanOverrides = {}
  if (overridesMap && typeof overridesMap === "object") {
    var ovKeys = Object.keys(overridesMap)
    for (var i = 0; i < ovKeys.length; i++) {
      if (overridesMap[ovKeys[i]] === true) cleanOverrides[ovKeys[i]] = true
    }
  }
  var targets = []
  if (targetsMap && typeof targetsMap === "object") {
    var tKeys = Object.keys(targetsMap)
    for (var j = 0; j < tKeys.length; j++) {
      targets.push({
        monitor: tKeys[j],
        percent: clampBrightness(targetsMap[tKeys[j]])
      })
    }
  }
  return JSON.stringify({
    state: {
      master: clampBrightness(masterPercent),
      overrides: cleanOverrides
    },
    targets: targets
  })
}

if (typeof module !== "undefined") {
  module.exports = {
    clampBrightness: clampBrightness,
    normalizeScale: normalizeScale,
    cleanScale: cleanScale,
    matchingScaleIndex: matchingScaleIndex,
    availableScales: availableScales,
    brightnessName: brightnessName,
    sanitizeText: sanitizeText,
    parseDisplays: parseDisplays,
    logicalSize: logicalSize,
    orientationLabel: orientationLabel,
    formatModeValue: formatModeValue,
    formatResolutionValue: formatResolutionValue,
    formatResolutionLabel: formatResolutionLabel,
    formatRefreshValue: formatRefreshValue,
    formatRefreshLabel: formatRefreshLabel,
    parseModeString: parseModeString,
    parseResolutionString: parseResolutionString,
    parseModeOptions: parseModeOptions,
    resolutionOptionsFor: resolutionOptionsFor,
    refreshOptionsFor: refreshOptionsFor,
    pickRefreshForResolution: pickRefreshForResolution,
    detectPrimaryName: detectPrimaryName,
    parseState: parseState,
    cloneDisplays: cloneDisplays,
    layoutsEqual: layoutsEqual,
    computeViewport: computeViewport,
    snapPosition: snapPosition,
    resolveDropLayout: resolveDropLayout,
    hasAnyOverlap: hasAnyOverlap,
    resolveAllOverlaps: resolveAllOverlaps,
    normalizeOrigin: normalizeOrigin,
    serializeForApply: serializeForApply,
    masterBrightnessTargets: masterBrightnessTargets,
    countBrightnessOverrides: countBrightnessOverrides,
    buildBrightnessPayload: buildBrightnessPayload
  }
}
