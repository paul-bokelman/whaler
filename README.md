# Whaler

A small, fast, native macOS app for Docker. Whaler lives in your menu bar and has a full window when you need it. It shows your containers, logs, live stats, images and volumes without the weight of Docker Desktop.

It works with any Docker engine on your Mac: **Colima** (recommended), Docker Desktop, OrbStack or Rancher Desktop. It can start and stop Colima for you.

## Features

- **Menu bar:** what's running at a glance, grouped by compose project, with live CPU and memory. You can start, stop and restart containers or whole projects, and one click opens published ports.
- **Containers:** grouped by compose project with collapsible groups. Rows show status (color plus shape), health, exit codes, port chips and a live CPU sparkline. Actions appear on hover, and right-click gives the full menu.
- **Logs:**
  - Streams as lines are written, following the tail until you scroll up. A "new lines" pill takes you back down.
  - ANSI colors, log-level highlighting and clickable URLs.
  - A line filter with match highlighting, ⌘F find, optional timestamps and wrapping.
- **Stats:** live CPU, memory, network and disk I/O charts.
- **Inspect:** command, ports, networks, mounts, restart policy and health. Environment variables are shown with secrets masked until you reveal them.
- **Images and volumes:** sortable tables showing what each one is used by, sizes, and safe deletion.
- **Clean Up:** shows disk usage across build cache, unused images, stopped containers and anonymous volumes, and reclaims each with one click. Named volumes, such as database data, are never pruned.
- **Keyboard first:** ⌘K command palette, ⌘1–3 for sections, ⌘R restart, ⌘. stop, ⌘↩ start, ⌘⌫ remove.

## Design notes

- **Native:** SwiftUI on macOS 26 (Liquid Glass) and Swift 6, with no dependencies. It talks to the Docker Engine API directly over its Unix socket through a small HTTP/1.1 client (`Sources/WhalerCore`). It does not wrap the `docker` CLI.
- **Efficient:**
  - Live stats stream only while a Whaler window or the menu is actually on screen. Hidden, the app idles at about 0% CPU.
  - Engine events push changes instantly, with no polling, and bursts are coalesced.
  - Each container's stats are a separate observable object, so a tick redraws only that row.
  - Logs render in a TextKit 2 text view with batched appends.
- **Own identity:** the whale mark is original and drawn in code (`WhaleMark.swift`). Whaler is not affiliated with Docker, Inc.

## Requirements

- macOS 26 or later
- A Docker engine. Colima is the easiest:

  ```sh
  brew install colima docker docker-compose
  colima start            # or press "Start Colima" in Whaler
  ```

## Build and run

```sh
swift run Whaler                  # debug build, straight from the terminal
scripts/build-app.sh              # release build → build/Whaler.app
scripts/build-app.sh --install    # …and copy it to /Applications
```

Tests: `swift test`. To include tests against your running engine, use `WHALER_LIVE=1 swift test`.

## Finding the engine

Whaler connects to the first socket that answers. It tries them in this order:

1. `DOCKER_HOST`
2. The active `docker context`
3. Colima
4. Docker Desktop
5. OrbStack
6. Rancher Desktop
7. `/var/run/docker.sock`

You can pin a specific socket in **Settings**.

## License

MIT
