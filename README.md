<p align="center">
  <img src="docs/mac-clip.png" width="108" alt="Mac Clip app icon">
</p>
<h1 align="center">Mac Clip</h1>
<p align="center">Find what you copied earlier. Paste several clips in order. Keep your history on your Mac.</p>
<p align="center">
  <a href="https://github.com/TayyabAbbas802/Mac-Clip/releases/download/v0.27/Mac-Clip-0.27-universal.dmg"><img src="docs/download.svg" width="334" alt="Download Mac Clip 0.27 for Mac, universal DMG"></a>
</p>
<p align="center"><strong>macOS 13+</strong> &nbsp; · &nbsp; Intel and Apple silicon &nbsp; · &nbsp; <a href="https://github.com/TayyabAbbas802/Mac-Clip/releases/tag/v0.27">Release notes</a> &nbsp; · &nbsp; <a href="docs/Guide.md">User guide</a> &nbsp; · &nbsp; <a href="LICENSE">MIT License</a></p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="PreviewDark.png">
    <img src="PreviewLight.png" width="840" alt="All shows clips from Notes, Safari, Messages, Mail, Maps and Calendar in one timeline with the newest first">
  </picture>
</p>

## Get started

1. [Download Mac Clip 0.27](https://github.com/TayyabAbbas802/Mac-Clip/releases/download/v0.27/Mac-Clip-0.27-universal.dmg). The same disk image works on Intel and M-series Macs.
2. Open the DMG, drag **Mac Clip** into **Applications**, then launch it from there. Look for the clipboard in your menu bar.
3. Copy two different items. Press **⇧⌘V** to open **All**, select the first item and press **Return**. Switch to your destination and paste with **⌘V**.

> [!IMPORTANT]
> This build is locally signed and has not been notarized by Apple. macOS may block it. Verify the source before opening. If you’re updating, [back up your clips](docs/Guide.md#install-on-intel-or-apple-silicon) first. Scheduled cleanup can run at launch.

<details>
<summary><strong>Prefer Terminal? Download the DMG with one command</strong></summary>

Run this on your Mac to start the download in your default browser. Then follow steps 2 and 3 above.

```sh
open 'https://github.com/TayyabAbbas802/Mac-Clip/releases/download/v0.27/Mac-Clip-0.27-universal.dmg'
```

To verify the file, compare the output below with the [published SHA-256 checksum](https://github.com/TayyabAbbas802/Mac-Clip/releases/download/v0.27/Mac-Clip-0.27-universal.dmg.sha256). Adjust the path if your browser saved it elsewhere.

```sh
shasum -a 256 "$HOME/Downloads/Mac-Clip-0.27-universal.dmg"
```

</details>

## Paste three clips into three fields

Choose items in the order you need them with **⌘J** or the list button. Switch to the form and press **⌘V** once per field. Use **Tab** to move between fields.

![Mac Clip with a name, email and company numbered one to three in the paste queue](docs/paste-queue.png)

```mermaid
flowchart LR
    A["1 · Name<br/>Maya Chen"] -->|Tab| B["2 · Email<br/>maya@example.com"]
    B -->|Tab| C["3 · Company<br/>North Studio"]
    C --> D["Queue empty<br/>Normal paste resumes"]
```

Click the queue count to reorder clips or **Save as Collection**. Select it under **Saved Sequences** to start again. Automatic queue advancement with **⌘V** requires macOS Accessibility access. **Copy Next** works manually.

## Capture a screenshot and paste it

In **Settings → History → Screenshots**, choose what happens when you press **⇧⌘3** or **⇧⌘4**. This changes the screenshot destination system-wide.

```mermaid
flowchart TD
    A["Capture a screenshot"] --> B["Copy Only"]
    A --> C["Copy and Save to Desktop"]
    B --> D["Clipboard"]
    C --> E["Desktop file"]
    E --> F["Mac Clip copies the image"]
    F --> D
    D --> G["Paste the image with ⌘V"]
    D --> H["Select Text in Mac Clip"]
```

**Copy Only** keeps your Desktop clear. **Copy and Save to Desktop** needs Mac Clip running and may require Desktop access. To extract an address or code, click an image in history and choose **Select Text** or **Select Area**. [Screenshot settings and limitations](docs/Guide.md#automatic-screenshot-copying)

## Copy a WhatsApp voice note

![A voice note in the WhatsApp group with playback, duration and Transcribe controls](VoiceNotePreview.png)

1. In **Settings → Audio**, enable **Copy WhatsApp voice notes** and **Star to Copy**.
2. With WhatsApp Desktop in front, star a downloaded voice note. Wait for **Copied**, then paste into an app that accepts audio attachments. The star stays on.
3. For a transcript, choose **Transcribe**. The optional Whisper model downloads once, uses about 190 MB and runs locally. Urdu and Roman Urdu are available.

Mac Clip reads local WhatsApp media metadata and copies a reference to the original file. Deleting the original can break the clip. macOS may ask for access to WhatsApp data. [Voice setup and file compatibility](docs/Guide.md#copy-whatsapp-voice-notes)

## Keyboard shortcuts

| Action | Shortcut |
| --- | --- |
| Open history | **⇧⌘V** |
| Search clips | **⌘F** |
| Copy the selected clip | **Return** |
| Pin or unpin a clip | **⌘P** |
| Create a reusable snippet | **⌘N** |
| Add to or remove from the queue | **⌘J** |
| Save an inline edit | **⌘Return** |
| Undo an eligible deletion | **⌘Z** |
| Open settings | **⌘,** |

## Control what gets saved

History stays in a local, **unencrypted SQLite database**. Mac Clip has no cloud sync. Basic history works without Accessibility or Screen Recording permission.

- **Pause** before copying private data or right-click an app and choose **Exclude Future Copies**. Sensitive text detection can miss secrets.
- **Pin individual clips** to keep them through scheduled cleanup. Pinning an app only moves its sidebar entry.
- **Choose when to clear unpinned history** in Settings. Options include every 24 hours, every 7 days, every month or never.
- **Export a password-protected backup** from Settings → Backup. Deselect **Export pinned clips only** to include unpinned history.

[Storage and privacy](docs/Guide.md#storage-and-privacy) · [Troubleshooting](docs/Guide.md#optional-access-and-troubleshooting) · [Build from source](docs/Guide.md#build-from-source) · [Report an issue](https://github.com/TayyabAbbas802/Mac-Clip/issues)
