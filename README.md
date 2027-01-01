# SwipeSortTool

Sort any folder on your Mac one file at a time with a swipe, and find duplicate files.

Go through a folder card by card. Keep what matters, send the rest to the Trash, and set aside anything you're not sure about.

- **Swipe to decide:** right to keep, left to move to the Trash, up to decide later, down to move to a folder. Works with the trackpad, Magic Mouse, arrow keys or the buttons under the card.
- **File as you go:** pin up to nine folders under the card and send files to them with the keys 1 to 9, a click, or a swipe down for the one you used last. A file already there with the same name is never replaced.
- **Several at once:** from any card, list the files like it, such as all installers or everything in the same folder, and keep, move or trash them together. One undo takes it all back.
- **Rename on the card:** press Return or click the name, type a new one and carry on. The extension stays as it is, and undo brings the old name back.
- **Stop any time:** open a folder again and it shows only what's left: files you haven't reached, set aside for later, or added since.
- **Only the old stuff:** show only files older than a month, six months or up to two years.
- **Empty folders:** find the ones sorting leaves behind and move them to the Trash together. They can be put back too.
- **See what you're sorting:** live previews of images, video, audio, PDFs and text, with Quick Look for everything else.
- **Find duplicates:** files are matched by their contents, not their names.
- **Nothing is lost:** undo any decision, and removed files go to the Trash and stay listed in the Trash panel, so you can put them back until you empty it. Empty Trash (⇧⌘⌫) deletes only the files listed there, after asking.
- **Private:** everything happens on your Mac. The only time it goes online is to check for updates.

Requires macOS 26 or later.

## Install

1. Download the latest **SwipeSortTool-x.y.z.dmg** from [Releases](https://github.com/cojonesnaut/SwipeSortTool/releases/latest).
2. Open it and drag **SwipeSortTool** into **Applications**.
3. Remove the quarantine flag (see below), then open the app.

### "SwipeSortTool can't be opened" or "is damaged"

SwipeSortTool isn't signed with an Apple Developer ID, so macOS quarantines it when you download it and blocks it the first time you open it. To allow it, run this in Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/SwipeSortTool.app
```

If you put the app somewhere else, use that path instead. You can also run the helper script in this repository, which does the same:

```bash
bash scripts/remove-quarantine.sh /Applications/SwipeSortTool.app
```

Or, without Terminal: open the app once, then go to **System Settings › Privacy & Security** and click **Open Anyway** next to the message about SwipeSortTool.

You only need to do this once. Updates installed from inside the app aren't quarantined.

## Updates

SwipeSortTool updates itself with [Sparkle](https://sparkle-project.org). Choose **SwipeSortTool › Check for Updates…**, or turn on automatic checks in **Settings › About**. Updates are signed, and the app installs only updates signed with the project's key.

## Build from source

Open `SwipeSortTool.xcodeproj` in Xcode 27 or later and run the **SwipeSortTool** scheme. Xcode fetches Sparkle through Swift Package Manager.

To make a release, see [RELEASING.md](RELEASING.md).

## License

SwipeSortTool is free software: you can redistribute it and/or modify it under the terms of the [GNU General Public License v3.0](LICENSE) as published by the Free Software Foundation.

It is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the [LICENSE](LICENSE) for details.

Third-party software included in the app is listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
