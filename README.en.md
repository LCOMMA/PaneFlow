# PaneFlow · 0.2.2 Beta

English · [简体中文](README.md)

![PaneFlow](Download/share.png)

[Website and demos](https://paneflow.primhoneydew.chatgpt.site/#watch) · [0.2.2 release notes](https://github.com/LCOMMA/PaneFlow/releases/tag/v0.2.2-beta) · [Privacy](PRIVACY.md#english) · [Security](SECURITY.md#english) · [MIT](LICENSE)

**Get [PaneFlow](https://github.com/LCOMMA/PaneFlow/releases/download/v0.2.2-beta/PaneFlow-Mac.zip) to move other apps’ windows or [PaneFlow Local](https://github.com/LCOMMA/PaneFlow/releases/download/v0.2.2-beta/PaneFlow-Local-Mac.zip) for sandboxed file editing.** Neither beta is notarized by Apple. If macOS blocks the app, cancel and keep protections on. [View checksums](https://github.com/LCOMMA/PaneFlow/releases/download/v0.2.2-beta/SHA256SUMS.txt)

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

## Pick an edition

Both editions run on Apple silicon and Intel Macs with macOS 14 or later. You only need Xcode if you build from source.

| What you want to do | Download | Access |
| --- | --- | --- |
| Pick files, browse a folder, use the shelf, edit copies or preview a split | **PaneFlow Local** · `PaneFlow-Local-Mac.zip` | App Sandbox is on. Local can read and write files or folders you select. Choose an export folder. No Accessibility permission needed. |
| Arrange real windows, drop files in Finder, use Dock and menu bar tools or set up smart layouts | **PaneFlow** · `PaneFlow-Mac.zip` | The standard edition runs outside App Sandbox. Start with manual tools and grant access separately for cross-app control. |

Local leaves out cross-app control, screen capture, automatic collection, smart layouts, layout sync, iWork export, ZIP creation and extraction, and renaming originals. You can install both editions. Quit the standard app before switching to Local. Installing Local leaves any permissions previously granted to the standard app in place.

> Both betas use Hardened Runtime and ad hoc signing. Neither has a Developer ID distribution signature or Apple notarization. If macOS blocks the app, cancel and keep system protections on. Checksums compare files and cannot verify who published them. [Apple’s guidance](https://support.apple.com/en-us/102445) · [Security notes](SECURITY.md)

## First run

1. Quit any earlier version. Unzip the edition you chose, then drag `PaneFlow Local.app` or `PaneFlow.app` into Applications. Only run a copy whose source you trust.
2. Click the striped menu bar icon. Try **Edit files…** or **Browse a folder…**. Switch between English and Simplified Chinese in the top right of Settings. The split preview in General leaves other apps alone.
3. To move real windows with the standard edition, choose **Window permissions…** in the menu or open **Settings → Privacy**. The target list starts empty. Choose **Add apps…**, add one app, then click **Request this app**. Check the target in macOS and prefer **Ask First**. Cancel if the only option is broad access. Add Finder or the Dock under **System apps** for Finder drops or Dock switching.
4. The standard edition’s shortcut starts off. Under **General → System shortcut**, choose from ⌃⌥Space, ⌃⌥P or ⌃⌥⌘P. PaneFlow registers it with macOS once it has access to a target app. If the shortcut is taken, try another or stick with the menu. Double-tapping a modifier key no longer triggers an action.

## Try a split and smart layouts in the standard edition

If macOS shows System & App Protection Override, select **Choose Apps** and pick only what you need. Bypassing protections can expose your data, background windows and keystrokes. Updating does not revoke previous permissions. [Apple’s guide to per-app access](https://support.apple.com/en-us/149699)

On macOS 27.3 or later, a build made with the macOS 27.3 or later SDK can request Accessibility for individual apps. Builds made with older SDKs disable window control on those systems. Older macOS versions offer a broader system permission. PaneFlow’s own list cannot provide OS-level isolation there. For narrower access, use Local or stick with the manual tools.

Start with three resizable windows from approved apps on the same desktop. Choose **Large left, two right**, drag a seam, then try **Undo layout**. You can also adjust a split in General before applying it to real windows.

All three features under Smart layouts are opt-in.

1. **Display setups.** Save a group in Windows. Choose a display and a layout for the current setup. Save one rule with the laptop alone and another with an external display connected. On a change, the rule waits for the displays to settle, then moves matching open windows to the chosen display on that desktop. Ambiguous monitor identities are skipped.
2. **Arrange by activity.** Choose Arrange once or select a 3, 5 or 10 second delay. Local rules use application IDs and available windows for writing, coding, research or meetings. Link an app to an existing layout to override the rules. Scene rules stay on one display. Automatic mode skips grouped windows, respects exclusions and waits after manual adjustments.
3. **Sync layouts across Macs.** Install the same version on both devices and choose the same private folder in iCloud Drive or another folder sync service. PaneFlow.Layouts.v1 contains names, app IDs, window order, positions and revision history. It checks every 20 seconds or on Sync Now. Delivery time depends on the provider. People with access to that folder can read the layouts. Avoid sensitive names. Screen rules, app bindings, signatures, window titles and document paths stay local. Deletions propagate. Concurrent edits are preserved and you can restore a backup. Disconnecting leaves shared history in place. Invalid, incomplete or oversized history stops the merge.

## Everyday use in the standard edition

- **Windows.** Drag a title bar near another window, wait for the preview and release. Drag the seam to resize both panes or hold Option to detach. Minimize a group, undo a layout, ungroup, adjust the gap and exclude apps. The four quick layouts use eligible front windows on the current desktop.
- **Saved layouts.** Name your last group. Open the relevant windows before restoring it. Saved layouts contain app identifiers, window order within each app and relative geometry. Document names and titles are omitted. After a restart, bring the intended windows of each app to the front. PaneFlow will not reopen documents.
- **Finder.** Hover over folders during a drag. Drill into the folder tree. Click the drop panel to focus it before typing a search or a new folder name. Dropping can move the original. If the source allows copies, hold Option and check for the copy badge before releasing. Conflicting names get a suffix. Undo the last batch from the menu. Undoing a copy moves it to Trash, with separate confirmation for folder copies.
- **Edits.** Crop and convert images, isolate a subject, replace a background, blur faces, make a collage or read text. Trim, adjust speed, join, extract frames or create a GIF. Sign, mask, split, combine, number, protect and run OCR on PDFs. Commands vary by file type and selection. ZIP, copy path and rename are also included. Most outputs are copies alongside the originals. Rename changes the original. Review masks, faces and OCR manually before sharing. Back up important files.
- **Dock and menu bar.** Hover for a preview and identify windows by app name and number. Drag a file to a preview to bring the window forward. Search menu bar apps, open menus and see info cards. Turn on the divider and Command-drag movable icons to its left before collapsing them.
- **Shelf.** Import files or explicitly save a clipboard image as PNG. Search by name or recognized text. Pin, preview with Space, edit or drag an item out. Screenshot and AirDrop collection starts disabled. It defaults to copying when enabled. Moving is optional. Storage is in ~/Pictures/PaneFlow. The extra folder shows images and videos in place. Rename changes the originals. Manage deletions in Finder.
- **Pause.** Pause automation during a presentation or take a 30-minute break with automatic resumption. Quit to stop monitoring. A pause does not roll back in-flight transfers.

## Local data and limits

No account, analytics, subscriptions or automatic update service. Layout sync is opt-in and uses your chosen folder provider. PaneFlow does not monitor a global stream of keystrokes or modifier changes. If you enable the shortcut, macOS sends a notification when that combination is pressed. The clipboard command reads image data on demand. Pinned paths stay on this Mac. Only saved layouts and their revision history sync when you opt in. Destination history, arrival previews and shelf text recognition are off by default. Reusing a signature is opt-in and lasts only for this session. The first normal launch clears any legacy signature preference without changing existing exports. PDF passwords are not written to preferences. Network or cloud folders remain subject to their storage providers.

Accessibility allows access to the interface of each approved app. Window arranging uses app names and numbers without querying document titles. Optional thumbnails can still show personal information. The standard edition handles mouse events for clicks and drags. You can pause automation from the menu. Revoke access in System Settings → Privacy & Security. Removing an app stops Accessibility actions for it. System grants and Automation permissions for integrations such as music players must be managed separately. Window thumbnails and original menu bar icons require both Show still previews (off by default) and Screen Recording permission. Finder, media players and iWork may require Automation permission. Folder, Calendar, Bluetooth and Location access for Wi-Fi names depend on enabled features. Grant only what you need. System dialogs follow macOS language settings.

Minimum sizes, Spaces, protected content and macOS versions can limit resizing, previews and icon grouping. Earbud charge depends on hardware reporting. Shelf collection uses file metadata and reestablishes its baseline after a read failure. It does not backfill missed items or redirect system screenshots. GIF exports are limited to 30 seconds. AVIF depends on system codecs. iWork exports require the corresponding app. The videos show an earlier standard edition. Use the menu or the current single shortcut in place of the old gesture shown in the animation.

## Build and test

On a compatible Mac, install full Xcode 26 or later with the macOS 26+ SDK and finish first-launch setup. If the toolchain check fails, choose Command Line Tools under Xcode → Settings → Locations. Extract the source and open the directory containing build.sh. Only system frameworks and tools are required. After reviewing the code and verifying its source, double-click Build PaneFlow.command to build and self-test the standard edition. It reveals the app in Finder. macOS may block unnotarized scripts. Keep system protections enabled. Alternatively use the commands below.

```sh
./build.sh --check
./build.sh
./test.sh --self-test
```

To build just the Local edition, run these commands in the source directory.

```sh
LOCAL_ONLY=1 ./build.sh
".build/PaneFlow Local.app/Contents/MacOS/PaneFlow" --self-test
```

Release builds include arm64 and x86_64. Use DEBUG=1 ./build.sh for a native debug build. Tests operate on temporary fixtures and exercise geometry, snapping, persistence, transfers, editing and localized settings. They do not control other applications and do not replace testing on physical devices across OS versions. The build script does not install anything or request permissions.

See Sources and Tests. Regenerate the illustrated guides with xcrun swift Tools/Guides.swift. Download/index.html is the standalone help page. Put the archives beside it to enable downloads. See [Assets/Design.md](Assets/Design.md) for icon details.

Released under the [MIT License](LICENSE). Feedback is welcome. Use test files and remove personal details before sharing steps. Please report security concerns [privately](SECURITY.md).

To assemble the download page, build and test both universal editions, run `xcrun swift Tools/Guides.swift` for the walkthroughs and then run `./package.sh`. It checks signatures and entitlements and produces three ZIPs, one for each app and one for the source, plus SHA-256 checksums.

## Distribution checks

`PANEFLOW_TEST_EXTENDED=1 ./test.sh --self-test` adds compact, wide, light and dark UI renders with simulated permission states. These tests do not grant system permissions. Display changes and two-client sync use synthetic events and temporary folders.

`./notarize.sh --check` only inspects local tools and identities. For distribution, obtain [Apple Developer Program membership](https://developer.apple.com/programs/enroll/), a [Developer ID Application identity](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) with its private key, and a notarytool keychain profile. To submit to Apple explicitly, run `PANEFLOW_NOTARY_PROFILE=profileName ./notarize.sh --submit`. Select a fingerprint with PANEFLOW_SIGNING_ID if necessary. The script submits the signed build to Apple, staples and validates the ticket on acceptance, and assesses an extracted copy. It stages results in .build/notary.* without changing the website. For Local, prefix both the check and submission commands with `LOCAL_ONLY=1`. Update the beta notice and checksums before distributing that archive.
