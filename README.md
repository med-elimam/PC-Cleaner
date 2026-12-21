<div align="center">

<img src="assets/icon.png" width="96" alt="PC Cleaner icon">

# PC Cleaner

**Free, open-source cleaner for Windows. See what fills your disk, clean it safely, and speed up a slow PC.**

[![Release](https://img.shields.io/github/v/release/med-elimam/PC-Cleaner?label=release&color=2563EB)](https://github.com/med-elimam/PC-Cleaner/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/med-elimam/PC-Cleaner/total?color=2563EB)](https://github.com/med-elimam/PC-Cleaner/releases)
[![Stars](https://img.shields.io/github/stars/med-elimam/PC-Cleaner?color=2563EB)](https://github.com/med-elimam/PC-Cleaner/stargazers)
[![CI](https://github.com/med-elimam/PC-Cleaner/actions/workflows/ci.yml/badge.svg)](https://github.com/med-elimam/PC-Cleaner/actions/workflows/ci.yml)
[![License](https://img.shields.io/github/license/med-elimam/PC-Cleaner?color=2563EB)](LICENSE)

**[Download](https://github.com/med-elimam/PC-Cleaner/releases/latest)** | **[Features](#features)** | **[Safety](#safety)** | **[FAQ](#faq)**

**English** | [العربية](docs/README.ar.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/en-dark-0.png">
  <img src="assets/screenshots/en-light-0.png" width="860" alt="The Clean page, with the size of each item">
</picture>

</div>

## Quick start

1. Download **`PC-Cleaner-Setup.exe`** from the [latest release](https://github.com/med-elimam/PC-Cleaner/releases/latest).
2. Open it. It installs itself and adds a desktop shortcut.
3. Review the list and choose **Clean now**.

Works on 64-bit Windows 10 and 11. One small file, nothing else to install.

> [!NOTE]
> PC Cleaner is new and not code-signed, so Windows does not know it yet.
> - **Microsoft Edge:** next to the download choose **… > Keep**, then the arrow beside **Delete > Keep anyway**.
> - **"Windows protected your PC":** choose **More info > Run anyway**.
> - **"Smart App Control blocked an app":** this Windows 11 feature blocks unsigned programs and has no "run anyway". PC Cleaner cannot run on that PC for now.
>
> You can [check the file](#faq) first, or [build it yourself](#build-from-source).

## Features

| Page | What it does |
| :--- | :--- |
| **Clean** | Temporary files, Windows Update leftovers, browser and app cache, crash reports, the hibernation file and the Recycle Bin |
| **Disk map** | Shows every folder by size, and the 100 largest files on the disk |
| **Memory** | Shows which programs use the most memory and closes the ones you pick, including background programs |
| **Startup** | Chooses which programs start with Windows |
| **Programs** | Lists installed programs by size and opens their uninstallers |

**For developers:** npm, pip, Yarn and Gradle cache, `node_modules` of inactive projects, old editor extensions, local AI models, Android emulators and Docker. You only see the items your computer has.

**Also:** English and Arabic, light and dark, old downloads, and an optional weekly check that opens only when the disk is nearly full.

<details>
<summary><b>More screenshots</b></summary>
<br>

| Disk map | Programs |
| :---: | :---: |
| <img src="assets/screenshots/en-light-1.png" alt="Disk map page"> | <img src="assets/screenshots/en-light-4.png" alt="Programs page"> |

</details>

## Safety

- **You decide.** Nothing is deleted until you review the list and confirm.
- **Personal files are never cleaned automatically.** From the disk map and old downloads they go to the Recycle Bin.
- **Windows and program files are protected.** They cannot be deleted from the disk map, and Windows processes cannot be closed.
- **Passwords and history stay.** Only browser cache is removed, and open programs are skipped.
- **Docker volumes are backed up** before Docker is deleted.
- **No tracking.** No accounts, no ads, no telemetry. The program sends nothing.

> [!IMPORTANT]
> Files removed with **Clean now** do not go to the Recycle Bin. Read the list before you confirm.

## FAQ

<details>
<summary><b>Why does it ask for administrator permission?</b></summary><br>
Windows temporary files, the hibernation file and the fast disk scan need it. It asks once when it opens. On a standard account it opens without permission and asks only for the steps that need it.
</details>

<details>
<summary><b>Will freeing memory make my PC faster?</b></summary><br>
Only for a short time. Programs take back what they need. Closing heavy programs and turning off startup programs helps more, so PC Cleaner does not free memory by default unless it is over 85% full.
</details>

<details>
<summary><b>How can I check the download?</b></summary><br>
Every release is built by GitHub Actions from this repository. Compare the file with <code>SHA256SUMS.txt</code>, or run <code>gh attestation verify PC-Cleaner-Setup.exe -R med-elimam/PC-Cleaner</code>.
</details>

<details>
<summary><b>How do I remove it?</b></summary><br>
Open <b>Settings &gt; Apps</b>, find PC Cleaner and choose Uninstall. Docker backups are kept in your user folder.
</details>

## Build from source

Windows already includes everything needed.

```powershell
git clone https://github.com/med-elimam/PC-Cleaner.git
cd PC-Cleaner
powershell -ExecutionPolicy Bypass -File build.ps1
```

The program is written to `dist\PC-Cleaner-Setup.exe`.

## Contributing

Bug reports, translations and new cleaning rules are welcome. A new language is one file. See [CONTRIBUTING.md](.github/CONTRIBUTING.md).

If PC Cleaner gave you space back, a ⭐ helps other people find it.

## License

[MIT](LICENSE). Powered by [Mohamed Elimam](https://github.com/med-elimam).
