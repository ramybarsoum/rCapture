<img src="assets/FrameCapture.png" alt="rCapture icon" width="96" height="96">

# rCapture

A local-first screenshot, text capture, and markup app for macOS 14 or later.

- Capture a region, window, or display. Screenshots and recordings are saved on
  your Mac under `~/Library/Application Support/FrameCapture/Captures`.
- Copy screenshots and saved edits automatically, or extract text on-device.
- Mark up images with boxes, arrows, lines, redactions, and text. Drag an
  annotation to move it. Click a box to select it, then drag a side to change
  its width or height, or drag a corner to resize both. Double-click text to
  edit it. Hold Option to add an annotation over an existing one.
  Drag a dot on the side of a box to draw a curved arrow. Release and choose
  a same-size Box or a Text Comment. Comments start with a transparent
  background. Save Copy preserves the source image.

| Global shortcut | Action |
| --- | --- |
| Command-Shift-2 | Select a region and copy recognized text |
| Command-Shift-3 | Full screenshot |
| Command-Shift-4 | Custom screenshot |

For screenshot and text shortcuts, enable the app once under
System Settings → Privacy & Security → Screen & System Audio Recording, then
quit and reopen it. If the app is missing, use the + button to add it from
Applications. Window capture uses Apple’s window picker.

rCapture must be running to use the shortcuts. macOS assigns 3 and 4 to its
own screenshot tools by default. To use rCapture’s bindings, disable those
two entries under System Settings → Keyboard → Keyboard Shortcuts → Screenshots.

## Install on a Mac

The [rCapture site](https://rcapture.rbrain.ai/) shows the current
installer status. When the Mac installer is available, open the downloaded
`rCapture.dmg` and drag `rCapture.app` to Applications. A GitHub source ZIP contains code that requires the build steps below.

If you installed an earlier version, Sparkle updates the app in its existing
location. To show rCapture in Applications, quit the app and rename
`FrameCapture.app` to `rCapture.app` in Finder. Your captures and settings
stay with the same app.

## Build locally

Install Xcode and its command line tools. Open Terminal in your checkout or
the extracted `rCapture-main` folder, then run:

```sh
swift test
./scripts/bundle.sh
open .build/rCapture.app
```

To keep the local build, copy `.build/rCapture.app` into Applications.
The development bundle is signed ad hoc unless a local signing identity is
provided. Follow macOS’s capture picker and permission prompts.

## Optional self-hosted sharing

The default build has no sharing server or database configured. Capture, OCR,
markup, and clipboard features work without an account. To intentionally publish
a capture using a self-hosted service, configure it in Settings → Sharing.

The Worker under `cloud/` uses a private R2 bucket for media and Supabase for
authentication and share metadata. Apply the migration under
`cloud/supabase/migrations`, then set the Worker environment variables
`SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, and `SUPABASE_SERVICE_KEY`.
Keep the service key in a Cloudflare Worker secret. Anyone with a valid share
link can view a published capture until its owner revokes the link.

The product pages are in `site/`. Run both Worker contract suites with
`node --test site/worker.test.mjs cloud/worker.test.mjs`.

rCapture is MIT-licensed. The bundled Inter and Plus Jakarta Sans fonts are
provided under their respective SIL Open Font License files in `assets/fonts`.

## Release updates

The Developer ID release uses [Sparkle](https://sparkle-project.org/) with
a signed HTTPS appcast. The public verification key lives in
`scripts/Info.plist`. The release vault holds the separate private signing
key. Keep it out of the repository and build logs.

For each release, increase `CFBundleVersion` and build a universal app.
Sign the embedded framework, helpers and app with `scripts/sign-bundle.sh`
using `RCAPTURE_DISTRIBUTION=1` and the authorized Developer ID. Sign and
notarize the disk image, then staple and validate it before generating the feed.

1. Name the verified archive `rCapture-<version>-<build>.dmg`.
2. Use Sparkle's `sign_update -p` to obtain its public signature. Supply the
   private signing key securely through `--ed-key-file -`.
3. Run `python3 scripts/make-appcast.py rCapture.app ARCHIVE SIGNATURE appcast.xml`.
   Sign that XML with Sparkle's `sign_update` and verify both signatures.
4. Publish the versioned archive first and then the signed `appcast.xml` under
   `updates/` in the release bucket. Do not overwrite a published versioned
   archive. Verify the served bytes and signatures before updating the main download.
