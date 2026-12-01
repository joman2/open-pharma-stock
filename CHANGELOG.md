# Changelog

## Unreleased - Web/PWA

- The CNP question's photo is the frame of the read itself, so the outline
  stays on the right code even if the phone moves.
- The keyboard no longer opens by itself where it would hide part of the
  question: the CNP question with a photo and "Quantas junta?" (tap the
  field to type). The first quantity question still opens it.

- EAN-8 and UPC-E become the GTIN-14 of the DataMatrix too.
- Reading the box's "CNP" barcode always asks the quantity (Foi engano is
  there); the export adds lines with the same CNP.
- The CNP question scrolls above the keyboard; the photo is the whole
  camera image (shared by "1 de N" codes) with the asked code outlined.
- "Juntar" number aligned with the other two.

- UPC-A (12 digits) and ITF-14 barcodes become the same GTIN-14 as the
  box's DataMatrix: no more two products (and two CNP questions) per box.
- The box's "CNP" barcode read within 15 s of handling that box (counted,
  CNP typed or "Não contar") is the same box.
- The CNP question shows a photo of the camera (memory only) with the code
  outlined, and "1 de 2" when several codes without CNP are in view.
- While a question is open the reader takes no new reads.
- Settings: "Apagar CNP escritos" forgets all hand-written CNPs.

- No CNP, no count: a box without CNP asks for it before counting; "Não
  contar" (or closing) skips it; the frame stays neutral and the same box
  asks again when read again (or after 2 s still in view). Products without
  a name show their CNP (or EAN) as the title.

- The box's own "CNP" barcode (7 digits) read within 4 s of counting a box
  without CNP is the same box: not counted, no extra product.

- Shorter texts in the CNP, quantity and same-box questions, the missing
  CNP list, the product page and the tutorial.

- The quantity question shows the product's CNP (or "Sem CNP"), and the
  inventory list shows "CNP …" next to the lot.
- A hand-written CNP can be corrected or deleted by tapping it on the
  product page (CNPs read from the Portuguese DataMatrix stay as they are).

- A DataMatrix without a serial number (e.g. medical devices) cannot tell
  identical boxes apart: it now asks "Quantas caixas?" like a barcode, and
  reading it again shows the sum instead of counting another box.

- Foreign DataMatrix: the GS1 national codes 710-719 are recognised (710
  Germany, 711 France, 712 Spain, 713 Brazil, 715 USA, 716 Italy, 717 Costa
  Rica; 714 is the Portuguese CNP). The CNP question says which country the
  DataMatrix is from and asks to type the CNP printed on the box.
- Reading a box's own "CNP" barcode right after its DataMatrix/EAN no longer
  counts another box.
- "Faltam CNP" one by one: with the keyboard open the code shrinks and stays
  above the field; Enter saves and moves on without closing the keyboard.

- Export warning "Faltam N CNP" with "Escrever os CNP", "Exportar sem
  eles" and "Cancelar". The CNP screen opens one by one (Enter saves and
  moves on, Anterior to correct, Saltar) with a "Um a um | Todos" switch,
  and ends with "Exportar" right there.
- Tutorial: barcode quantity, DataMatrix, "Sem CNP" and the box code steps.

- One box, two codes: a barcode seen with the DataMatrix of the same
  product counts once (by the DataMatrix). A DataMatrix read after boxes
  were counted by barcode asks "Esta caixa já foi contada pelo código de
  barras?"; "Sim" swaps the reads (total unchanged, lot and expiry added).
- "Quantas caixas" opens empty (no preset 1, no quick picks) and, on
  repeats, shows the sum: Já contadas + Juntar = Ficam.
- Inventory list: a discreet "Sem CNP" mark, and at the end every product
  without CNP with its box code redrawn and a CNP field, one by one.

- "Faltam CNP": from the export warning, one product at a time with its box
  code redrawn from the read data (DataMatrix with the same content, or the
  EAN barcode) for the Sifarma counter reader, plus lot, expiry and count.
  Type the CNP and go to the next; skipped ones come back at the end, to
  look up from the box.
- Product page and each read show the box code redrawn (not a photo):
  DataMatrix first when there is one, with a switch to the barcode.
- Read photos keep the sharpest of several frames over ~0.6 s (800 px),
  encoded off the main thread, so moving hands no longer blur them.
- The keyboard space no longer stays behind after closing the CNP or
  quantity question.

- Barcodes always ask how many boxes (the "Perguntar quantidade" setting is
  gone). The question is clearer and harder to get wrong: type the number or
  pick 1–12, a repeated read shows "3 + 2 = 5 no total", and more than 50
  asks to confirm.
- The Sifarma file only takes CNPs: a manufacturer barcode (EAN) without a
  CNP is always left out, even when the code digits are set to 13.
  "Guardar assim" is now "Deixar de fora", and the list shows "EAN …".
- A DataMatrix without the NN (e.g. foreign boxes) now asks for the CNP once
  while reading, like barcodes, instead of only at export.

- Tutorials reviewed on a phone screen: product page and export steps match
  the new layout, the general tour's export step points at "Exportar", and
  waiting for a step can no longer hang (time limits, stops when closed).
- Check mode (Definições › Leitor › "Guardar foto de cada leitura"): each
  counted read keeps a small photo of what the camera saw (~15 kB) and the
  other codes in view, shown on the product page, to tell which box it was.
  "Apagar fotos das leituras" in the same section deletes them all at once
  (counts stay). The CNP question no longer reads the CNP from a photo.
- Product page simplified: name, number of boxes, CNP/EAN and only the known
  details; links, missing fields and the data source fold into "Mais
  informação"; readings are compact rows that open the photo and full code.
- "Exportar" is a labelled button; on the export page "Exportar" asks "Enviar"
  (the phone's share sheet: Gmail, WhatsApp, Drive...) or "Transferir"
  (saves to Transferências); where sharing is not possible it just saves.
- Manufacturer barcodes (EAN) are not the CNP: the first time one is read
  without a known CNP the app says so and asks for the 7-digit CNP once
  (typed or read from a photo of the box); it is kept on the phone and used
  in the Sifarma file. A DataMatrix with the NN teaches it automatically. At
  export, missing CNPs can be written in straight from the warning.
- A box read by its DataMatrix and one read by the NN barcode (7 digits) now
  count as the same product, in either order; earlier NN reads join the
  DataMatrix product as soon as it is read.
- "Sessão" is now "inventário" everywhere ("Novo inventário", "Exportar
  inventário"); "Novo inventário" suggests the next free name per place
  (Prateleira B, Frigorífico A...) in a sliding row.
- Settings revamped (Leitor, Exportação, Validades, Dados e cópias, Ajuda);
  quantity question for barcodes: always, only when repeated, or never; Sifarma
  digits and file profiles live here; online INFARMED/EMA/GEPIR lookup removed.
- Export: one list of destinations, "Dígitos" and "Pré-visualizar" accordions
  with a fixed height; no export mode selector.
- Short general tour (6 steps, one sentence each) and a tour per page from
  the "?" button.
- Camera edge to edge; Back closes the reader first; one-line buttons; long
  names slide horizontally instead of wrapping; lighter page transitions.
- Read beep generated by the browser (works on Samsung); error beep.
- App icon background matches the app background.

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
