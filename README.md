<p align="center">
  <img src="assets/banner.png" alt="NotchPDF: Hover. Drop. Done." width="100%">
</p>

<h1 align="center">NotchPDF</h1>

<p align="center">
  PDF tools that live in your MacBook's notch.<br>
  Hover or drag a file to the notch, and it opens like the iPhone's Dynamic Island.
</p>

<p align="center">
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-0A63E8">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-5-0A63E8">
  <img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-0A63E8">
</p>

---

## What it does

Five tools, one notch. No Finder, no websites, no uploading files anywhere.

| Tool | What it does |
| --- | --- |
| **Split PDF** | Pull out a page range (like pages 3 to 5), pick individual pages, or split every N pages |
| **Merge PDFs** | Combine several PDFs (and images) into one, in the order you choose |
| **Compress PDF** | Make a PDF smaller right away |
| **Compress under 2 MB** | Keeps shrinking until the PDF is under 2 MB, for upload forms with size limits |
| **JPG to PDF** | Turn photos into a PDF, one page per image, or one PDF for each |

<p align="center">
  <img src="docs/images/tools.png" alt="The five tools in the island" width="80%">
</p>

Your files never leave your Mac. The app has no networking code at all. Results are saved next to the original file, and the original is never changed.

## How it works

<p align="center">
  <img src="docs/images/how-it-works.png" alt="Hover, drop, done" width="90%">
</p>

You can open the island two ways:

1. **Hover:** move your mouse up to the notch and rest it there for a moment.
2. **Drag:** grab a file anywhere (a Chrome download, the Desktop, Finder) and drag it toward the notch.

Then drop the file on a tool. Or tap a file in the **Recent downloads** row and then tap a tool. Move your mouse away and the island folds back into the notch.

<p align="center">
  <img src="docs/images/drag-from-downloads.png" alt="Drag straight from your browser's downloads" width="80%">
</p>

<p align="center">
  <img src="docs/images/recent-downloads.png" alt="Tap a recent download, then a tool" width="80%">
</p>

## Install

You build it once on your own Mac. It takes about two minutes, and because you build it yourself, macOS shows no security warning.

<p align="center">
  <img src="docs/images/setup.png" alt="Set up in three steps" width="90%">
</p>

1. **Download** this project: click the green **Code** button, then **Download ZIP**, and unzip it. (Or run `git clone`.)
2. **Open Terminal** (press `Cmd + Space`, type "Terminal", press Enter).
3. Type `bash ` (with a space after it), drag the file **build.sh** from the folder into the Terminal window, and press Enter.
4. If macOS says developer tools are missing, click **Install**, wait until it finishes, and run step 3 again. These tools are free from Apple.
5. When you see **Done!**, NotchPDF is running. Look for the small icon in your menu bar.

The first time it reads or saves in Desktop, Documents or Downloads, macOS asks for permission. Click **Allow**. The Recent downloads row needs it.

**Requirements:** a MacBook with a notch, macOS 13 (Ventura) or newer.

## The tools in detail

<p align="center">
  <img src="docs/images/split.png" alt="Split PDF" width="80%">
</p>

**Split PDF** asks which pages you want:
- *Page range:* from page 3 to page 5
- *Pick pages:* `1-3, 5, 8-10`
- *Every N pages:* a new file for every N pages

<p align="center">
  <img src="docs/images/merge.png" alt="Merge PDFs" width="80%">
</p>

**Merge PDFs:** choose two or more PDFs (images work too), reorder them with the arrows, and click **Merge**. You can keep dropping more files in.

<p align="center">
  <img src="docs/images/compress.png" alt="Compress" width="80%">
</p>

**Compress** shows the size before and after. It keeps text selectable when it can. If it has to turn pages into pictures to get small enough (often the case for hard 2 MB targets on big scans), it tells you the text is no longer selectable.

<p align="center">
  <img src="docs/images/jpg-to-pdf.png" alt="JPG to PDF" width="80%">
</p>

**JPG to PDF** makes one PDF with a page for every image, or a separate PDF for each one.

## The menu bar icon

<p align="center">
  <img src="docs/images/menu-bar.png" alt="Menu bar" width="80%">
</p>

The menu bar icon gives you the same tools as a normal file chooser, plus **Open at login**, **Troubleshoot...** and **Quit**. *Troubleshoot...* shows what the app is seeing (clicks, mouse moves and what a drag carried), which helps when you report a bug.

## If macOS blocks the app

If you ever get the app from somewhere else (instead of building it yourself), macOS may block it. That's normal for free apps outside the App Store.

<p align="center">
  <img src="docs/images/open-anyway.png" alt="Blocked by macOS? Use Open Anyway in Privacy and Security" width="80%">
</p>

Open **System Settings > Privacy & Security**, scroll to **Security**, and click **Open Anyway** next to NotchPDF. Or run this in Terminal and open the app again:

```bash
xattr -cr /Applications/NotchPDF.app
```

## Good to know

- Password-protected PDFs must be unlocked first.
- If the island doesn't open, use **Troubleshoot...** from the menu bar icon and include what it shows in your bug report.
- To update, download the new version and run `build.sh` again. It replaces the old copy.
- To uninstall, quit NotchPDF from the menu bar icon and drag `NotchPDF.app` from Applications to the Trash.

## Found a bug or have an idea?

Open an [issue](../../issues) and say what happened. Pull requests are welcome.

## License

[MIT](LICENSE). Free to use, change and share.
