# Overship — Omarchy bar widget

The bar widget for **[Overship](https://github.com/sushantgiri30/overship)**, a fast LAN-only file sharing tool between your laptop and your Android phone (or browser). It shows the live state of the `overshipd` daemon on the bar and lets you send and receive files without opening anything else.

Plugin id: `xebeck.overship` · kind: `bar-widget` · version 0.6.0

![Incoming picture request with its preview in the Overship popup](screenshot.png)

## Install

```bash
omarchy plugin add https://github.com/sushantgiri30/overship-plugin --enable
```

Without `--enable` the command asks whether to enable it and which bar section to use; you can also do it later with `omarchy plugin enable xebeck.overship` and place it with `omarchy bar put xebeck.overship --section right`.

**It needs the `overshipd` daemon on the same laptop** — this repo is only the widget. The daemon, the browser page and the Android app live in **[sushantgiri30/overship](https://github.com/sushantgiri30/overship)**; its installer builds and starts the daemon and puts the widget on the bar in one go.

## What it does

- **Bar** — `󰓡` idle, `󰒊 N` incoming request(s) in the urgent colour, `󰇚 NN%` while receiving; the icon highlights while files are dragged over it.
- **Incoming requests** — click the bar icon to open the popup: each request shows the file name, sender, size, a low-resolution preview for pictures, and **Accept** / **Decline**. Declining transfers nothing. Accepted files are saved into the download folder shown in the popup.
- **Send** — drag files from your file manager onto the bar icon (or click a device under **Send to**) and pick the device; files are offered first and uploaded only after the other device accepts.
- **Last received** — click it to open the folder containing that file; the pencil on **Downloads save to** changes where accepted files are saved.
- **Phone address** — the popup shows the address to open in a phone browser (with **Copy link** and **Web page**), plus **Open folder**.

The widget is idle when nothing is happening: it watches `~/.cache/overship/status.json` and starts no timers or processes.

## Update / remove

```bash
omarchy plugin update xebeck.overship
omarchy plugin remove xebeck.overship
```

If an edited `BarWidget.qml` ever fails to apply to the running bar, run `omarchy restart shell` and check `omarchy plugin validate ~/.config/omarchy/plugins/xebeck.overship`.

## Files

```
manifest.json     plugin manifest (id, version, entry points)
BarWidget.qml     the bar widget and its popup card
i18n/en.json      its strings
screenshot.png    the popup with an incoming picture request
```

## Requirements

- A recent Omarchy with `omarchy plugin …` support and the Nerd Font the bar uses.
- `overshipd` from [sushantgiri30/overship](https://github.com/sushantgiri30/overship) running on the laptop (`curl` and ImageMagick are used by the daemon and widget for sending and previews).

## License

[MIT](LICENSE) © 2026 xebeck
