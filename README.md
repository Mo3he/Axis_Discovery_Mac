# Axis Discovery for Mac

<img src="Resources/AppIcon.png" alt="icon" width="128">

A native macOS app that finds Axis cameras, speakers, intercoms, encoders, switches and other Axis devices on your local network. It shows them in one sortable, searchable table.



## Features

- **Four discovery methods, merged per IP**
  - Bonjour/DNS-SD (`_axis-video`, `_vapix-http`, `_vapix-https`)
  - SSDP/UPnP device descriptions
  - ONVIF WS-Discovery (also finds AXIS Camera Station servers)
  - Anonymous VAPIX `basicdeviceinfo.cgi` for model, product type, serial and firmware; devices with old firmware, which lack it, are asked through `param.cgi`, which usually needs a login
- **Clickable IPs**: click an IP, or double-click a row, to open the device in your browser.
- **Choice of browser**: web pages open in the default browser of macOS, or in another installed browser chosen in Settings (`⌘,`). If that browser is removed, the default browser is used.
- **Context menu**: Open in Browser / HTTPS, Open Live Stream (RTSP), SSH as root, and Copy IP / Serial / MAC / Row. Works on multiple selected rows too. For a live stream, the player asks for the login itself, unless you turn on *Pass the login to the video player* (see below). `⌘C` copies the selected rows as tab-separated text.
- **Columns**: Name, IP, Login, Model, Type, Serial, MAC, Firmware, Found via. Right-click a column header to show or hide columns. Order, widths and hidden columns are remembered.
- **Export**: the Export button in the toolbar, or *File → Export to Spreadsheet…*, saves the list as shown (with the search and the Axis-only filter) as a CSV file for Numbers and Excel. It holds no logins or login state. Columns are separated the way Excel for Mac expects: by `;` if your Mac's language uses a decimal comma, otherwise by `,`. A value that a spreadsheet would run as a formula gets a `'` in front. A spreadsheet may show some values as numbers or dates; to prevent that, import the file and set those columns to text.
- **Auto-refresh**: off, 15 s, 30 s, 1 min or 5 min. Devices stay listed during a rescan and are removed after they miss two scans in a row. Details such as firmware are read again every 5 minutes.
- **Appearance**: System, Light or Dark, from the toolbar or Settings (`⌘,`).
- **Axis-only filter**: hides other UPnP/ONVIF devices on the network (on by default).
- **Logins**: some devices, such as T85xx switches and W800 systems, only reveal their firmware after login. They show a 🔒 in the Login column. Click the **Logins** (🔑) toolbar button, or the lock, to add as many logins as you like. The app tries them in order on each Axis device until one works, and remembers which login fits which device: an open lock in the Login column means it has one, a closed lock means it doesn't. A login that a device refused is not sent to it again until you press Refresh (`⌘R`). Drag the list to reorder it. You can also right-click a device → *Set Login…* for a per-device override, which is always tried first. Logins are stored in the macOS Keychain and used only for read-only device-info requests, and only when the device asks for a login (the one exception is the live stream setting below, off by default). Shared logins are only sent with Digest auth. A login you set for one device may also be sent with Basic over HTTPS, and after it has worked that way only to the same certificate; save the login again after the certificate changes. A device that does not identify as Axis (the word in its maker, name or model, which the app cannot verify) only gets a login you set for it.
- **Login for the live stream (not secure, off by default)**: with *Pass the login to the video player* in Settings (`⌘,`), *Open Live Stream* puts the login you set for the device, or the shared login that works on it, into the address given to the player. The password is then visible to the player and its history, and the player may send it over the network unencrypted.
- Search across name, IP, model, serial, MAC and firmware. `⌘R` rescans.
- **Update check**: once a day the app asks GitHub (`api.github.com`) whether there is a newer release, and shows a notice with a link to it. Nothing is downloaded or installed. GitHub sees your IP address, as with any website visit. Switch it off with *Check for updates automatically* in Settings (`⌘,`), or check by hand with *Check for Updates…* in the app menu.

Without a login, no credentials are sent. No device settings are ever changed, and nothing about your devices or logins is sent to the internet.

## Requirements

- macOS 14 Sonoma or later (Apple silicon or Intel)
- Xcode 15+ / Swift 5.10+ to build

## Install

1. Download `AxisDiscovery-<version>.dmg` from [Releases](https://github.com/Mo3he/Axis_Discovery_Mac/releases), open it and drag **Axis Discovery** into Applications.
2. Allow **Local Network** access when prompted.

## Build

```sh
./build.sh              # → build/Axis Discovery.app + build/AxisDiscovery-<ver>.dmg
open 'build/Axis Discovery.app'
```

The build is ad-hoc signed by default. To sign and notarize for distribution:

```sh
# one-time: store notarization credentials (app-specific password from appleid.apple.com)
xcrun notarytool store-credentials notary --apple-id you@example.com --team-id TEAMID

SIGN_IDENTITY='Developer ID Application: Your Name (TEAMID)' NOTARY_PROFILE=notary ./build.sh
```

Run the tests with `swift test`. To regenerate the icon after editing `scripts/make-icon.swift`, run `swift scripts/make-icon.swift`.

> Run the bundled `.app` rather than `swift run`. macOS needs the bundle's `Info.plist`
> (`NSLocalNetworkUsageDescription`, `NSBonjourServices`) to grant Local Network access.

## Troubleshooting

- **Nothing found**: open System Settings → Privacy & Security → Local Network and make sure *Axis Discovery* is enabled.
- Guest Wi-Fi, client isolation, VLANs, VPNs and firewalls can block multicast discovery, even when a device's web page is reachable.
- Missing serial or model means the device doesn't publish that information. A 🔒 in the Login column means there is no login for the device yet; a red lock means none of the saved logins worked. Many devices show their details without a login, but need one for other things, such as the live stream. If a lock stays although the login is right, right-click the device and choose *Set Login…*. Each wrong login counts as one or two failed attempts on the device, so keep the list short if brute-force protection is enabled.
- When a device has HTTPS only, the app tries HTTPS for the VAPIX lookup. Self-signed certificates are accepted for private-range IPs only.

## License

BSD 3-Clause. This is an independent tool and is not affiliated with or endorsed by Axis Communications.
