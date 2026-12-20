# Bluetooth Volume Mixer

A lightweight native macOS menu bar utility (SwiftUI + CoreAudio) to play audio simultaneously across multiple Bluetooth earbuds/headphones and control each device's volume independently.

## Features

- **Menu Bar Popover:** Native macOS menu bar icon (`headphones`) that opens a compact volume mixer dropdown.
- **One-Click Multi-Output:** Combines all connected Bluetooth audio output devices into a macOS Multi-Output Device with drift correction enabled on secondary devices, and sets it as the active output.
- **Master & Per-Device Volume:** Adjust all connected Bluetooth devices together or control each device's volume and mute state independently.
- **Auto-Discovery:** Refreshes connected Bluetooth output devices automatically whenever you open the popover.
- **Audio MIDI Setup Shortcut:** Quick access to macOS Audio MIDI Setup if you want to fine-tune drift correction or sample rates.

## Requirements

- macOS 13.0+
- Xcode Command Line Tools (`swiftc`, `iconutil`, `codesign`)

## Build & Install

```bash
chmod +x build.sh
./build.sh
```

This compiles `Sources/main.swift`, generates the app icon, installs `/Applications/Bluetooth Volume Mixer.app`, registers a user LaunchAgent so it starts in your menu bar on login, and launches it immediately.

## Relaunching After Quit

- Press `Cmd + Space`, type **Bluetooth Volume Mixer**, and press Enter, or
- Open **Finder → Applications → Bluetooth Volume Mixer.app**.
