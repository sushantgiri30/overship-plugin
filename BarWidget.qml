import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Overship — LAN file sharing. Shows what overshipd (Rust daemon, another
// process) is doing: incoming requests, live receive progress, nearby devices.
// State arrives by watching ~/.cache/overship/status.json, so an idle widget
// runs no timers or processes.
BarWidget {
  id: root
  moduleName: "xebeck.overship"

  property var status: null
  property bool popupOpen: false
  property bool copied: false
  property bool dropHover: false

  // Drag-and-drop sending: files dropped on the bar icon wait in dropQueue until a
  // device is picked, then go out one by one as normal offers (same flow as the page).
  property var dropQueue: []
  property var sendQueue: []
  property int sendCount: 0
  property int sendSeq: 0
  property bool sending: false
  property string sendToId: ""
  property string sendToName: ""
  property string sendCurName: ""
  property string sendNote: ""
  property string sendOk: ""
  property var activeSend: null

  // Picking files from the popup itself: click a device -> desktop file chooser -> send.
  property bool picking: false
  property string pickToId: ""
  property string pickToName: ""
  property int pickSeq: 0
  property var activePick: null

  // Download folder: the pencil opens the desktop folder chooser; the chosen
  // folder is saved in the daemon and used for every file accepted from then on.
  property bool pickingFolder: false
  property int folderSeq: 0
  property var activeFolderPick: null
  property int settingsSeq: 0
  property var activeSettings: null

  readonly property var dropFiles: root.dropQueue

  readonly property string home: Quickshell.env("HOME") || ""
  readonly property string statusPath: root.home + "/.cache/overship/status.json"
  readonly property bool online: root.status !== null
  readonly property int port: root.online ? (Number(root.status.port) || 53317) : 53317
  readonly property bool receiving: root.online && root.status.status === "receiving"
    && root.status.transfer !== null && root.status.transfer !== undefined
  readonly property string device: root.online ? String(root.status.device || "") : ""
  readonly property int percent: root.receiving ? (Number(root.status.transfer.percent) || 0) : 0
  readonly property string transferName: root.receiving ? String(root.status.transfer.file || "") : ""
  readonly property string transferFrom: root.receiving ? String(root.status.transfer.from || "") : ""
  readonly property real transferDone: root.receiving ? (Number(root.status.transfer.done) || 0) : 0
  readonly property real transferTotal: root.receiving ? (Number(root.status.transfer.total) || 0) : 0

  readonly property var incoming: root.online && root.status.incoming ? root.status.incoming : []
  readonly property var devices: root.online && root.status.devices ? root.status.devices : []
  // Everyone except this laptop itself is a selectable recipient.
  readonly property var selectableDevices: root.devices.filter(function(d) { return d && d.id !== "self" })

  readonly property string lastFile: root.online && root.status.last_file ? String(root.status.last_file) : ""
  readonly property string lastFrom: root.online && root.status.last_from ? String(root.status.last_from) : ""
  readonly property real lastSize: root.online ? (Number(root.status.last_size) || 0) : 0
  readonly property real lastAt: root.online ? (Number(root.status.last_at) || 0) : 0
  readonly property string lastPath: root.online && root.status.last_path ? String(root.status.last_path) : ""
  readonly property string recvDir: root.online && root.status.recv_dir ? String(root.status.recv_dir) : ""
  readonly property string recvDisplay: root.displayPath(root.recvDir !== "" ? root.recvDir : root.home + "/Downloads/Overship")

  // First valid LAN IPv4 address the daemon reports, as a URL to type on the phone.
  readonly property string address: {
    var list = root.online && root.status.addrs ? root.status.addrs : []
    for (var i = 0; i < list.length; i++) {
      var a = String(list[i] || "")
      if (/^\d{1,3}(\.\d{1,3}){3}$/.test(a)) return "http://" + a + ":" + root.port
    }
    return ""
  }

  readonly property color fg: root.bar ? root.bar.foreground : Commons.Color.foreground
  readonly property color fgDim: Qt.darker(root.fg, 1.5)
  readonly property color fgFaint: Qt.darker(root.fg, 2.0)

  readonly property string tip: root.dropHover && root.online
    ? strings.t("tooltip.drop")
    : !root.online
    ? strings.t("tooltip.offline")
    : root.incoming.length > 0
      ? strings.t("tooltip.incoming").arg(root.incoming[0].from).arg(root.incoming[0].file)
      : root.receiving
        ? strings.t("tooltip.receiving").arg(root.transferName).arg(Commons.I18n.formatNumber(root.percent)).arg(root.transferFrom)
        : root.address !== ""
          ? strings.t("tooltip.idle").arg(root.device).arg(root.address)
          : strings.t("tooltip.noNetwork").arg(root.device)

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  FileView {
    id: statusFile
    path: root.statusPath
    watchChanges: true
    printErrors: false
    onLoaded: root.applyStatus(text())
    onFileChanged: reload()
    onLoadFailed: root.status = null
  }

  Timer {
    id: copiedTimer
    interval: 1600
    onTriggered: root.copied = false
  }

  function applyStatus(raw) {
    try {
      var v = JSON.parse(String(raw || ""))
      if (v && typeof v === "object" && "status" in v) root.status = v
    } catch (e) {
      // A half-written read; the next file change brings a complete snapshot.
    }
  }

  function close() {
    root.popupOpen = false
  }

  // Shorten the home folder to ~ for display.
  function displayPath(p) {
    var s = String(p || "")
    if (root.home !== "" && s.indexOf(root.home + "/") === 0) return "~" + s.substring(root.home.length)
    if (root.home !== "" && s === root.home) return "~"
    return s
  }

  function parentDir(p) {
    var s = String(p || "")
    var i = s.lastIndexOf("/")
    return i > 0 ? s.substring(0, i) : ""
  }

  // Open a folder in the desktop file manager (argv list, no shell).
  function openInFileManager(dir) {
    if (!dir || dir.charAt(0) !== "/") return
    openProcComp.createObject(root, { command: ["xdg-open", dir], running: true })
  }

  // "Open folder" button: the folder accepted files are saved into right now.
  function openFolder() {
    root.openInFileManager(root.recvDir !== "" ? root.recvDir : root.home + "/Downloads/Overship")
  }

  // Clicking the last received file opens the folder it was saved in.
  function openReceived() {
    var dir = root.lastPath !== "" ? root.parentDir(root.lastPath) : ""
    root.openInFileManager(dir !== "" ? dir : (root.recvDir !== "" ? root.recvDir : root.home + "/Downloads/Overship"))
  }

  // Pencil: pick the folder new downloads should go to.
  function editFolder() {
    if (root.pickingFolder || !root.online) return
    root.folderSeq++
    root.pickingFolder = true
    var cmd = ["omarchy", "file", "select", "--directory", "--title", strings.t("panel.folderTitle")]
    root.activeFolderPick = folderPickComp.createObject(root, { seq: root.folderSeq, command: cmd, running: true })
  }

  function onFolderPicked(seq, code, out, err) {
    if (seq !== root.folderSeq) return
    if (root.activeFolderPick) {
      root.activeFolderPick.destroy()
      root.activeFolderPick = null
    }
    if (!root.pickingFolder) return
    root.pickingFolder = false
    // The chooser took focus, which closed the popup — bring it back either way.
    root.popupOpen = true
    if (code === 0) {
      var dir = ""
      var lines = String(out || "").split("\n")
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].length > 1 && lines[i].charAt(0) === "/") {
          dir = lines[i]
          break
        }
      }
      if (dir !== "") root.saveFolder(dir)
    } else if (code === 2) {
      var msg = String(err || "").trim().split("\n")[0]
      root.sendOk = "err"
      root.sendNote = strings.t("panel.folderFailed").arg(msg !== "" ? msg : "folder chooser unavailable")
      sendNoteTimer.restart()
    }
  }

  // Hand the chosen folder to the daemon, which creates it, remembers it and
  // starts saving accepted files there right away.
  function saveFolder(dir) {
    if (!root.online) return
    var payload = JSON.stringify({ recv_dir: String(dir) })
    var cmd = [
      "curl", "-sS", "--max-time", "30",
      "-X", "POST", "-H", "Content-Type: application/json",
      "--data-binary", payload,
      "http://127.0.0.1:" + root.port + "/api/settings"
    ]
    root.settingsSeq++
    root.activeSettings = settingsProcComp.createObject(root, { seq: root.settingsSeq, command: cmd, running: true })
  }

  function onSettingsFinished(seq, code, out, err) {
    if (seq !== root.settingsSeq) return
    if (root.activeSettings) {
      root.activeSettings.destroy()
      root.activeSettings = null
    }
    var r = null
    try { r = JSON.parse(String(out || "")) } catch (e) {}
    if (code === 0 && r && r.ok) {
      root.sendOk = "ok"
      root.sendNote = strings.t("panel.folderSaved").arg(root.displayPath(String(r.recv_dir || "")))
    } else {
      var msg = ""
      if (r && r.error) msg = String(r.error)
      else msg = String(err || "").trim().split("\n")[0]
      if (msg === "") msg = "curl exit " + code
      root.sendOk = "err"
      root.sendNote = strings.t("panel.folderFailed").arg(msg)
    }
    sendNoteTimer.restart()
  }

  function startDaemon() {
    if (root.bar) root.bar.run("systemctl --user start overshipd")
  }

  function copyAddress() {
    // Only ever hand the shell a strictly validated http://<ipv4>:<port> string.
    if (!/^http:\/\/\d{1,3}(\.\d{1,3}){3}:\d{1,5}$/.test(root.address)) return
    if (root.bar) root.bar.run("printf '%s' '" + root.address + "' | wl-copy")
    root.copied = true
    copiedTimer.restart()
  }

  // Open the browser page (all devices, target picker) as a secondary way to send.
  function openPage() {
    if (root.bar) root.bar.run("xdg-open 'http://127.0.0.1:" + root.port + "/'")
    root.popupOpen = false
  }

  // Send files to a device straight from the popup: the desktop file chooser
  // (portal) opens; whatever is picked goes out through the same offer flow.
  function pickFilesTo(id, name) {
    if (root.picking || root.sending || !root.online) return
    if (!/^[A-Za-z0-9:_-]{1,80}$/.test(String(id))) return
    root.pickToId = String(id)
    root.pickToName = String(name || id)
    root.sendOk = ""
    root.sendNote = strings.t("panel.chooseFiles").arg(root.pickToName)
    root.picking = true
    root.pickSeq++
    // argv list, no shell: the device name is only ever a title.
    var cmd = ["omarchy", "file", "select", "--multiple", "--title", strings.t("panel.pickTitle").arg(root.pickToName)]
    root.activePick = pickProcComp.createObject(root, { seq: root.pickSeq, command: cmd, running: true })
  }

  function onPickFinished(seq, code, out, err) {
    if (seq !== root.pickSeq) return
    if (root.activePick) {
      root.activePick.destroy()
      root.activePick = null
    }
    if (!root.picking) return
    root.picking = false
    root.sendNote = ""
    if (code === 0) {
      var files = []
      var lines = String(out || "").split("\n")
      for (var i = 0; i < lines.length; i++) {
        var f = lines[i]
        if (f.length > 1 && f.charAt(0) === "/") files.push(f)
      }
      if (files.length > 0) {
        root.dropQueue = files
        root.sendDroppedTo(root.pickToId, root.pickToName)
        // The chooser window took focus (which closes the popup); bring it back so
        // the send progress and result are visible.
        root.popupOpen = true
      }
    } else if (code === 2) {
      var msg = String(err || "").trim().split("\n")[0]
      root.sendOk = "err"
      root.sendNote = strings.t("panel.pickFailed").arg(msg !== "" ? msg : "file chooser unavailable")
      sendNoteTimer.restart()
    }
    // code 1 = nothing picked: the popup just returns to the device list.
  }

  // Accept/decline an incoming request on this laptop.
  function respond(id, action) {
    if (!/^[a-f0-9]{8,32}$/.test(String(id))) return
    if (action !== "accept" && action !== "decline") return
    if (root.bar) root.bar.run("curl -s -X POST 'http://127.0.0.1:" + root.port + "/api/offers/" + id + "/" + action + "' >/dev/null")
  }

  // ---- Drag-and-drop sending -------------------------------------------------
  function baseName(p) {
    var s = String(p || "")
    var i = s.lastIndexOf("/")
    return i >= 0 ? s.substring(i + 1) : s
  }

  // Local files (file:// URLs) from a Qt drag-and-drop event. Anything else is ignored.
  function filesFromDrop(drop) {
    var out = []
    try {
      if (!drop || !drop.hasUrls) return out
      var urls = drop.urls || []
      for (var i = 0; i < urls.length; i++) {
        var u = String(urls[i])
        if (u.indexOf("file://") !== 0) continue
        var rest = u.substring(7)
        var q = rest.indexOf("?")
        if (q >= 0) rest = rest.substring(0, q)
        var h = rest.indexOf("#")
        if (h >= 0) rest = rest.substring(0, h)
        var p = ""
        try { p = decodeURIComponent(rest) } catch (e) { continue }
        if (p.charAt(0) !== "/" || p.length < 2) continue
        if (out.indexOf(p) === -1) out.push(p)
      }
    } catch (e) {
      return []
    }
    return out
  }

  function onDrop(drop) {
    var files = root.filesFromDrop(drop)
    if (files.length === 0) return
    root.dropQueue = files
    root.sendNote = ""
    root.sendOk = ""
    root.popupOpen = true
  }

  function cancelDrop() {
    if (root.sending) return
    root.dropQueue = []
    root.sendNote = ""
    root.sendOk = ""
  }

  function dropSummary() {
    var names = []
    for (var i = 0; i < root.dropQueue.length && i < 3; i++) names.push(root.baseName(root.dropQueue[i]))
    var s = names.join(", ")
    if (root.dropQueue.length > 3) s += " " + strings.t("panel.dropMore").arg(Commons.I18n.formatNumber(root.dropQueue.length - 3))
    return s
  }

  // Offers one file at a time to the daemon as JSON metadata only (no bytes).
  // The file is named by its local `path`, which the daemon only accepts from this
  // machine: nothing is uploaded or copied until the receiver presses Accept, and a
  // declined offer moves nothing at all. For pictures the daemon makes a tiny preview.
  function sendDroppedTo(id, name) {
    if (root.sending || root.dropQueue.length === 0) return
    if (!/^[A-Za-z0-9:_-]{1,80}$/.test(String(id))) return
    if (!root.online) return
    var q = []
    for (var i = 0; i < root.dropQueue.length; i++) q.push(String(root.dropQueue[i]))
    root.sendQueue = q
    root.sendCount = q.length
    root.sendToId = String(id)
    root.sendToName = String(name || id)
    root.dropQueue = []
    root.sending = true
    root.sendOk = ""
    root.sendNote = strings.t("panel.sending").arg(Commons.I18n.formatNumber(1)).arg(Commons.I18n.formatNumber(q.length)).arg(root.sendToName)
    sendNoteTimer.stop()
    root.startNextSend()
  }

  function startNextSend() {
    if (!root.sending) return
    if (root.sendQueue.length === 0) {
      root.sending = false
      root.sendOk = "ok"
      root.sendNote = strings.t("panel.sentTo").arg(root.sendToName)
      sendNoteTimer.restart()
      return
    }
    if (!root.online) {
      root.sending = false
      root.sendOk = "err"
      root.sendNote = strings.t("panel.sendFailed").arg(root.dropNameFallback()).arg(strings.t("status.offline"))
      return
    }
    var path = String(root.sendQueue[0])
    var name = root.baseName(path)
    root.sendCurName = name
    var idx = root.sendCount - root.sendQueue.length + 1
    root.sendNote = strings.t("panel.sending")
      .arg(Commons.I18n.formatNumber(idx))
      .arg(Commons.I18n.formatNumber(root.sendCount))
      .arg(root.sendToName)
    var body = JSON.stringify({
      to_id: root.sendToId,
      file: name,
      from_id: "self",
      from_name: root.device || "laptop",
      path: path
    })
    // argv is handed straight to curl (no shell), so spaces, quotes and $ in file
    // names are safe. The body is a small JSON offer; the daemon stats the file.
    var cmd = [
      "curl", "-sS", "--fail", "--max-time", "30",
      "-X", "POST",
      "-H", "Content-Type: application/json",
      "-H", "Expect:",
      "--data-binary", body,
      "http://127.0.0.1:" + root.port + "/api/offers"
    ]
    root.sendSeq++
    root.activeSend = sendProcComp.createObject(root, { seq: root.sendSeq, command: cmd, running: true })
  }

  function dropNameFallback() {
    return root.sendCurName !== "" ? root.sendCurName : strings.t("panel.dropFallbackName")
  }

  function onSendFinished(seq, code, out, err) {
    if (seq !== root.sendSeq) return
    if (root.activeSend) {
      root.activeSend.destroy()
      root.activeSend = null
    }
    if (!root.sending) return
    if (code !== 0) {
      var msg = String(err || "").trim().split("\n")[0]
      // --fail keeps the daemon's JSON error ("bad path: …", "that device …") on stdout.
      try {
        var e = JSON.parse(String(out || ""))
        if (e && e.error) msg = String(e.error)
      } catch (ex) {
      }
      if (msg === "") msg = "curl exit " + code
      root.sending = false
      root.sendQueue = []
      root.sendOk = "err"
      root.sendNote = strings.t("panel.sendFailed").arg(root.dropNameFallback()).arg(msg)
      sendNoteTimer.restart()
      return
    }
    try {
      var r = JSON.parse(String(out || ""))
      if (r && r.to_name) root.sendToName = String(r.to_name)
    } catch (e) {
    }
    root.sendQueue = root.sendQueue.slice(1)
    root.startNextSend()
  }

  function humanSize(n) {
    var v = Number(n) || 0
    if (v < 1024) return Commons.I18n.formatNumber(v, 0) + " B"
    if (v < 1048576) return Commons.I18n.formatNumber(v / 1024, 1) + " KB"
    if (v < 1073741824) return Commons.I18n.formatNumber(v / 1048576, 1) + " MB"
    return Commons.I18n.formatNumber(v / 1073741824, 2) + " GB"
  }

  function shortTime(sec) {
    var d = new Date(Number(sec) * 1000)
    return d.toLocaleTimeString(Qt.locale(Commons.I18n.formatLocale), Locale.ShortFormat)
  }

  function deviceGlyph(kind) {
    return kind === "laptop" ? "󰌢" : "󰄜"
  }

  // Clears the "Sent to …" / error note a few seconds after the transfer ends.
  Timer {
    id: sendNoteTimer
    interval: 7000
    onTriggered: {
      if (root.sending) return
      root.sendNote = ""
      root.sendOk = ""
    }
  }

  // One curl per file. The command is an argv list (no shell), output is JSON.
  Component {
    id: sendProcComp

    Process {
      id: sendProc
      property int seq: 0
      property bool streamDone: false
      property bool processExited: false
      property int seenCode: 0
      property string outText: ""
      property string errText: ""

      function maybeFinish() {
        if (!streamDone || !processExited) return
        root.onSendFinished(seq, seenCode, outText, errText)
      }

      stdout: StdioCollector {
        waitForEnd: true
        onStreamFinished: {
          sendProc.outText = String(text || "")
          sendProc.streamDone = true
          sendProc.maybeFinish()
        }
      }

      stderr: StdioCollector {
        waitForEnd: true
        onStreamFinished: sendProc.errText = String(text || "")
      }

      onExited: function(exitCode, exitStatus) {
        sendProc.seenCode = exitCode
        sendProc.processExited = true
        sendProc.maybeFinish()
      }
    }
  }

  // Runs `omarchy file select`; stdout is one absolute path per line.
  Component {
    id: pickProcComp

    Process {
      id: pickProc
      property int seq: 0
      property bool streamDone: false
      property bool processExited: false
      property int seenCode: 0
      property string outText: ""
      property string errText: ""

      function maybeFinish() {
        if (!streamDone || !processExited) return
        root.onPickFinished(seq, seenCode, outText, errText)
      }

      stdout: StdioCollector {
        waitForEnd: true
        onStreamFinished: {
          pickProc.outText = String(text || "")
          pickProc.streamDone = true
          pickProc.maybeFinish()
        }
      }

      stderr: StdioCollector {
        waitForEnd: true
        onStreamFinished: pickProc.errText = String(text || "")
      }

      onExited: function(exitCode, exitStatus) {
        pickProc.seenCode = exitCode
        pickProc.processExited = true
        pickProc.maybeFinish()
      }
    }
  }

  // Runs `omarchy file select --directory`; stdout is the chosen folder.
  Component {
    id: folderPickComp

    Process {
      id: folderPickProc
      property int seq: 0
      property bool streamDone: false
      property bool processExited: false
      property int seenCode: 0
      property string outText: ""
      property string errText: ""

      function maybeFinish() {
        if (!streamDone || !processExited) return
        root.onFolderPicked(seq, seenCode, outText, errText)
      }

      stdout: StdioCollector {
        waitForEnd: true
        onStreamFinished: {
          folderPickProc.outText = String(text || "")
          folderPickProc.streamDone = true
          folderPickProc.maybeFinish()
        }
      }

      stderr: StdioCollector {
        waitForEnd: true
        onStreamFinished: folderPickProc.errText = String(text || "")
      }

      onExited: function(exitCode, exitStatus) {
        folderPickProc.seenCode = exitCode
        folderPickProc.processExited = true
        folderPickProc.maybeFinish()
      }
    }
  }

  // One curl POST to /api/settings with the chosen folder (argv list, JSON body).
  Component {
    id: settingsProcComp

    Process {
      id: settingsProc
      property int seq: 0
      property bool streamDone: false
      property bool processExited: false
      property int seenCode: 0
      property string outText: ""
      property string errText: ""

      function maybeFinish() {
        if (!streamDone || !processExited) return
        root.onSettingsFinished(seq, seenCode, outText, errText)
      }

      stdout: StdioCollector {
        waitForEnd: true
        onStreamFinished: {
          settingsProc.outText = String(text || "")
          settingsProc.streamDone = true
          settingsProc.maybeFinish()
        }
      }

      stderr: StdioCollector {
        waitForEnd: true
        onStreamFinished: settingsProc.errText = String(text || "")
      }

      onExited: function(exitCode, exitStatus) {
        settingsProc.seenCode = exitCode
        settingsProc.processExited = true
        settingsProc.maybeFinish()
      }
    }
  }

  // Fire-and-forget: opens a folder in the file manager and cleans itself up.
  Component {
    id: openProcComp

    Process {
      id: openProc
      onExited: function(exitCode, exitStatus) {
        openProc.destroy()
      }
    }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.incoming.length > 0
      ? "󰒊 " + Commons.I18n.formatNumber(root.incoming.length)
      : root.receiving ? "󰇚 " + Commons.I18n.formatNumber(root.percent) + "%" : "󰓡"
    active: root.incoming.length > 0 || root.receiving || root.dropHover || root.sending
    tooltipText: root.tip
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.openFolder()
      else root.popupOpen = !root.popupOpen
    }
  }

  // Files dragged from a file manager can be dropped straight onto the bar icon.
  DropArea {
    id: barDrop
    anchors.fill: parent
    keys: ["text/uri-list"]
    onEntered: function(drag) {
      root.dropHover = true
    }
    onExited: root.dropHover = false
    onDropped: function(drop) {
      root.dropHover = false
      if (drop && drop.accepted !== undefined) drop.accepted = true
      root.onDrop(drop)
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(340))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(10)

      // ---- Header: glyph, name, live status.
      Row {
        width: parent.width
        spacing: Style.space(10)

        Text {
          textFormat: Text.PlainText
          anchors.verticalCenter: parent.verticalCenter
          width: Style.space(34)
          height: Style.space(34)
          horizontalAlignment: Text.AlignHCenter
          verticalAlignment: Text.AlignVCenter
          text: root.incoming.length > 0 ? "󰒊" : root.receiving ? "󰇚" : "󰓡"
          color: (root.incoming.length > 0 || root.receiving) ? Commons.Color.urgent : root.fg
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Style.font.iconLarge
        }

        Column {
          width: parent.width - Style.space(44)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(1)

          Text {
            textFormat: Text.PlainText
            text: "Overship"
            color: root.fg
            font.family: root.bar ? root.bar.fontFamily : Style.font.family
            font.pixelSize: Style.font.subtitle
            font.bold: true
            width: parent.width
            elide: Text.ElideRight
          }

          Text {
            textFormat: Text.PlainText
            text: !root.online
              ? strings.t("status.offline")
              : root.incoming.length > 0
                ? strings.t("status.requests").arg(Commons.I18n.formatNumber(root.incoming.length))
                : root.sending
                  ? strings.t("status.sending")
                  : root.receiving
                    ? strings.t("status.receiving")
                    : root.device !== "" ? strings.t("status.ready").arg(root.device) : strings.t("status.readyNoName")
            color: root.receiving || root.incoming.length > 0 ? root.fg : root.fgDim
            font.family: root.bar ? root.bar.fontFamily : Style.font.family
            font.pixelSize: Style.font.bodySmall
            width: parent.width
            elide: Text.ElideRight
          }
        }
      }

      // ---- Files dropped on the bar icon: choose who gets them.
      Column {
        visible: root.dropQueue.length > 0 || root.sending || root.sendNote !== ""
        width: parent.width
        spacing: Style.space(6)

        Text {
          textFormat: Text.PlainText
          visible: root.picking && root.dropQueue.length === 0 && !root.sending
          text: root.sendNote
          color: root.fg
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Style.font.bodySmall
          width: parent.width
          wrapMode: Text.Wrap
        }

        Text {
          textFormat: Text.PlainText
          visible: root.dropQueue.length > 0
          text: strings.t("panel.dropTitle").arg(Commons.I18n.formatNumber(root.dropQueue.length))
          color: root.fg
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Style.font.bodySmall
          font.bold: true
          width: parent.width
          wrapMode: Text.Wrap
        }

        Text {
          textFormat: Text.PlainText
          visible: root.dropQueue.length > 0
          text: root.dropSummary()
          color: root.fgDim
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Style.font.caption
          width: parent.width
          elide: Text.ElideRight
        }

        Text {
          textFormat: Text.PlainText
          visible: root.dropQueue.length > 0
          text: strings.t("panel.dropPick")
          color: root.fgFaint
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Style.font.caption
        }

        Column {
          visible: root.dropQueue.length > 0
          width: parent.width
          spacing: Style.space(2)

          Repeater {
            model: root.dropQueue.length > 0 ? root.selectableDevices : []

            BorderSurface {
              id: dropDevRow
              required property var modelData
              width: parent.width
              height: Style.space(42)
              radius: Style.spacing.labelGap
              color: dropDevMouse.containsMouse ? Style.selectedFillFor(root.fg, Commons.Color.accent) : "transparent"
              borderSpec: Border.none()

              Row {
                anchors.fill: parent
                anchors.leftMargin: Style.space(8)
                anchors.rightMargin: Style.space(8)
                spacing: Style.space(8)

                Text {
                  textFormat: Text.PlainText
                  text: root.deviceGlyph(String(dropDevRow.modelData.kind || ""))
                  color: root.fg
                  font.family: root.bar ? root.bar.fontFamily : Style.font.family
                  font.pixelSize: Style.font.body
                  width: Style.space(20)
                  horizontalAlignment: Text.AlignHCenter
                  anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                  textFormat: Text.PlainText
                  text: String(dropDevRow.modelData.name || "")
                  color: root.fg
                  font.family: root.bar ? root.bar.fontFamily : Style.font.family
                  font.pixelSize: Style.font.bodySmall
                  font.bold: true
                  elide: Text.ElideRight
                  width: parent.width - Style.space(28)
                  anchors.verticalCenter: parent.verticalCenter
                }
              }

              MouseArea {
                id: dropDevMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.sendDroppedTo(dropDevRow.modelData.id, dropDevRow.modelData.name)
              }
            }
          }
        }

        Text {
          textFormat: Text.PlainText
          visible: root.dropQueue.length > 0 && root.selectableDevices.length === 0
          text: strings.t("panel.dropNoDevices")
            + (root.address !== "" ? " " + root.address : "")
          color: root.fgDim
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Style.font.bodySmall
          width: parent.width
          wrapMode: Text.Wrap
        }

        Button {
          visible: root.dropQueue.length > 0
          text: strings.t("panel.cancel")
          iconText: "󰅖"
          foreground: root.fg
          horizontalPadding: Style.spacing.controlPaddingX
          verticalPadding: Style.spacing.controlPaddingY
          onClicked: root.cancelDrop()
        }

        Text {
          textFormat: Text.PlainText
          visible: root.sendNote !== "" && !(root.picking && root.dropQueue.length === 0 && !root.sending)
          text: root.sendNote
          color: root.sendOk === "err" ? Commons.Color.urgent : root.fg
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Style.font.bodySmall
          font.bold: root.sending || root.sendOk === "ok"
          width: parent.width
          wrapMode: Text.Wrap
        }
      }

      // ---- Incoming requests: accept or decline.
      Column {
        visible: root.incoming.length > 0
        width: parent.width
        spacing: Style.space(6)

        Text {
          textFormat: Text.PlainText
          text: strings.t("panel.requests")
          color: root.fgFaint
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Style.font.caption
        }

        Repeater {
          model: root.incoming

          Column {
            id: reqCard
            required property var modelData
            width: parent.width
            spacing: Style.space(6)

            // Small preview of a picture waiting for Accept — only a tiny JPEG, not the file.
            Image {
              id: reqPreview
              readonly property bool has: reqCard.modelData.preview !== undefined && reqCard.modelData.preview !== null && String(reqCard.modelData.preview) !== ""
              visible: has
              source: has ? String(reqCard.modelData.preview) : ""
              sourceSize.width: Style.space(360)
              sourceSize.height: Style.space(240)
              asynchronous: true
              cache: false
              width: parent.width
              height: has ? Style.space(140) : 0
              fillMode: Image.PreserveAspectFit
              horizontalAlignment: Image.AlignLeft
              verticalAlignment: Image.AlignVCenter
              smooth: true
              mipmap: true
            }

            Text {
              textFormat: Text.PlainText
              text: reqCard.modelData.file
              color: root.fg
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.bodySmall
              font.bold: true
              width: parent.width
              elide: Text.ElideRight
            }

            Text {
              textFormat: Text.PlainText
              text: strings.t("panel.offerFrom").arg(String(reqCard.modelData.from || "?")).arg(root.humanSize(reqCard.modelData.size))
              color: root.fgDim
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.caption
              width: parent.width
              elide: Text.ElideRight
            }

            Row {
              spacing: Style.space(6)

              Button {
                text: strings.t("panel.accept")
                iconText: "󰗠"
                foreground: root.fg
                bordered: true
                horizontalPadding: Style.spacing.controlPaddingX
                verticalPadding: Style.spacing.controlPaddingY
                onClicked: root.respond(reqCard.modelData.id, "accept")
              }

              Button {
                text: strings.t("panel.decline")
                iconText: "󰅖"
                foreground: root.fg
                horizontalPadding: Style.spacing.controlPaddingX
                verticalPadding: Style.spacing.controlPaddingY
                onClicked: root.respond(reqCard.modelData.id, "decline")
              }
            }
          }
        }
      }

      // ---- Live transfer: file, progress bar, bytes + sender.
      Column {
        visible: root.receiving
        width: parent.width
        spacing: Style.space(6)

        Row {
          width: parent.width
          spacing: Style.space(8)

          Text {
            textFormat: Text.PlainText
            text: root.transferName
            color: root.fg
            font.family: root.bar ? root.bar.fontFamily : Style.font.family
            font.pixelSize: Style.font.bodySmall
            font.bold: true
            elide: Text.ElideRight
            width: parent.width - pctLabel.implicitWidth - parent.spacing
          }

          Text {
            id: pctLabel
            textFormat: Text.PlainText
            text: Commons.I18n.formatNumber(root.percent) + "%"
            color: root.fg
            font.family: root.bar ? root.bar.fontFamily : Style.font.family
            font.pixelSize: Style.font.bodySmall
          }
        }

        Item {
          width: parent.width
          height: Style.space(6)

          Rectangle {
            anchors.fill: parent
            radius: height / 2
            color: root.fg
            opacity: 0.18
          }

          Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: root.percent > 0
              ? Math.max(parent.height, parent.width * Math.min(root.percent, 100) / 100)
              : 0
            radius: height / 2
            color: root.fg

            Behavior on width {
              enabled: !Style.reduceMotion
              NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
            }
          }
        }

        Text {
          textFormat: Text.PlainText
          text: strings.t("panel.transferDetail")
            .arg(root.humanSize(root.transferDone))
            .arg(root.humanSize(root.transferTotal))
            .arg(root.transferFrom)
          color: root.fgDim
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Style.font.caption
          elide: Text.ElideRight
          width: parent.width
        }
      }

      // ---- Last received file: click opens the folder it was saved in.
      BorderSurface {
        id: lastCard
        visible: root.online && !root.receiving && root.lastFile !== ""
        width: parent.width
        height: lastCol.implicitHeight + Style.space(12)
        radius: Style.spacing.labelGap
        color: lastMouse.containsMouse ? Style.selectedFillFor(root.fg, Commons.Color.accent) : "transparent"
        borderSpec: Border.none()

        Column {
          id: lastCol
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.leftMargin: Style.space(8)
          anchors.rightMargin: Style.space(8)
          anchors.topMargin: Style.space(6)
          spacing: Style.space(2)

          Row {
            width: parent.width
            spacing: Style.space(6)

            Text {
              textFormat: Text.PlainText
              text: strings.t("panel.lastReceived")
              color: root.fgFaint
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.caption
              elide: Text.ElideRight
              width: parent.width - openGlyph.implicitWidth - parent.spacing
            }

            Text {
              id: openGlyph
              textFormat: Text.PlainText
              text: "󰝰"
              color: lastMouse.containsMouse ? root.fg : root.fgFaint
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.caption
            }
          }

          Text {
            textFormat: Text.PlainText
            text: root.lastFile
            color: root.fg
            font.family: root.bar ? root.bar.fontFamily : Style.font.family
            font.pixelSize: Style.font.bodySmall
            font.bold: true
            elide: Text.ElideRight
            width: parent.width
          }

          Text {
            textFormat: Text.PlainText
            text: strings.t("panel.lastDetail")
              .arg(root.lastFrom !== "" ? root.lastFrom : strings.t("panel.unknownSender"))
              .arg(root.humanSize(root.lastSize))
              .arg(root.lastAt > 0 ? root.shortTime(root.lastAt) : "—")
            color: root.fgDim
            font.family: root.bar ? root.bar.fontFamily : Style.font.family
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
            width: parent.width
          }
        }

        MouseArea {
          id: lastMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: root.openReceived()
        }
      }

      // ---- Download folder: where accepted files go. Pencil -> folder chooser.
      BorderSurface {
        id: folderCard
        visible: root.online
        width: parent.width
        height: folderCol.implicitHeight + Style.space(12)
        radius: Style.spacing.labelGap
        color: folderMouse.containsMouse ? Style.selectedFillFor(root.fg, Commons.Color.accent) : "transparent"
        borderSpec: Border.none()

        Column {
          id: folderCol
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.leftMargin: Style.space(8)
          anchors.rightMargin: Style.space(8)
          anchors.topMargin: Style.space(6)
          spacing: Style.space(2)

          Text {
            textFormat: Text.PlainText
            text: strings.t("panel.savesTo")
            color: root.fgFaint
            font.family: root.bar ? root.bar.fontFamily : Style.font.family
            font.pixelSize: Style.font.caption
            width: parent.width
          }

          Row {
            width: parent.width
            spacing: Style.space(6)

            Text {
              textFormat: Text.PlainText
              text: root.recvDisplay
              color: root.fg
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.bodySmall
              elide: Text.ElideMiddle
              width: parent.width - editGlyph.width - parent.spacing
            }

            Text {
              id: editGlyph
              textFormat: Text.PlainText
              text: "󰏫"
              color: folderMouse.containsMouse ? root.fg : root.fgDim
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.body
              width: Style.space(24)
              height: Style.space(22)
              horizontalAlignment: Text.AlignHCenter
              verticalAlignment: Text.AlignVCenter
            }
          }
        }

        MouseArea {
          id: folderMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: root.editFolder()
        }
      }

      // ---- Device picker: tap a person to send them a file.
      Column {
        visible: root.online && root.selectableDevices.length > 0
          && root.dropQueue.length === 0 && !root.sending && !root.picking && root.sendNote === ""
        width: parent.width
        spacing: Style.space(2)

        Text {
          textFormat: Text.PlainText
          text: strings.t("panel.nearby")
          color: root.fgFaint
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Style.font.caption
        }

        Repeater {
          model: root.selectableDevices

          BorderSurface {
            id: devRow
            required property var modelData
            width: parent.width
            height: Style.space(42)
            radius: Style.spacing.labelGap
            color: devMouse.containsMouse ? Style.selectedFillFor(root.fg, Commons.Color.accent) : "transparent"
            borderSpec: Border.none()

            Row {
              anchors.fill: parent
              anchors.leftMargin: Style.space(8)
              anchors.rightMargin: Style.space(8)
              spacing: Style.space(8)

              Text {
                textFormat: Text.PlainText
                text: root.deviceGlyph(String(devRow.modelData.kind || ""))
                color: root.fg
                font.family: root.bar ? root.bar.fontFamily : Style.font.family
                font.pixelSize: Style.font.body
                width: Style.space(20)
                horizontalAlignment: Text.AlignHCenter
                anchors.verticalCenter: parent.verticalCenter
              }

              Column {
                width: parent.width - Style.space(28)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(1)

                Text {
                  textFormat: Text.PlainText
                  text: String(devRow.modelData.name || "")
                  color: root.fg
                  font.family: root.bar ? root.bar.fontFamily : Style.font.family
                  font.pixelSize: Style.font.bodySmall
                  font.bold: true
                  elide: Text.ElideRight
                  width: parent.width
                }

                Text {
                  textFormat: Text.PlainText
                  text: strings.t("panel.sendHint")
                  color: root.fgDim
                  font.family: root.bar ? root.bar.fontFamily : Style.font.family
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                  width: parent.width
                }
              }
            }

            MouseArea {
              id: devMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.pickFilesTo(devRow.modelData.id, devRow.modelData.name)
            }
          }
        }
      }

      // ---- Phone address (when nobody else has joined yet).
      Column {
        visible: root.online && root.selectableDevices.length === 0 && root.address !== ""
          && root.dropQueue.length === 0 && !root.sending && !root.picking && root.sendNote === ""
        width: parent.width
        spacing: Style.space(3)

        Text {
          textFormat: Text.PlainText
          text: strings.t("panel.noDevices")
          color: root.fgDim
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Style.font.bodySmall
          width: parent.width
          wrapMode: Text.Wrap
        }

        Text {
          textFormat: Text.PlainText
          text: strings.t("panel.phoneHint")
          color: root.fgFaint
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Style.font.caption
          width: parent.width
          wrapMode: Text.Wrap
        }

        Text {
          textFormat: Text.PlainText
          text: root.address
          color: root.fg
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Style.font.bodySmall
          font.bold: true
          width: parent.width
          elide: Text.ElideRight
        }
      }

      // ---- Actions.
      Row {
        width: parent.width
        spacing: Style.space(6)

        Button {
          visible: !root.online
          text: strings.t("panel.start")
          iconText: "󰐊"
          foreground: root.fg
          horizontalPadding: Style.spacing.controlPaddingX
          verticalPadding: Style.spacing.controlPaddingY
          onClicked: root.startDaemon()
        }

        Button {
          visible: root.online
          text: root.copied ? strings.t("panel.copied") : strings.t("panel.copyLink")
          iconText: root.copied ? "󰗠" : "󰆏"
          foreground: root.fg
          enabled: root.address !== ""
          opacity: enabled ? 1 : 0.45
          horizontalPadding: Style.spacing.controlPaddingX
          verticalPadding: Style.spacing.controlPaddingY
          onClicked: root.copyAddress()
        }

        Button {
          visible: root.online
          text: strings.t("panel.openFolder")
          iconText: "󰝰"
          foreground: root.fg
          horizontalPadding: Style.spacing.controlPaddingX
          verticalPadding: Style.spacing.controlPaddingY
          onClicked: root.openFolder()
        }

        Button {
          visible: root.online
          text: strings.t("panel.openPage")
          iconText: "󰖟"
          foreground: root.fg
          horizontalPadding: Style.spacing.controlPaddingX
          verticalPadding: Style.spacing.controlPaddingY
          onClicked: root.openPage()
        }
      }

      // ---- Footer note.
      Text {
        visible: root.online
        textFormat: Text.PlainText
        text: strings.t("panel.footer")
        color: root.fgFaint
        font.family: root.bar ? root.bar.fontFamily : Style.font.family
        font.pixelSize: Style.font.caption
        width: parent.width
        wrapMode: Text.Wrap
      }
    }
  }
}
