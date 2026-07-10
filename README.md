# Qube

A smart-cube timer for iOS. Connect a GAN cube over Bluetooth and time your solves.

## Requirements

- Xcode 16+
- iOS 17+
- A physical device with Bluetooth (cube connection does not work in the Simulator)

## Open the project

```bash
open Qube.xcodeproj
```

Select your team under **Signing & Capabilities**, then run on an iPhone.

## What’s included

- **Timer** — start, stop, and reset with centisecond precision
- **Bluetooth** — scan, connect, and subscribe to the GAN Gen2 state stream
- **Display name** — Qube (`com.evanlowry.qube`)

Move decoding for encrypted GAN packets is intentionally not implemented yet; the app stops at a reliable connection and notification stream.

## License

See [LICENSE](LICENSE).
