# ADR-0026: Embedded Library Product

## Status

Accepted

## Context

Kaset started as a standalone SwiftPM executable. Host applications need a package product that can embed Kaset's native SwiftUI music surface without copying source files. SwiftPM library products cannot expose executable targets, so the app entry point and embeddable module must be separate targets.

## Decision

Expose a `KasetEmbedded` library product backed by the `Kaset` target. The library target contains the existing SwiftUI, API, auth, playback, and WebKit-backed DRM playback implementation, excluding only the standalone `KasetApp.swift` entry point. A small `KasetApp` executable target imports the library and hosts `KasetEmbeddedView` for source builds.

`KasetEmbeddedView` owns the same service graph used by the standalone app surface and renders `MainWindow` with the required environment values. Hosts pass `KasetEmbeddedConfiguration` to choose the standalone presentation or the side-panel presentation used by Kaji. The public API is intentionally small so hosts can depend on one stable SwiftUI view while Kaset internals remain internal and upstream-mergeable.

## Consequences

- Host apps can depend on `KasetEmbedded` through SwiftPM and render `KasetEmbeddedView`.
- Kaset's playback remains WebKit-backed because YouTube Music Premium playback depends on browser DRM support.
- Side-panel embedding removes the standalone 980-point minimum width, uses compact navigation, reduces playlist detail chrome, truncates long rows, and renders a compact player bar.
- The package split avoids source copying in host apps.
- The standalone executable target is now a thin wrapper around the embedded view; app-menu and settings-scene parity can be restored incrementally through public host hooks if needed.
