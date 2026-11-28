# Changelog

## Unreleased - Web/PWA

- Brought the PWA (published at open-pharma-stock.vercel.app since
  2026-09) into the repository: Drift/sqlite3 WASM storage, web scanner bridge
  (ZXing WASM), optional local box OCR, install prompt, expiry calendar export,
  offline service worker (`tool/package_web.cjs`) and Vercel headers.
- Added the "Terminal portátil · Sifarma (TXT)" export: one line per product,
  code and quantity zero-padded to configurable digits (default 7 + 3, the
  CNP),
  no separator (Sifarma reads fixed positions), CRLF.
- Added saved export profiles (field order, digits, separator, extension) for
  other fixed-width files.
- Custom template export now writes one entry per product (it only wrote the
  first one).
- Viewport resizes with the Android on-screen keyboard.
- Before saving a fixed-width file, products that don't fit (e.g. only an
  EAN, no CNP) are listed and the user chooses whether to save anyway.
- Sifarma export writes the CNP ("NN" on the box, GS1 AI 714 in the
  DataMatrix) instead of the GTIN; products read without it keep the EAN-13.
- Scanner reads several codes at once (whole preview, up to 12 per frame) and
  follows each one with its own animated frame that shows its state:
  reading, counted, already counted (same serial), needs a quantity, or not
  recognised.
- Repeated barcodes ask in plain words: "Este produto já tem N. Juntar mais?"
  with "Sim, juntar" or "Não, foi engano"; identical boxes side by side are
  offered together.
- Custom template variables: `{{cnp}}`, `{{gtin}}`, and `{{codigo}}` (CNP when
  the box has it, otherwise the EAN).
- "Vibrar na leitura" now vibrates.
- Camera frames line up with the codes: the video fills the preview with CSS
  cover and frames use the same mapping; only the visible part is decoded.
- Uses Chrome's native BarcodeDetector when available (fast, many codes per
  frame), ZXing in a worker otherwise; continuous focus when supported.
- Reader mode has a fixed layout: camera on the top 2/5, panel below.
- Code frames are drawn by the browser on a canvas over the video (60 fps,
  no Flutter repaint over the camera); a small corner readout shows the
  reader in use, reads per second and decode time.
- Torch works in the browser when the phone allows it; availability is
  re-checked after the video starts (Samsung reports it late).
- On phones with several back cameras the main one is chosen (not the
  ultra-wide, which can't focus close); continuous autofocus, or a refocus
  every 2 s when only single-shot focus exists.
- If the native reader stays silent while ZXing finds codes, the scanner
  switches to ZXing automatically (the switch counter was never initialised,
  so it never happened); ZXing also backs up native for small Data Matrix
  next to a barcode.
- Camera robustness on Android: close before switching cameras, focus and
  torch configured after frames flow (and again after the first read),
  focus and torch applied together, torch state confirmed by the device,
  decode loop can't stall (frame-callback and worker timeouts), window blur
  no longer stops the camera on the web.
- GS1: unknown AIs are skipped by their predefined length or up to the next
  separator, so the serial number is no longer lost (no double counts).
- Identical boxes side by side are no longer merged into one track.
- Barcodes count only after 3 matching reads, and a different barcode read
  on top of one already tracked is ignored (no phantom products).
- Product lists build only the visible cards.
- Frames are upright rectangles (center, size, angle smoothed separately),
  move ahead by the decode latency using each code's speed, and disappear as
  soon as codes leave the view; duplicate reads of one code in a frame merge.
- Opening and closing the reader slides the camera in and out; the camera
  starts behind the animation.
- WebAssembly (skwasm) was tried and reverted: it garbled text on Android.
- Motion across the app: smoother sheets, press feedback on buttons, animated
  counts, highlight on products that just changed, fade/slide page changes.
- Exported files are named after the inventory (e.g. "Prateleira A.txt");
  on the web they used to download with a random name.

## v0.2.1 - Unreleased

- Set the Android application ID and visible application name to
  `open.pharma.stock` and `open-pharma-stock` respectively before the first
  F-Droid submission.

## v0.2.0

- Replaced the proprietary Android ML Kit barcode runtime with a FLOSS scanner
  based on CameraX, ZXing, OpenCV and libdmtx.
- Made INFARMED network lookup explicit opt-in and disabled it by default.
- Added reusable F-Droid build metadata and localized store listing text.
- Pinned Flutter 3.38.3 across CI, the lockfile and the F-Droid build recipe.
- Expanded ignores and repository hygiene checks for keys, credentials, builds,
  backups, exports and QA evidence.
- Added an original open-pharma-stock application icon and privacy policy.

## Release Status

- The application is an early release candidate and is not validated for
  regulated pharmacy operations.
- Public release policy is defined in
  [docs/public_release.md](docs/public_release.md).
- Repository license is Apache-2.0.
- Third-party notices are documented in
  [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
- F-Droid performs the public release build and signing from tagged source.
