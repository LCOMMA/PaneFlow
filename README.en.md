# PaneFlow · 0.2.1 Beta

English · [简体中文](README.md)

![PaneFlow](Download/share.png)

[Download for Mac](https://paneflow.primhoneydew.chatgpt.site/) · [Watch the guides](https://paneflow.primhoneydew.chatgpt.site/#watch) · [Privacy](PRIVACY.md#english) · [MIT](LICENSE)

## How PaneFlow happened

A few days ago, I was scrolling through X when I came across [this demo from @iamdavidoti](https://x.com/iamdavidoti/status/2138235111103770871). My first thought was, “Damn, [MorphGlass](https://morphglass.app/) looks handy.”

Then I clicked through and saw it was a paid app.

Totally fair to charge for it. I’m just cheap. 🤣

I’ve been pretty hooked on vibe coding lately, and I was curious how far I could get with AI. So I sent Codex the post and the product page and asked,

“Hey, think you could build me something like this?”

Somehow, a few hours went by.

My part was mostly coming up with oddly specific requests, pointing out things that bugged me, and asking the same question over and over:

**“Is that really the best you can do?”**

Along the way, I threw in a few things I’d always wanted on my own Mac. And that’s how PaneFlow happened.

Did I actually save any money? Between the tokens and the hours I put in, I’ve decided I’m happier not doing the math.

Anyway, I’d already built it, so I figured I might as well open-source it. It’s free. Give it a spin, and if you spot something you’d like to improve, I’d love a hand. 🫡

### A little credit where it’s due

Thanks to David Oti ([@iamdavidoti](https://x.com/iamdavidoti)) for sharing that demo. [MorphGlass](https://morphglass.app/) was the main inspiration for this project. I really like how much thought went into the little details of moving and resizing windows on a Mac.

PaneFlow is my own vibe coding experiment. It’s independent of MorphGlass.

If you like the design, please [check out the original and support its creator](https://morphglass.app/).

---

PaneFlow is a native Mac menu bar app for tiling windows, dropping files into folders and editing files in place. I also referred to the [public MorphGlass docs](https://morphglass.app/docs). PaneFlow doesn’t include any MorphGlass code, footage or brand assets.

> **Start with a split preview.** The download targets macOS 14 or later, no Xcode required. This beta has no Apple notarization and may be blocked. Building it requires Xcode 26 or later.

## First run

1. Extract PaneFlow-Mac.zip and move PaneFlow.app into Applications. This beta is ad hoc signed. It has no Developer ID distribution signature or Apple notarization. macOS may block it. Keep system protection enabled and use the local build instructions below if needed. See [Apple's guidance](https://support.apple.com/en-us/102445).
2. Click the striped menu bar icon. Switch between English and Simplified Chinese in the top right of Settings. Edit files and Browse a folder are available directly from the menu.
3. Grant individual permissions as needed in Privacy. Window controls require Accessibility. Open three resizable windows on the same desktop, choose Large left, two right, drag a seam, then try Undo layout. Start with disposable files for drop and editing experiments.
4. The default shortcut is a double tap of Option. Choose a double tap of Control or Command, or Control + Option + Space, in Settings. Point at the selected Finder item, a folder, a Dock icon or the menu bar before using it.

## Try a split and smart layouts

In General, drag the preview divider and choose two or three windows. Nothing moves until you grant Accessibility and click Apply to windows. Use Undo layout from the menu bar to go back.

All three features under Smart layouts are opt-in.

1. **Display setups.** Save a group in Windows. Choose a display and a layout for the current setup. Save one rule with the laptop alone and another with an external display connected. On a change, the rule waits for the displays to settle, then moves matching open windows to the chosen display on that desktop. Ambiguous monitor identities are skipped.
2. **Arrange by activity.** Choose Arrange once or select a 3, 5 or 10 second delay. Local rules use application IDs and available windows for writing, coding, research or meetings. Link an app to an existing layout to override the rules. Scene rules stay on one display. Automatic mode skips grouped windows, respects exclusions and waits after manual adjustments.
3. **Sync layouts across Macs.** Install the same version on both devices and choose the same private folder in iCloud Drive or another folder sync service. PaneFlow.Layouts.v1 contains names, app IDs, window order, positions and revision history. It checks every 20 seconds or on Sync Now. Delivery time depends on the provider. People with access to that folder can read the layouts. Avoid sensitive names. Screen rules, app bindings, signatures, window titles and document paths stay local. Deletions propagate. Concurrent edits are preserved and you can restore a backup. Disconnecting leaves shared history in place. Invalid, incomplete or oversized history stops the merge.

## Everyday use

- **Windows.** Drag a title bar near another window, wait for the preview and release. Drag the seam to resize both panes or hold Option to detach. Minimize a group, undo a layout, ungroup, adjust the gap and exclude apps. The four quick layouts use eligible front windows on the current desktop.
- **Saved layouts.** Name your last group. Open the relevant windows before restoring it. Saved layouts contain app identifiers, window order within each app and relative geometry. Document names and titles are omitted. After a restart, bring the intended windows of each app to the front. PaneFlow will not reopen documents.
- **Finder.** Hover over folders during a drag. Drill into the folder tree, type a search or create a directory. Drop to move or hold Option to copy. Conflicting names get a suffix. Undo the last batch from the menu. Undoing a copy moves it to Trash, with separate confirmation for folder copies.
- **Edits.** Crop and convert images, isolate a subject, replace a background, blur faces, make a collage or read text. Trim, adjust speed, join, extract frames or create a GIF. Sign, mask, split, combine, number, protect and run OCR on PDFs. Commands vary by file type and selection. ZIP, copy path and rename are also included. Most outputs are copies alongside the originals. Rename changes the original. Review masks, faces and OCR manually before sharing. Back up important files.
- **Dock and menu bar.** Hover to preview and search windows. Drag a file to a preview to bring the window forward. Search menu bar apps, open menus and see info cards. Turn on the divider and Command-drag movable icons to its left before collapsing them.
- **Shelf.** Import files or explicitly save a clipboard image as PNG. Search by name or recognized text. Pin, preview with Space, edit or drag an item out. Screenshot and AirDrop collection starts disabled. It defaults to copying when enabled. Moving is optional. Storage is in ~/Pictures/PaneFlow. The extra folder shows images and videos in place. Rename changes the originals. Manage deletions in Finder.
- **Pause.** Pause automation during a presentation or take a 30-minute break with automatic resumption. Quit to stop monitoring. A pause does not roll back in-flight transfers.

## Local data and limits

No account, analytics, subscriptions or automatic update service. Layout sync is opt-in and uses your chosen folder provider. Shortcut detection does not store typed text. The clipboard command reads image data on demand. Pinned paths and layouts stay local unless you enable layout sync. Destination history, arrival previews and shelf text recognition are off by default. Reusing a signature is opt-in and lasts only for this session. The first normal launch clears any legacy signature preference without changing existing exports. PDF passwords are not written to preferences. Network or cloud folders remain subject to their storage providers.

Accessibility enables cross-app window and shortcut actions. Screen Recording enables optional window thumbnails and original menu icons. Finder, media players and iWork may require Automation permission. Folder, Calendar, Bluetooth and Location access for Wi-Fi names depend on enabled features. Grant only what you need. System dialogs follow macOS language settings.

Minimum sizes, Spaces, protected content and macOS versions can limit resizing, previews and icon grouping. Earbud charge depends on hardware reporting. Shelf collection uses file metadata and reestablishes its baseline after a read failure. It does not backfill missed items or redirect system screenshots. GIF exports are limited to 30 seconds. AVIF depends on system codecs. iWork exports require the corresponding app. The tutorials are animated walkthroughs. The exact interface may differ.

## Build and test

On a compatible Mac, install full Xcode 26 or later with the macOS 26+ SDK and finish first-launch setup. If the toolchain check fails, choose Command Line Tools under Xcode → Settings → Locations. Extract the source and open the directory containing build.sh. Only system frameworks and tools are required. After reviewing the code and verifying its source, double-click Build PaneFlow.command to build and self-test. It reveals the app in Finder. macOS may block unnotarized scripts. Keep system protections enabled. Alternatively use the commands below.

```sh
./build.sh --check
./build.sh
./test.sh --self-test
open .build/PaneFlow.app
```

Release builds include arm64 and x86_64. Use DEBUG=1 ./build.sh for a native debug build. Tests operate on temporary fixtures and exercise geometry, snapping, persistence, transfers, editing and localized settings. They do not control other applications and do not replace testing on physical devices across OS versions. The build script does not install anything or request permissions.

See Sources and Tests. Regenerate the illustrated guides with xcrun swift Tools/Guides.swift. Download/index.html is the standalone help page. Put the archives beside it to enable downloads. See [Assets/Design.md](Assets/Design.md) for icon details.

Released under the [MIT License](LICENSE). Feedback is welcome. Use test files and remove personal details before sharing steps. Please report security concerns [privately](SECURITY.md).

To assemble the download page, run `xcrun swift Tools/Guides.swift` and then `./package.sh` for both archives and their SHA-256 checksums.

## Distribution checks

`PANEFLOW_TEST_EXTENDED=1 ./test.sh --self-test` adds compact, wide, light and dark UI renders with simulated permission states. These tests do not grant system permissions. Display changes and two-client sync use synthetic events and temporary folders.

`./notarize.sh --check` only inspects local tools and identities. For distribution, obtain [Apple Developer Program membership](https://developer.apple.com/programs/enroll/), a [Developer ID Application identity](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) with its private key, and a notarytool keychain profile. To submit to Apple explicitly, run `PANEFLOW_NOTARY_PROFILE=profileName ./notarize.sh --submit`. Select a fingerprint with PANEFLOW_SIGNING_ID if necessary. The script submits the signed build to Apple, staples and validates the ticket on acceptance, and assesses an extracted copy. It stages results in .build/notary.* without changing the website. Update the beta notice and checksums before distributing that archive.
