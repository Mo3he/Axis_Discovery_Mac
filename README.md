# Axis Discovery for Mac

A native macOS app that finds Axis cameras, speakers, intercoms, encoders, switches and other Axis devices on your local network. It shows them in one sortable, searchable table.

![icon](Resources/AppIcon.png)

## Features

- **Four discovery methods, merged per IP**
  - Bonjour/DNS-SD (`_axis-video`, `_vapix-http`, `_vapix-https`)
  - SSDP/UPnP device descriptions
  - ONVIF WS-Discovery (also finds AXIS Camera Station servers)
  - Anonymous VAPIX `basicdeviceinfo.cgi` for model, product type, serial and firmware
- **Clickable IPs**: click an IP, or double-click a row, to open the device in your browser.
- **Context menu**: Open in Browser / HTTPS, Open Live Stream (RTSP), SSH as root, and Copy IP / Serial / MAC / Row. Works on multiple selected rows too. `⌘C` copies the selected rows as tab-separated text.
- **Columns**: Name, IP, Model, Type, Serial, MAC, Firmware, Found via. Right-click a column header to show or hide columns.
- **Auto-refresh**: off, 15 s, 30 s, 1 min or 5 min. Devices stay listed during a rescan and are removed only if they stop answering.
- **Appearance**: System, Light or Dark, from the toolbar or Settings (`⌘,`).
- **Axis-only filter**: hides other UPnP/ONVIF devices on the network (on by default).
- **Logins**: some devices, such as T85xx switches and W800 systems, only reveal their firmware after login. They show a 🔒 *Login required* label in the Firmware column. Click the **Logins** (🔑) toolbar button, or the lock, to add as many logins as you like. Each locked device tries them in order until one works, and the app remembers which login opened which device. Drag the list to reorder it. You can also right-click a device → *Set Login…* for a per-device override, which is always tried first. Logins are stored in the macOS Keychain and used only for read-only device-info requests, and only after anonymous access is refused. Passwords go out using Digest auth, or Basic over HTTPS only, never in clear text.
- Search across name, IP, model, serial, MAC and firmware. `⌘R` rescans.

Without a login, no credentials are sent. No device settings are ever changed, and everything stays on your Mac.

## Requirements

- macOS 14 Sonoma or later (Apple silicon or Intel)
- Xcode 15+ / Swift 5.10+ to build

## Install

1. Download `AxisDiscovery-<version>-Universal.zip` from [Releases](https://github.com/Mo3he/Axis_Discovery_Mac/releases), unzip it and move **Axis Discovery.app** to `/Applications`.
2. The release isn't notarized, so the first time you open it macOS will say it can't verify the developer. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. Alternatively, run:

   ```sh
   xattr -dr com.apple.quarantine "/Applications/Axis Discovery.app"
   ```

3. Allow **Local Network** access when prompted.

## Build

```sh
./build.sh              # → build/Axis Discovery.app + build/AxisDiscovery-<ver>-<build>-Universal.zip
open "build/Axis Discovery.app"
```

The build is ad-hoc signed by default. To sign for distribution:

```sh
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./build.sh 1.0.0 1
```

Run the tests with `swift test`. To regenerate the icon after editing `scripts/make-icon.swift`, run `swift scripts/make-icon.swift`.

> Run the bundled `.app` rather than `swift run`. macOS needs the bundle's `Info.plist`
> (`NSLocalNetworkUsageDescription`, `NSBonjourServices`) to grant Local Network access.

## Troubleshooting

- **Nothing found**: open System Settings → Privacy & Security → Local Network and make sure *Axis Discovery* is enabled.
- Guest Wi-Fi, client isolation, VLANs, VPNs and firewalls can block multicast discovery, even when a device's web page is reachable.
- Missing serial or model means the device doesn't publish that information. A 🔒 in the Firmware column means the device needs a login; a red lock means none of the saved logins worked. Each wrong login counts as a failed attempt on the device, so keep the list short if brute-force protection is enabled.
- When a device has HTTPS only, the app tries HTTPS for the VAPIX lookup. Self-signed certificates are accepted for private-range IPs only.

## License

BSD 3-Clause. This is an independent tool and is not affiliated with or endorsed by Axis Communications.
