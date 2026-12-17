import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Ui
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

Panel {
  id: root
  moduleName: "omarchy.monitor"
  ipcTarget: "omarchy.monitor"
  manageIpc: false

  readonly property string pluginDir: String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "").replace(/\/$/, "")
  readonly property string readStateScript: pluginDir + "/read-state.sh"
  readonly property string applyLayoutScript: pluginDir + "/apply-layout.sh"
  readonly property string setBrightnessScript: pluginDir + "/set-brightness.sh"

  // Shared control height so every button and dropdown in the panel matches.
  readonly property int controlHeight: Style.spacing.controlHeight
  readonly property int formLabelWidth: Style.space(86)

  property int brightnessPercent: 0
  property bool brightnessAvailable: false
  property int brightnessCapableCount: 0
  property var brightnessOverrides: ({})
  property var pendingBrightnessTargets: ({})
  property bool brightnessStateDirty: false
  property string focusedMonitor: ""

  // Live displays as reported by Hyprland, and draft displays being arranged.
  property var liveDisplays: []
  property var draftDisplays: []
  property int enabledDisplayCount: 0
  property string selectedMonitorName: ""
  property bool applyingLayout: false
  property string applyError: ""

  // Active drag state on the arrangement canvas. Stored as scalars so the
  // Repeater never destroys/recreates the dragged tile mid-drag.
  property string draggingName: ""
  property real dragLiveX: 0
  property real dragLiveY: 0
  property var dragViewport: null
  property var snapGuides: []

  // Carry sub-notch touchpad deltas between wheel events.
  property real wheelAccumulator: 0

  readonly property bool hasPendingChanges: !Model.layoutsEqual(liveDisplays, draftDisplays)

  readonly property var selectedDisplay: {
    if (!draftDisplays || draftDisplays.length === 0) return null
    for (var i = 0; i < draftDisplays.length; i++) {
      if (draftDisplays[i] && draftDisplays[i].name === selectedMonitorName) return draftDisplays[i]
    }
    return draftDisplays[0]
  }

  readonly property int brightnessOverrideCount: Model.countBrightnessOverrides(liveDisplays, brightnessOverrides)
  readonly property bool selectedHasBrightness: selectedDisplay !== null && selectedDisplay.enabled && selectedDisplay.brightnessAvailable
  readonly property bool selectedBrightnessOverridden: selectedDisplay !== null && brightnessOverrides[selectedDisplay.name] === true
  readonly property int selectedBrightnessPercent: selectedDisplay ? selectedDisplay.brightness : brightnessPercent

  readonly property var selectedResolutionOptions: {
    var d = selectedDisplay
    if (!d) return []
    return Model.resolutionOptionsFor(d.modeOptions, d.width, d.height)
  }

  readonly property var selectedRefreshOptions: {
    var d = selectedDisplay
    if (!d) return []
    return Model.refreshOptionsFor(d.modeOptions, d.width, d.height, d.refreshRate)
  }

  readonly property int draftEnabledCount: {
    var count = 0
    for (var i = 0; i < draftDisplays.length; i++) {
      if (draftDisplays[i] && draftDisplays[i].enabled) count++
    }
    return count
  }

  readonly property var disabledDraftDisplays: {
    var list = []
    for (var i = 0; i < draftDisplays.length; i++) {
      if (draftDisplays[i] && !draftDisplays[i].enabled) list.push(draftDisplays[i])
    }
    return list
  }

  readonly property var scalePresets: ["1", "1.25", "1.6", "2", "3", "4"]
  readonly property var scaleValues: {
    var d = selectedDisplay
    if (d && d.width > 0 && d.height > 0) {
      return Model.availableScales(scalePresets, d.width, d.height)
    }
    return scalePresets
  }

  readonly property var orientationOptions: [
    { value: "0", label: "0°", tooltip: "Landscape" },
    { value: "1", label: "90°", tooltip: "Portrait (90°)" },
    { value: "2", label: "180°", tooltip: "Landscape (flipped)" },
    { value: "3", label: "270°", tooltip: "Portrait (270°)" }
  ]

  // Text size slider — curated notches (px).
  readonly property var textSizeStops: [9, 10, 11, 12, 14, 16, 20]
  property int textSizePreviewIndex: -1
  property bool reflowingText: false

  function markReflowing() {
    root.reflowingText = true
    reflowSettle.restart()
  }

  function brightnessIpc(percent) {
    var value = Number(percent)
    root.setBrightness(value)
    return "got " + root.brightnessPercent
  }

  function stateIpc() {
    var d = root.selectedDisplay
    return JSON.stringify({
      brightness: root.brightnessPercent,
      brightnessAvailable: root.brightnessAvailable,
      brightnessOverrides: root.brightnessOverrides,
      focusedMonitor: root.focusedMonitor,
      selectedMonitor: root.selectedMonitorName,
      scale: d ? Model.normalizeScale(d.scale) : "",
      hasPendingChanges: root.hasPendingChanges,
      displays: root.liveDisplays
    })
  }

  ShellIpc {
    target: "omarchy.monitor"

    function brightness(percent: string): string { return root.brightnessIpc(percent) }
    function state(): string { return root.stateIpc() }
    function open() { root.open() }
    function close() { root.close() }
    function toggle() { root.toggle() }
    function show() { root.open() }
    function hide() { root.close() }
  }

  function refresh() {
    if (!stateProc.running) stateProc.running = true
  }

  function brightnessBusy() {
    return setBrightnessProc.running
      || brightnessDebounce.running
      || selectedBrightnessDebounce.running
      || root.brightnessStateDirty
      || Object.keys(root.pendingBrightnessTargets).length > 0
  }

  function updateDisplaysBrightnessLocal(updatesMap, overrideUpdatesMap) {
    var nextLive = Model.cloneDisplays(root.liveDisplays)
    var nextDraft = Model.cloneDisplays(root.draftDisplays)
    var i, name

    for (i = 0; i < nextLive.length; i++) {
      name = nextLive[i].name
      if (updatesMap && updatesMap[name] !== undefined) nextLive[i].brightness = updatesMap[name]
      if (overrideUpdatesMap && overrideUpdatesMap[name] !== undefined) nextLive[i].brightnessOverride = overrideUpdatesMap[name]
    }
    for (i = 0; i < nextDraft.length; i++) {
      name = nextDraft[i].name
      if (updatesMap && updatesMap[name] !== undefined) nextDraft[i].brightness = updatesMap[name]
      if (overrideUpdatesMap && overrideUpdatesMap[name] !== undefined) nextDraft[i].brightnessOverride = overrideUpdatesMap[name]
    }

    root.liveDisplays = nextLive
    root.draftDisplays = nextDraft
  }

  function flushBrightnessWrites() {
    if (setBrightnessProc.running) return
    var targetKeys = Object.keys(root.pendingBrightnessTargets)
    if (!root.brightnessStateDirty && targetKeys.length === 0) return

    var payload = Model.buildBrightnessPayload(root.brightnessPercent, root.brightnessOverrides, root.pendingBrightnessTargets)
    root.pendingBrightnessTargets = ({})
    root.brightnessStateDirty = false
    setBrightnessProc.command = [root.setBrightnessScript, payload]
    setBrightnessProc.running = true
  }

  function setMasterBrightness(value) {
    var percent = Model.clampBrightness(value)
    root.brightnessPercent = percent

    var targets = Model.masterBrightnessTargets(root.liveDisplays, root.brightnessOverrides)
    if (targets.length === 0 && root.brightnessCapableCount === 0 && root.focusedMonitor !== "") {
      targets = [root.focusedMonitor]
    }

    var nextPending = Object.assign({}, root.pendingBrightnessTargets)
    var localUpdates = {}
    for (var i = 0; i < targets.length; i++) {
      nextPending[targets[i]] = percent
      localUpdates[targets[i]] = percent
    }

    if (targets.length > 0) {
      root.updateDisplaysBrightnessLocal(localUpdates, null)
    }

    root.pendingBrightnessTargets = nextPending
    root.brightnessStateDirty = true
    root.flushBrightnessWrites()
  }

  function setBrightness(value) {
    root.setMasterBrightness(value)
  }

  function previewMasterBrightness(value) {
    root.brightnessPercent = Model.clampBrightness(value)
    brightnessDebounce.restart()
  }

  function setMonitorBrightness(monitorName, value) {
    if (!monitorName) return
    var percent = Model.clampBrightness(value)
    var updates = {}
    updates[monitorName] = percent
    root.updateDisplaysBrightnessLocal(updates, null)

    var nextPending = Object.assign({}, root.pendingBrightnessTargets)
    nextPending[monitorName] = percent
    root.pendingBrightnessTargets = nextPending
    root.brightnessStateDirty = true
    root.flushBrightnessWrites()
  }

  function setSelectedBrightness(value) {
    var d = root.selectedDisplay
    if (!d || !d.brightnessAvailable) return
    root.setMonitorBrightness(d.name, value)
  }

  function previewSelectedBrightness(value) {
    var d = root.selectedDisplay
    if (!d || !d.brightnessAvailable) return
    var percent = Model.clampBrightness(value)
    var updates = {}
    updates[d.name] = percent
    root.updateDisplaysBrightnessLocal(updates, null)
    selectedBrightnessDebounce.targetMonitor = d.name
    selectedBrightnessDebounce.targetPercent = percent
    selectedBrightnessDebounce.restart()
  }

  function toggleSelectedBrightnessOverride() {
    var d = root.selectedDisplay
    if (!d || !d.brightnessAvailable) return

    var nextOv = Object.assign({}, root.brightnessOverrides)
    var overrideUpdates = {}
    var brightnessUpdates = null
    var nextPending = Object.assign({}, root.pendingBrightnessTargets)

    if (nextOv[d.name] === true) {
      delete nextOv[d.name]
      overrideUpdates[d.name] = false
      brightnessUpdates = {}
      brightnessUpdates[d.name] = root.brightnessPercent
      nextPending[d.name] = root.brightnessPercent
    } else {
      nextOv[d.name] = true
      overrideUpdates[d.name] = true
      if (d.brightness <= 0 && root.brightnessPercent > 0) {
        brightnessUpdates = {}
        brightnessUpdates[d.name] = root.brightnessPercent
      }
    }

    root.brightnessOverrides = nextOv
    root.updateDisplaysBrightnessLocal(brightnessUpdates, overrideUpdates)
    root.pendingBrightnessTargets = nextPending
    root.brightnessStateDirty = true
    root.flushBrightnessWrites()
  }

  function showBrightnessOsd(percent) {
    if (!bar || !bar.shell) return
    bar.shell.summon("omarchy.osd", JSON.stringify({
      icon: "brightness",
      value: percent
    }))
  }

  function brightnessName(percent) {
    return Model.brightnessName(percent, Commons.I18n.t)
  }

  function activeScaleIndex() {
    var d = root.selectedDisplay
    if (!d) return -1
    return Model.matchingScaleIndex(root.scaleValues, d.scale, d.width, d.height)
  }

  function effectiveScale(scale) {
    var d = root.selectedDisplay
    if (d && d.width > 0 && d.height > 0) {
      return Model.cleanScale(scale, d.width, d.height)
    }
    return Model.normalizeScale(scale)
  }

  // ---- Draft layout mutation helpers ----
  function updateSelectedDisplay(mutator, resnap) {
    var targetName = root.selectedMonitorName
    if (!targetName && root.draftDisplays.length > 0) targetName = root.draftDisplays[0].name
    if (!targetName) return

    var next = Model.cloneDisplays(root.draftDisplays)
    var found = null
    for (var i = 0; i < next.length; i++) {
      if (next[i].name === targetName) {
        found = next[i]
        break
      }
    }
    if (!found) return

    mutator(found, next)
    if (resnap && found.enabled) {
      next = Model.resolveDropLayout(next, found.name)
    }
    next = Model.normalizeOrigin(next)
    root.applyError = ""
    root.draftDisplays = next
  }

  function setSelectedOrientation(transformStr) {
    var t = parseInt(transformStr, 10)
    if (!isFinite(t)) return
    updateSelectedDisplay(function(d) {
      d.transform = ((t % 4) + 4) % 4
    }, true)
  }

  function setSelectedPrimary() {
    updateSelectedDisplay(function(d, list) {
      if (!d.enabled) return
      for (var i = 0; i < list.length; i++) {
        list[i].primary = (list[i].name === d.name)
      }
    }, false)
  }

  function setSelectedScale(scaleVal) {
    var d = root.selectedDisplay
    if (!d) return
    var eff = Number(Model.cleanScale(scaleVal, d.width, d.height))
    if (!isFinite(eff) || eff <= 0) return
    updateSelectedDisplay(function(item) {
      item.scale = eff
    }, true)
  }

  function setSelectedResolution(resValue) {
    var parsed = Model.parseResolutionString(resValue)
    if (!parsed) return
    updateSelectedDisplay(function(d) {
      d.width = parsed.width
      d.height = parsed.height
      d.resolution = Model.formatResolutionValue(d.width, d.height)
      d.refreshRate = Model.pickRefreshForResolution(d.modeOptions, d.width, d.height, d.refreshRate)
      d.refreshValue = Model.formatRefreshValue(d.refreshRate)
      d.mode = Model.formatModeValue(d.width, d.height, d.refreshRate)
      var eff = Number(Model.cleanScale(d.scale, d.width, d.height))
      if (isFinite(eff) && eff > 0) d.scale = eff
    }, true)
  }

  function setSelectedRefresh(refreshStr) {
    var rate = parseFloat(refreshStr)
    if (!isFinite(rate) || rate <= 0) return
    updateSelectedDisplay(function(d) {
      d.refreshRate = rate
      d.refreshValue = Model.formatRefreshValue(rate)
      d.mode = Model.formatModeValue(d.width, d.height, rate)
    }, false)
  }

  function toggleSelectedEnabled() {
    var d = root.selectedDisplay
    if (!d) return
    if (d.enabled && root.draftEnabledCount <= 1) return

    updateSelectedDisplay(function(item, list) {
      item.enabled = !item.enabled
      if (!item.enabled && item.primary) {
        item.primary = false
        for (var i = 0; i < list.length; i++) {
          if (list[i].enabled) {
            list[i].primary = true
            break
          }
        }
      }
    }, true)
  }

  function resetDraft() {
    root.draggingName = ""
    root.dragViewport = null
    root.snapGuides = []
    root.applyError = ""
    root.draftDisplays = Model.cloneDisplays(root.liveDisplays)
  }

  function applyLayout() {
    if (root.applyingLayout || !root.hasPendingChanges) return
    root.applyingLayout = true
    root.applyError = ""
    var payload = Model.serializeForApply(root.draftDisplays)
    applyProc.command = [root.applyLayoutScript, payload]
    applyProc.running = true
  }

  function finishDrag(name) {
    var next = Model.cloneDisplays(root.draftDisplays)
    for (var i = 0; i < next.length; i++) {
      if (next[i].name === name) {
        next[i].x = Math.round(root.dragLiveX)
        next[i].y = Math.round(root.dragLiveY)
        break
      }
    }
    var resolved = Model.resolveDropLayout(next, name)
    var normalized = Model.normalizeOrigin(resolved)
    root.draggingName = ""
    root.dragViewport = null
    root.snapGuides = []
    root.draftDisplays = normalized
  }

  // ---- Text size ----
  function nearestTextStop(px) {
    var best = 0
    var bestDist = 1e9
    for (var i = 0; i < textSizeStops.length; i++) {
      var d = Math.abs(textSizeStops[i] - px)
      if (d < bestDist) { bestDist = d; best = i }
    }
    return best
  }

  function currentTextIndex() {
    return textSizePreviewIndex >= 0 ? textSizePreviewIndex : nearestTextStop(Style.font.baseSize)
  }

  function displayedTextPx() {
    return textSizePreviewIndex >= 0 ? textSizeStops[textSizePreviewIndex] : Style.font.baseSize
  }

  function setTextSize(px) {
    textScaleProc.command = ["omarchy-display-text-size", String(px)]
    if (!textScaleProc.running) textScaleProc.running = true
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Component.onCompleted: refresh()

  onOpenedChanged: {
    if (opened) {
      root.applyError = ""
      refresh()
    } else {
      root.draggingName = ""
      root.dragViewport = null
      root.snapGuides = []
    }
  }

  Timer {
    interval: 5000
    running: root.opened && !root.hasPendingChanges && root.draggingName === ""
    repeat: true
    onTriggered: root.refresh()
  }

  Process {
    id: stateProc
    command: [root.readStateScript]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = Model.parseState(text)
        var preserveBrightness = root.brightnessBusy()
        root.brightnessAvailable = parsed.brightnessAvailable
        root.brightnessCapableCount = parsed.brightnessCapableCount
        root.focusedMonitor = parsed.focusedMonitor
        root.enabledDisplayCount = parsed.enabledDisplayCount

        if (!preserveBrightness) {
          root.brightnessPercent = parsed.brightnessPercent
          root.brightnessOverrides = parsed.brightnessOverrides
        } else {
          // Keep optimistic local brightness/override state while writes are in flight.
          var existingByName = {}
          for (var e = 0; e < root.liveDisplays.length; e++) {
            existingByName[root.liveDisplays[e].name] = root.liveDisplays[e]
          }
          for (var p = 0; p < parsed.displays.length; p++) {
            var pd = parsed.displays[p]
            var prev = existingByName[pd.name]
            if (prev) {
              pd.brightness = prev.brightness
              pd.brightnessOverride = root.brightnessOverrides[pd.name] === true
            }
          }
        }

        var hadChanges = root.hasPendingChanges && root.liveDisplays.length > 0
        root.liveDisplays = parsed.displays

        if ((!hadChanges && root.draggingName === "") || root.draftDisplays.length === 0) {
          root.draftDisplays = Model.cloneDisplays(parsed.displays)
        } else if (!preserveBrightness) {
          // Keep draft layout intact while syncing fresh per-display brightness readings.
          var freshByName = {}
          for (var f = 0; f < parsed.displays.length; f++) {
            freshByName[parsed.displays[f].name] = parsed.displays[f]
          }
          var nextDraft = Model.cloneDisplays(root.draftDisplays)
          for (var u = 0; u < nextDraft.length; u++) {
            var fd = freshByName[nextDraft[u].name]
            if (fd) {
              nextDraft[u].brightnessAvailable = fd.brightnessAvailable
              nextDraft[u].brightness = fd.brightness
              nextDraft[u].brightnessOverride = fd.brightnessOverride
            }
          }
          root.draftDisplays = nextDraft
        }

        // Keep selected monitor valid, defaulting to focused or primary display.
        var validSelection = false
        for (var i = 0; i < root.draftDisplays.length; i++) {
          if (root.draftDisplays[i].name === root.selectedMonitorName) {
            validSelection = true
            break
          }
        }
        if (!validSelection && root.draftDisplays.length > 0) {
          var preferred = ""
          for (var j = 0; j < root.draftDisplays.length; j++) {
            if (root.draftDisplays[j].focused) { preferred = root.draftDisplays[j].name; break }
          }
          if (!preferred) {
            for (var k = 0; k < root.draftDisplays.length; k++) {
              if (root.draftDisplays[k].primary) { preferred = root.draftDisplays[k].name; break }
            }
          }
          root.selectedMonitorName = preferred || root.draftDisplays[0].name
        }
      }
    }
  }

  Process {
    id: applyProc
    stdout: StdioCollector { waitForEnd: true }
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var err = Model.sanitizeText(text)
        if (err !== "") root.applyError = err
      }
    }
    onRunningChanged: {
      if (running) return
      root.applyingLayout = false
      if (root.applyError === "") {
        root.liveDisplays = Model.cloneDisplays(root.draftDisplays)
      }
      postApplyRefresh.restart()
    }
  }

  Timer {
    id: postApplyRefresh
    interval: 260
    repeat: false
    onTriggered: root.refresh()
  }

  Timer {
    id: brightnessDebounce
    interval: 180
    repeat: false
    onTriggered: root.setMasterBrightness(root.brightnessPercent)
  }

  Timer {
    id: selectedBrightnessDebounce
    interval: 180
    repeat: false
    property string targetMonitor: ""
    property int targetPercent: 100
    onTriggered: root.setMonitorBrightness(targetMonitor, targetPercent)
  }

  Process {
    id: setBrightnessProc
    stdout: StdioCollector { waitForEnd: true }
    onRunningChanged: {
      if (running) return
      root.flushBrightnessWrites()
    }
  }

  Process {
    id: textScaleProc
    stdout: StdioCollector { waitForEnd: true }
  }

  Timer {
    id: reflowSettle
    interval: 300
    repeat: false
    onTriggered: root.reflowingText = false
  }

  Connections {
    target: Style
    function onFontBaseSizeChanged() {
      root.markReflowing()
      if (root.textSizePreviewIndex >= 0
          && root.nearestTextStop(Style.font.baseSize) === root.textSizePreviewIndex)
        root.textSizePreviewIndex = -1
    }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: Quickshell.screens.length > 1 ? "󰍺" : "󰍹"
    onPressed: function(b) { root.toggle() }
    onWheelMoved: function(delta) {
      if (!root.brightnessAvailable) return
      var wheel = Util.wheelSteps(root.wheelAccumulator, delta)
      root.wheelAccumulator = wheel.remainder
      if (wheel.steps === 0) return
      root.setBrightness(root.brightnessPercent + wheel.steps * 5)
      root.showBrightnessOsd(root.brightnessPercent)
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(420))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(690))

    content: PanelKeyCatcher {
      id: keyCatcher
      property alias scrollArea: scrollArea
      implicitHeight: panelColumn.implicitHeight
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      ScrollView {
        id: scrollArea
        anchors.fill: parent
        clip: true
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        ScrollBar.vertical.policy: panelColumn.implicitHeight > height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
        Binding {
          target: scrollArea.contentItem
          property: "interactive"
          value: root.draggingName === "" && panelColumn.implicitHeight > scrollArea.height
        }

        Column {
          id: panelColumn
          width: scrollArea.availableWidth
          spacing: Style.space(12)

          // ---------- Hero: display icon · title/status ----------
          Item {
            width: parent.width
            implicitHeight: Math.max(heroIcon.implicitHeight, heroLabels.implicitHeight)

            Text {
              id: heroIcon
              textFormat: Text.PlainText
              text: root.draftDisplays.length > 1 ? "󰍺" : "󰍹"
              color: root.bar.foreground
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.display
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
            }

            Column {
              id: heroLabels
              anchors.left: heroIcon.right
              anchors.leftMargin: Style.space(14)
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)

              Text {
                text: Commons.I18n.t("monitor.display")
                textFormat: Text.PlainText
                color: root.bar.foreground
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.title
                font.bold: true
                elide: Text.ElideRight
                width: parent.width
              }

              Text {
                id: heroLabel
                textFormat: Text.PlainText
                text: {
                  if (root.brightnessAvailable) {
                    return root.brightnessName(brightnessSlider.dragging ? brightnessSlider.liveValue : root.brightnessPercent).toUpperCase()
                  }
                  if (root.draftDisplays.length > 1) {
                    return root.draftEnabledCount + " ACTIVE · DRAG TO ARRANGE"
                  }
                  return Commons.I18n.t("monitor.fixedBrightness")
                }
                color: Qt.darker(root.bar.foreground, 1.4)
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                font.letterSpacing: 1.2
                elide: Text.ElideRight
                width: parent.width
              }
            }
          }

          // ---------- Arrangement Canvas ----------
          PanelSeparator {
            visible: root.draftDisplays.length > 0
            foreground: root.bar.foreground
          }

          Column {
            visible: root.draftDisplays.length > 0
            width: parent.width
            spacing: Style.space(8)

            Item {
              width: parent.width
              implicitHeight: Math.max(arrangeHeader.implicitHeight, arrangeHint.implicitHeight)

              PanelSectionHeader {
                id: arrangeHeader
                text: "ARRANGEMENT"
                foreground: root.bar.foreground
                fontFamily: root.bar.fontFamily
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
              }

              Text {
                id: arrangeHint
                textFormat: Text.PlainText
                text: root.applyingLayout
                  ? "Applying..."
                  : (root.hasPendingChanges
                    ? "Unsaved changes"
                    : (root.draftEnabledCount > 1 ? "Drag displays to arrange" : "Single display"))
                color: root.hasPendingChanges ? Commons.Color.accent : Qt.darker(root.bar.foreground, 1.4)
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: root.hasPendingChanges
                anchors.right: parent.right
                anchors.rightMargin: Style.space(4)
                anchors.verticalCenter: parent.verticalCenter
              }
            }

            BorderSurface {
              id: arrangementCanvas
              width: parent.width
              height: root.draftEnabledCount > 1 ? Style.space(176) : Style.space(120)
              radius: Style.cornerRadius
              clip: true
              color: Qt.rgba(root.bar.foreground.r, root.bar.foreground.g, root.bar.foreground.b, 0.03)
              borderSpec: Border.controlSpec("normal", root.bar.foreground, Commons.Color.accent)

              readonly property var liveViewport: Model.computeViewport(root.draftDisplays, width, height, Style.space(16))
              readonly property var activeViewport: root.dragViewport ? root.dragViewport : liveViewport

              // Subtle dot grid for spatial reference.
              Canvas {
                id: dotGrid
                anchors.fill: parent
                opacity: 0.14
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()
                onPaint: {
                  var ctx = getContext("2d")
                  ctx.clearRect(0, 0, width, height)
                  ctx.fillStyle = root.bar.foreground
                  var step = 16
                  for (var gx = step; gx < width; gx += step) {
                    for (var gy = step; gy < height; gy += step) {
                      ctx.fillRect(gx, gy, 1, 1)
                    }
                  }
                }
              }

              // Snap guide lines shown while dragging.
              Repeater {
                model: root.snapGuides

                Rectangle {
                  required property var modelData
                  readonly property var vp: arrangementCanvas.activeViewport
                  visible: root.draggingName !== ""
                  color: Commons.Color.accent
                  opacity: 0.65
                  x: modelData.orientation === "v" ? Math.round(vp.offsetX + modelData.pos * vp.scale) : 0
                  y: modelData.orientation === "h" ? Math.round(vp.offsetY + modelData.pos * vp.scale) : 0
                  width: modelData.orientation === "v" ? 1 : arrangementCanvas.width
                  height: modelData.orientation === "h" ? 1 : arrangementCanvas.height
                  z: 5
                }
              }

              // Display tiles.
              Repeater {
                model: root.draftDisplays

                BorderSurface {
                  id: tile
                  required property var modelData
                  required property int index

                  visible: modelData && modelData.enabled
                  readonly property var vp: arrangementCanvas.activeViewport
                  readonly property var lsize: Model.logicalSize(modelData)
                  readonly property bool isSelected: modelData.name === root.selectedMonitorName
                  readonly property bool isDragging: modelData.name === root.draggingName
                  readonly property bool isHovered: tileMouse.containsMouse

                  z: isDragging ? 20 : (isSelected ? 10 : 1)
                  radius: Math.max(2, Style.cornerRadius)

                  x: Math.round(vp.offsetX + (isDragging ? root.dragLiveX : modelData.x) * vp.scale)
                  y: Math.round(vp.offsetY + (isDragging ? root.dragLiveY : modelData.y) * vp.scale)
                  width: Math.max(Style.space(42), Math.round(lsize.width * vp.scale))
                  height: Math.max(Style.space(34), Math.round(lsize.height * vp.scale))

                  Behavior on x {
                    enabled: !tile.isDragging
                    NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic }
                  }
                  Behavior on y {
                    enabled: !tile.isDragging
                    NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic }
                  }
                  Behavior on width {
                    enabled: !tile.isDragging
                    NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic }
                  }
                  Behavior on height {
                    enabled: !tile.isDragging
                    NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic }
                  }

                  color: isDragging
                    ? Style.pressedFillFor(root.bar.foreground, Commons.Color.accent)
                    : (isSelected
                      ? Style.selectedFillFor(root.bar.foreground, Commons.Color.accent)
                      : (isHovered
                        ? Style.hoverFillFor(root.bar.foreground, Commons.Color.accent)
                        : Qt.rgba(root.bar.foreground.r, root.bar.foreground.g, root.bar.foreground.b, 0.08)))

                  borderSpec: isSelected || isDragging
                    ? Border.controlSpec("selected", Commons.Color.accent, Commons.Color.accent)
                    : Border.controlSpec(isHovered ? "hover-cursor" : "normal", root.bar.foreground, Commons.Color.accent)

                  // Top-left number + primary star badge
                  Row {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.margins: Style.space(5)
                    spacing: Style.space(3)

                    Text {
                      textFormat: Text.PlainText
                      text: String(tile.index + 1)
                      color: tile.isSelected ? Commons.Color.accent : root.bar.foreground
                      font.family: root.bar.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                      anchors.verticalCenter: parent.verticalCenter
                    }

                    Text {
                      visible: tile.modelData.primary
                      textFormat: Text.PlainText
                      text: "★"
                      color: Commons.Color.accent
                      font.family: root.bar.fontFamily
                      font.pixelSize: Style.font.caption
                      anchors.verticalCenter: parent.verticalCenter
                    }
                  }

                  // Bottom-right orientation indicator when rotated
                  Text {
                    visible: tile.modelData.transform !== 0 && tile.width >= Style.space(48)
                    anchors.bottom: parent.bottom
                    anchors.right: parent.right
                    anchors.margins: Style.space(4)
                    textFormat: Text.PlainText
                    text: Model.orientationLabel(tile.modelData.transform)
                    color: Qt.darker(root.bar.foreground, 1.35)
                    font.family: root.bar.fontFamily
                    font.pixelSize: Math.max(9, Style.font.caption - 1)
                    font.bold: true
                  }

                  // Center connector name + optional model
                  Column {
                    anchors.centerIn: parent
                    width: parent.width - Style.space(10)
                    spacing: Style.space(1)

                    Text {
                      textFormat: Text.PlainText
                      text: tile.modelData.name
                      color: root.bar.foreground
                      font.family: root.bar.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                      horizontalAlignment: Text.AlignHCenter
                      elide: Text.ElideRight
                      width: parent.width
                    }

                    Text {
                      visible: tile.modelData.model !== "" && tile.height >= Style.space(64) && tile.width >= Style.space(70)
                      textFormat: Text.PlainText
                      text: tile.modelData.model
                      color: Qt.darker(root.bar.foreground, 1.45)
                      font.family: root.bar.fontFamily
                      font.pixelSize: Math.max(9, Style.font.caption - 1)
                      horizontalAlignment: Text.AlignHCenter
                      elide: Text.ElideRight
                      width: parent.width
                    }
                  }

                  MouseArea {
                    id: tileMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: root.draftEnabledCount > 1
                      ? (pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor)
                      : Qt.PointingHandCursor

                    property real pressSceneX: 0
                    property real pressSceneY: 0
                    property real startLogicalX: 0
                    property real startLogicalY: 0
                    property bool moved: false

                    onPressed: function(mouse) {
                      root.selectedMonitorName = tile.modelData.name
                      moved = false
                      if (root.draftEnabledCount <= 1) return

                      var pt = tile.mapToItem(arrangementCanvas, mouse.x, mouse.y)
                      pressSceneX = pt.x
                      pressSceneY = pt.y
                      startLogicalX = tile.modelData.x
                      startLogicalY = tile.modelData.y
                      root.dragLiveX = startLogicalX
                      root.dragLiveY = startLogicalY
                      root.dragViewport = arrangementCanvas.liveViewport
                      root.draggingName = tile.modelData.name
                      root.snapGuides = []
                    }

                    onPositionChanged: function(mouse) {
                      if (!pressed || root.draggingName !== tile.modelData.name || !root.dragViewport) return
                      var pt = tile.mapToItem(arrangementCanvas, mouse.x, mouse.y)
                      var dxPx = pt.x - pressSceneX
                      var dyPx = pt.y - pressSceneY
                      if (!moved && Math.abs(dxPx) < 3 && Math.abs(dyPx) < 3) return
                      moved = true

                      var vp = root.dragViewport
                      var rawX = startLogicalX + dxPx / vp.scale
                      var rawY = startLogicalY + dyPx / vp.scale
                      var snapThreshold = Math.max(80, Math.round(14 / vp.scale))
                      var snapped = Model.snapPosition(root.draftDisplays, tile.modelData.name, rawX, rawY, snapThreshold)
                      root.dragLiveX = snapped.x
                      root.dragLiveY = snapped.y
                      root.snapGuides = snapped.guides
                    }

                    onReleased: {
                      if (root.draggingName === tile.modelData.name) {
                        if (moved) {
                          root.finishDrag(tile.modelData.name)
                        } else {
                          root.draggingName = ""
                          root.dragViewport = null
                          root.snapGuides = []
                        }
                      }
                    }

                    onCanceled: {
                      if (root.draggingName === tile.modelData.name) {
                        if (moved) {
                          root.finishDrag(tile.modelData.name)
                        } else {
                          root.draggingName = ""
                          root.dragViewport = null
                          root.snapGuides = []
                        }
                      }
                    }
                  }
                }
              }
            }

            // Disabled displays strip (so user can select & re-enable them)
            Flow {
              visible: root.disabledDraftDisplays.length > 0
              width: parent.width
              spacing: Style.spacing.xs

              Repeater {
                model: root.disabledDraftDisplays

                Button {
                  required property var modelData
                  text: modelData.name + " (Off)"
                  fontSize: Style.font.caption
                  foreground: root.bar.foreground
                  fontFamily: root.bar.fontFamily
                  bordered: true
                  selected: modelData.name === root.selectedMonitorName
                  opacity: 0.72
                  height: root.controlHeight
                  horizontalPadding: Style.spacing.sm
                  verticalPadding: 0
                  onClicked: root.selectedMonitorName = modelData.name
                }
              }
            }

            // Apply / Reset bar (appears when dragging or when changes are pending)
            Item {
              visible: root.hasPendingChanges || root.draggingName !== "" || root.applyError !== ""
              width: parent.width
              implicitHeight: root.controlHeight

              Text {
                id: applyStatusText
                textFormat: Text.PlainText
                text: root.applyError !== ""
                  ? root.applyError
                  : (root.draggingName !== ""
                    ? (root.draggingName + " · " + Math.round(root.dragLiveX) + ", " + Math.round(root.dragLiveY))
                    : (root.selectedDisplay
                      ? (root.selectedDisplay.name + " · " + root.selectedDisplay.x + ", " + root.selectedDisplay.y)
                      : ""))
                color: root.applyError !== "" ? Commons.Color.urgent : Qt.darker(root.bar.foreground, 1.4)
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
                anchors.left: parent.left
                anchors.right: applyButtonsRow.left
                anchors.rightMargin: Style.space(8)
                anchors.verticalCenter: parent.verticalCenter
              }

              Row {
                id: applyButtonsRow
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.spacing.xs

                Button {
                  text: "Reset"
                  fontSize: Style.font.caption
                  foreground: root.bar.foreground
                  fontFamily: root.bar.fontFamily
                  bordered: true
                  height: root.controlHeight
                  horizontalPadding: Style.spacing.md
                  verticalPadding: 0
                  enabled: !root.applyingLayout && root.hasPendingChanges
                  onClicked: root.resetDraft()
                }

                Button {
                  text: root.applyingLayout ? "Applying..." : "Apply"
                  fontSize: Style.font.caption
                  foreground: root.bar.foreground
                  accent: Commons.Color.accent
                  fontFamily: root.bar.fontFamily
                  bordered: true
                  selected: true
                  height: root.controlHeight
                  horizontalPadding: Style.spacing.md
                  verticalPadding: 0
                  enabled: !root.applyingLayout && root.hasPendingChanges
                  onClicked: root.applyLayout()
                }
              }
            }
          }

          // ---------- Selected Display Settings ----------
          PanelSeparator {
            visible: root.selectedDisplay !== null
            foreground: root.bar.foreground
          }

          Column {
            visible: root.selectedDisplay !== null
            width: parent.width
            spacing: Style.space(8)

            // Selected display header + Main / Enable actions
            Item {
              width: parent.width
              implicitHeight: Math.max(selectedHeader.implicitHeight, root.controlHeight)

              PanelSectionHeader {
                id: selectedHeader
                text: {
                  var d = root.selectedDisplay
                  if (!d) return "DISPLAY"
                  return d.model !== "" ? (d.name + " · " + d.model) : d.name
                }
                foreground: root.bar.foreground
                fontFamily: root.bar.fontFamily
                anchors.left: parent.left
                anchors.right: selectedActions.left
                anchors.rightMargin: Style.space(8)
                anchors.verticalCenter: parent.verticalCenter
              }

              Row {
                id: selectedActions
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.spacing.xs

                Button {
                  visible: root.draftDisplays.length > 1 && root.selectedDisplay !== null && root.selectedDisplay.enabled
                  readonly property bool isPrimary: root.selectedDisplay !== null && root.selectedDisplay.primary
                  iconText: isPrimary ? "★" : ""
                  iconSize: Style.font.caption
                  text: isPrimary ? "Main" : "Set main"
                  fontSize: Style.font.caption
                  foreground: root.bar.foreground
                  accent: Commons.Color.accent
                  fontFamily: root.bar.fontFamily
                  bordered: true
                  selected: isPrimary
                  height: root.controlHeight
                  horizontalPadding: Style.spacing.sm
                  verticalPadding: 0
                  tooltipText: "Anchor coordinates at (0, 0) and set XWayland primary display"
                  onClicked: root.setSelectedPrimary()
                }

                Button {
                  visible: root.draftDisplays.length > 1 && root.selectedDisplay !== null
                  text: root.selectedDisplay && root.selectedDisplay.enabled ? "On" : "Off"
                  fontSize: Style.font.caption
                  foreground: root.bar.foreground
                  accent: Commons.Color.accent
                  fontFamily: root.bar.fontFamily
                  bordered: true
                  active: root.selectedDisplay !== null && root.selectedDisplay.enabled
                  enabled: root.selectedDisplay !== null && (!root.selectedDisplay.enabled || root.draftEnabledCount > 1)
                  height: root.controlHeight
                  horizontalPadding: Style.spacing.sm
                  verticalPadding: 0
                  onClicked: root.toggleSelectedEnabled()
                }
              }
            }

            // Orientation
            Row {
              visible: root.selectedDisplay !== null && root.selectedDisplay.enabled
              width: parent.width
              spacing: Style.space(8)

              Text {
                textFormat: Text.PlainText
                text: "Orientation"
                color: Qt.darker(root.bar.foreground, 1.35)
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                width: root.formLabelWidth
                anchors.verticalCenter: parent.verticalCenter
              }

              Grid {
                id: orientationGrid
                width: parent.width - root.formLabelWidth - Style.space(8)
                columns: root.orientationOptions.length
                spacing: Style.spacing.xs

                readonly property real cellWidth: (width - spacing * (columns - 1)) / columns

                Repeater {
                  model: root.orientationOptions

                  Button {
                    required property var modelData
                    width: orientationGrid.cellWidth
                    height: root.controlHeight
                    text: modelData.label
                    tooltipText: modelData.tooltip
                    fontSize: Style.font.caption
                    foreground: root.bar.foreground
                    accent: Commons.Color.accent
                    fontFamily: root.bar.fontFamily
                    bordered: true
                    selected: root.selectedDisplay !== null && String(root.selectedDisplay.transform) === modelData.value
                    horizontalPadding: Style.spacing.xs
                    verticalPadding: 0
                    onClicked: root.setSelectedOrientation(modelData.value)
                  }
                }
              }
            }

            // Resolution
            Row {
              visible: root.selectedDisplay !== null && root.selectedDisplay.enabled
                && root.selectedResolutionOptions.length > 0
              width: parent.width
              spacing: Style.space(8)

              Text {
                textFormat: Text.PlainText
                text: "Resolution"
                color: Qt.darker(root.bar.foreground, 1.35)
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                width: root.formLabelWidth
                anchors.verticalCenter: parent.verticalCenter
              }

              Dropdown {
                id: resolutionDropdown
                showLabel: false
                rowHeight: root.controlHeight
                width: parent.width - root.formLabelWidth - Style.space(8)
                options: root.selectedResolutionOptions
                value: root.selectedDisplay ? root.selectedDisplay.resolution : ""
                foreground: root.bar.foreground
                fontFamily: root.bar.fontFamily
                onChanged: function(v) { root.setSelectedResolution(v) }
              }
            }

            // Refresh Rate (Hz)
            Row {
              visible: root.selectedDisplay !== null && root.selectedDisplay.enabled
                && root.selectedRefreshOptions.length > 0
              width: parent.width
              spacing: Style.space(8)

              Text {
                textFormat: Text.PlainText
                text: "Refresh rate"
                color: Qt.darker(root.bar.foreground, 1.35)
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                width: root.formLabelWidth
                anchors.verticalCenter: parent.verticalCenter
              }

              Dropdown {
                id: refreshDropdown
                showLabel: false
                rowHeight: root.controlHeight
                width: parent.width - root.formLabelWidth - Style.space(8)
                options: root.selectedRefreshOptions
                value: root.selectedDisplay ? root.selectedDisplay.refreshValue : ""
                foreground: root.bar.foreground
                fontFamily: root.bar.fontFamily
                onChanged: function(v) { root.setSelectedRefresh(v) }
              }
            }

            // Scale (targets selected display)
            Row {
              visible: root.selectedDisplay !== null && root.selectedDisplay.enabled
              width: parent.width
              spacing: Style.space(8)

              Text {
                textFormat: Text.PlainText
                text: "Scale"
                color: Qt.darker(root.bar.foreground, 1.35)
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                width: root.formLabelWidth
                anchors.verticalCenter: parent.verticalCenter
              }

              Grid {
                id: scaleRow
                width: parent.width - root.formLabelWidth - Style.space(8)
                columns: root.scaleValues.length
                spacing: Style.spacing.xs

                readonly property real cellWidth: root.scaleValues.length > 0
                  ? (width - spacing * (columns - 1)) / columns
                  : 0

                Repeater {
                  model: root.scaleValues

                  ScalePill {
                    required property string modelData
                    required property int index

                    scaleValue: modelData
                    scaleIndex: index
                    width: scaleRow.cellWidth
                  }
                }
              }
            }

            // Per-monitor Brightness override (overrides master brightness)
            Column {
              visible: root.selectedHasBrightness && root.brightnessCapableCount > 1
              width: parent.width
              spacing: Style.space(6)

              Row {
                width: parent.width
                spacing: Style.space(8)

                Text {
                  textFormat: Text.PlainText
                  text: "Brightness"
                  color: Qt.darker(root.bar.foreground, 1.35)
                  font.family: root.bar.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  width: root.formLabelWidth
                  anchors.verticalCenter: parent.verticalCenter
                }

                Item {
                  width: parent.width - root.formLabelWidth - Style.space(8)
                  height: root.controlHeight

                  Text {
                    textFormat: Text.PlainText
                    text: root.selectedBrightnessOverridden
                      ? ("Custom · " + Commons.I18n.formatNumber(Math.round(selectedBrightnessSlider.dragging ? selectedBrightnessSlider.liveValue : root.selectedBrightnessPercent)) + "%")
                      : "Follows all displays"
                    color: root.selectedBrightnessOverridden ? root.bar.foreground : Qt.darker(root.bar.foreground, 1.45)
                    font.family: root.bar.fontFamily
                    font.pixelSize: Style.font.caption
                    font.bold: root.selectedBrightnessOverridden
                    elide: Text.ElideRight
                    anchors.left: parent.left
                    anchors.right: customBrightnessSwitch.left
                    anchors.rightMargin: Style.space(8)
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  ToggleSwitch {
                    id: customBrightnessSwitch
                    checked: root.selectedBrightnessOverridden
                    foreground: root.bar.foreground
                    accent: Commons.Color.accent
                    trackHeight: Style.space(18)
                    cursorPad: Style.space(4)
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    onToggled: root.toggleSelectedBrightnessOverride()
                  }
                }
              }

              PanelSlider {
                id: selectedBrightnessSlider
                visible: root.selectedBrightnessOverridden
                bar: root.bar
                width: parent.width
                minimum: 1
                maximum: 100
                step: 1
                value: root.selectedBrightnessPercent
                integer: true
                onMoved: function(v) { root.previewSelectedBrightness(v) }
                onReleased: function(v) {
                  selectedBrightnessDebounce.stop()
                  root.setSelectedBrightness(v)
                }
              }
            }
          }

          // ---------- All Displays (Master Brightness & Text Size) ----------
          PanelSeparator {
            foreground: root.bar.foreground
          }

          Column {
            width: parent.width
            spacing: Style.space(10)

            PanelSectionHeader {
              id: allDisplaysHeader
              text: "ALL DISPLAYS"
              foreground: root.bar.foreground
              fontFamily: root.bar.fontFamily
            }

            // Master Brightness
            Column {
              visible: root.brightnessAvailable
              width: parent.width
              spacing: Style.space(6)

              Item {
                width: parent.width
                implicitHeight: Math.max(brightnessLabel.implicitHeight, brightnessPercentText.implicitHeight)

                Text {
                  id: brightnessLabel
                  textFormat: Text.PlainText
                  text: Commons.I18n.t("monitor.brightness")
                  color: Qt.darker(root.bar.foreground, 1.35)
                  font.family: root.bar.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                  id: brightnessPercentText
                  textFormat: Text.PlainText
                  text: {
                    var pct = Commons.I18n.formatNumber(Math.round(brightnessSlider.dragging ? brightnessSlider.liveValue : root.brightnessPercent)) + "%"
                    if (root.brightnessOverrideCount > 0 && root.brightnessCapableCount > 1) {
                      if (root.brightnessOverrideCount >= root.brightnessCapableCount) {
                        return "All custom · " + pct
                      }
                      return root.brightnessOverrideCount + " custom · " + pct
                    }
                    return pct
                  }
                  color: Qt.darker(root.bar.foreground, 1.4)
                  font.family: root.bar.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  anchors.right: parent.right
                  anchors.rightMargin: Style.space(6)
                  anchors.verticalCenter: parent.verticalCenter
                }
              }

              PanelSlider {
                id: brightnessSlider
                bar: root.bar
                width: parent.width
                minimum: 1
                maximum: 100
                step: 1
                value: root.brightnessPercent
                integer: true
                onMoved: function(v) { root.previewMasterBrightness(v) }
                onReleased: function(v) {
                  brightnessDebounce.stop()
                  root.setMasterBrightness(v)
                }
              }
            }

            // Text size
            Column {
              width: parent.width
              spacing: Style.space(6)

              Item {
                width: parent.width
                implicitHeight: Math.max(textSizeLabel.implicitHeight, textSizePx.implicitHeight)

                Text {
                  id: textSizeLabel
                  textFormat: Text.PlainText
                  text: Commons.I18n.t("monitor.textSize")
                  color: Qt.darker(root.bar.foreground, 1.35)
                  font.family: root.bar.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                  id: textSizePx
                  textFormat: Text.PlainText
                  text: Commons.I18n.formatNumber(textSizeSlider.dragging
                         ? root.textSizeStops[Math.round(textSizeSlider.liveValue)]
                         : root.displayedTextPx()) + "px"
                  color: Qt.darker(root.bar.foreground, 1.4)
                  font.family: root.bar.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  anchors.right: parent.right
                  anchors.rightMargin: Style.space(6)
                  anchors.verticalCenter: parent.verticalCenter
                }
              }

              PanelSlider {
                id: textSizeSlider
                bar: root.bar
                width: parent.width
                minimum: 0
                maximum: root.textSizeStops.length - 1
                step: 1
                integer: true
                tickCount: root.textSizeStops.length
                value: root.currentTextIndex()
                onReleased: function(v) {
                  var idx = Math.round(v)
                  root.markReflowing()
                  root.textSizePreviewIndex = idx
                  root.setTextSize(root.textSizeStops[idx])
                }
              }
            }
          }

          Item {
            width: parent.width
            height: Style.space(4)
          }
        }
      }
    }
  }

  component ScalePill: Button {
    id: pill
    required property string scaleValue
    required property int scaleIndex

    text: Commons.I18n.formatNumber(root.effectiveScale(scaleValue)) + "x"
    fontSize: Style.font.caption
    foreground: root.bar.foreground
    fontFamily: root.bar.fontFamily
    height: root.controlHeight
    horizontalPadding: Style.spacing.xs
    verticalPadding: 0
    bordered: true

    active: root.activeScaleIndex() === scaleIndex
    onClicked: root.setSelectedScale(scaleValue)
  }
}
