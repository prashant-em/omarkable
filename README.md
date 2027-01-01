<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="branding/dist/mark-white.svg">
    <img src="branding/dist/mark.svg" width="128" alt="The omarkable mark: a folded sheet of paper with a winking terminal face">
  </picture>
</p>
<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="branding/dist/wordmark-white.svg">
    <img src="branding/dist/wordmark.svg" width="320" alt="omarkable">
  </picture>
</p>

<p align="center"><strong>Omarchy on Paper Pro</strong></p>
<p align="center">Project by <a href="https://github.com/peconi">Petar Smilajkov (Peconi)</a> · <a href="https://x.com/peconi">@peconi on X</a><br>
Please also check out <a href="https://1podcastapp.com/go/omarkable">1PodcastApp.com</a> &amp; <a href="https://cloudpropeller.com/?ref=omarkable">CloudPropeller.com</a></p>

omarkable puts an Omarchy-style Linux desktop on your reMarkable Paper Pro: Arch Linux ARM, upstream's Omarchy Shell on a keyboard-first tiling desktop, terminal apps and pen apps, all tuned for the color e-ink screen and the Type Folio keyboard.

**Full mode is a dual boot.** omarkable runs as its own system from the tablet's spare system slot, and the reMarkable OS stays on the other slot with your notebooks, a restart away. **Light mode. Try it: runs as an app on your reMarkable OS.**

> **Fork note:** Untested reMarkable OS versions continue by default with a warning. Compatibility is not verified; OS updates can change the display library.

> **Experimental 3.30.0.121:** Full mode requires `--kernel stock` and the exact fingerprints in `full/stock-bases.txt`. On one Paper Pro, the stock bridge probe and test-pattern calls succeeded, but the visual result was not verified. A full-mode attempt returned to reMarkable OS without a boot acknowledgment; the cause is unknown. This is not upstream support. The stock kernel lacks the extra VPN, loop-device and USB features of the omarkable kernel.

It is an independent, MIT-licensed community project. Home page: [omarkable.org](https://omarkable.org). The latest release is [omarkable 1.0.1215](https://github.com/peconi/omarkable/releases/latest), with kernel [v6.12.49-omk8](https://github.com/peconi/omarkable-kernel/releases/tag/v6.12.49-omk8); what the first release brought: [v1.0 release notes](docs/releases/v1.0.md). A release is a build we publish; its number is the build number, the one the tablet shows (omarkable 1.0.N).

> [!IMPORTANT]
> Turning on Developer Mode erases the tablet once. Sync your notebooks to the reMarkable cloud or export them before you begin. Full mode changes how your tablet starts: read the [Disclaimer](docs/disclaimer.md) and [Recovery](docs/recovery.md) first.

![About this tablet (fastfetch) in color over Kanagawa's Great Wave: the omarkable mark beside the Paper Pro's hardware and software](docs/img/readme/about.jpg)

| The desktop | The app grid |
| --- | --- |
| ![The omarkable desktop in the Kanagawa theme with color on: Omarchy Shell's bar across the top of Hokusai's Great Wave](docs/img/readme/desktop-kanagawa.jpg) | ![The touch app grid: 1Password, About this tablet, Bluetui, Brave, btop++, Document Viewer, DOOM, Files, Impala, KOReader, LocalSend, Mail, Media Viewer, Music, Neovim, Omawrite, Print Settings, Radio Atlas, reMarkable, Settings and more](docs/img/readme/app-grid.png) |

Screenshots taken inside the session on a Paper Pro in full mode, shown the way [omarkable.org](https://omarkable.org) shows them by default: muted toward the Paper Pro's color e-ink, with a faint paper grain. About this tablet and the desktop are in the Kanagawa theme with color on ([Themes](docs/guide/themes.md)); the app grid is drawn in black and white. The captures themselves are as bright as an LCD would show them.

## What you get

| | Full | Light |
| --- | --- | --- |
| Where it runs | Its own system on the tablet's spare system slot | As an app on the reMarkable OS, in `/home/root/omarkable` |
| The reMarkable OS | Stays on the other slot with your notebooks (dual boot) | Keeps running underneath; only its notebook app pauses |
| Back to reMarkable | Go to reMarkable in Settings or Omarchy menu > System, or Ctrl + Alt + the reMarkable key twice on the Type Folio; the tablet restarts | Two taps, or a restart |
| Back to omarkable | Ctrl + Alt + the reMarkable key twice on the Type Folio, or one command from your computer | One command from your computer |
| Sleep | Auto-sleep, the power button and the folio cover | Stays awake until you leave omarkable; the reMarkable OS can then sleep |
| Kernel | omarkable's own, built from reMarkable's source, or reMarkable's | reMarkable's |
| Your files | On the tablet's encrypted data partition, unlocked with its own hardware-held key | In the tablet's encrypted home, beside your notebooks |
| Apps | The full set; the large apps live on the data partition | The full set |

Both modes give you the same desktop, apps, look and PIN lock. The full comparison is in [Light or full](docs/modes.md).

## Requirements

- A reMarkable Paper Pro (the 11.8 inch color model with the Type Folio keyboard). The Paper Pro Move, Paper Pure, reMarkable 1 and reMarkable 2 are not supported.
- reMarkable OS 3.29.1.0 was tested upstream. This fork warns but continues on other versions.
- Developer Mode on the tablet: Settings > General > Paper tablet > Software > Advanced > Developer mode. Turning it on erases the tablet once, so sync your notebooks to the reMarkable cloud first.
- A Mac or a Linux computer with `git`, `ssh`, `curl` and `tar`. macOS has them (it offers to install `git` with Apple's command line tools the first time you run it).
- A USB-C cable that carries data. A charge-only cable will not work, and neither will Apple's USB-C to Lightning cable.
- Wi-Fi on the tablet with internet access, about 5 GB free on the tablet, and at least 30% battery or a charger.

## Quick start

> [!WARNING]
> Turning on Developer Mode erases the tablet once. Back up your notebooks before you turn it on. omarkable comes with no warranty. Read the [Disclaimer](docs/disclaimer.md) and [Recovery](docs/recovery.md) before you install.

### Full mode (dual boot)

1. Get the code and run the installer:

   ```
   git clone https://github.com/prashant-em/omarkable.git
   cd omarkable
   ./install-omarchy-full.sh
   ```

   `./install-omarchy.sh --full` does the same.
2. Connect the tablet with the USB-C cable and wake it. The installer waits up to 3 minutes for it.
3. The first time, the installer creates its own SSH key on this computer, `~/.ssh/omarkable_ed25519` (used only for the tablet; your other keys are not touched), and asks once for the tablet's root password in a hidden prompt to add that key to the tablet. The password is on the tablet under Settings > General > Help > About > Copyrights and licenses. It is never stored, and you are never asked again. If the tablet already trusts another key of yours, `--key FILE` uses that one instead.
4. Full mode builds its system from light mode's, so the installer installs light mode first when it is missing (it downloads Arch Linux ARM once, about 800 MB). Two answers have to be typed; `--yes` never gives them:
   - `OFF` or `KEEP` for the reMarkable OS's automatic updates. `OFF` is recommended: a reMarkable update writes into the slot full mode uses and erases it. `./uninstall-omarchy.sh --full` puts the old setting back.
   - `FULL`, after the installer shows its plan and before anything is written to a slot.
5. The installer builds full mode's system on the tablet (7 minutes on the test tablet; allow up to 30), backs up the spare system slot, writes it, checks it and restarts the tablet. Expected: `ok: full mode answers at 10.11.99.1`, `ok: boot acknowledged: root_b runs omarkable, its error counter is 0 (the slot stays selected)`, then `omarkable full mode is running on root_b.` and the command to log in to full mode:

   ```
   ssh -i ~/.ssh/omarkable_ed25519 -o HostKeyAlias=omarkable-full -o UserKnownHostsFile=~/.ssh/omarkable_known_hosts root@10.11.99.1
   ```

How long it takes, measured on the test tablet after a full uninstall (2026-12-28): from the published base image (the default) 15 minutes with the image already downloaded, 16 with its 1.8 GB download; built on the tablet (`--method tablet`) 29 minutes with the Arch Linux ARM download already on the computer, light mode 16 of them (about 13 with light mode already installed). From then on the tablet starts straight into omarkable (about 26 seconds from a restart to the usable desktop on the test tablet with v1.0's build; [Benchmarks](docs/benchmarks.md) has the earlier, slower median), and the first start opens the first-run questions. If full mode does not start, the tablet goes back to the reMarkable OS by itself and the installer stops with exit code 17: see [Recovery](docs/recovery.md), section 3. How it works: [Full mode](docs/full-mode.md).

### Try it first: light mode

Light mode runs as an app on your reMarkable OS and never changes its system partitions.

1. Run `./install-omarchy-light.sh` in the omarkable folder, with the tablet connected as above. The first time it asks for the root password the same way.
2. Confirm when asked. The installer checks the tablet, downloads Arch Linux ARM once (about 800 MB) and installs. Expected: it ends with `omarkable light mode is installed.` and the command to start it. The first install took about 15 to 18 minutes on the test tablet after the download.
3. Start the desktop:

   ```
   ssh -i ~/.ssh/omarkable_ed25519 -o UserKnownHostsFile=~/.ssh/omarkable_known_hosts root@10.11.99.1 /home/root/omarkable/bin/omarkable start
   ```

   Expected: the reMarkable screen goes away and the omarkable desktop appears within about 5 seconds. The first start opens the first-run questions.

Add `--dry-run` to see what an installer would do without changing anything, and `--help` for every option. Every option, exit code and safety note: [Installing omarkable](docs/install.md). What to do next: [Getting started](docs/guide/getting-started.md).

### Undo

- Leave omarkable without removing it. Light mode: Settings > reMarkable > Go to reMarkable, tap twice, or restart the tablet. Full mode: Go to reMarkable in the power menu (Omarchy menu > System) or in Settings, which restarts the tablet into the reMarkable OS.
- Remove it with the uninstaller. Every step asks you to type a word first:

  ```
  ./uninstall-omarchy.sh --all --dry-run   # show the plan, change nothing
  ./uninstall-omarchy.sh --light           # light mode (type REMOVE)
  ./uninstall-omarchy.sh --full            # full mode (type reMarkable if it runs, then RESTORE root_b)
  ./uninstall-omarchy.sh --all             # both
  ```

  Expected for `--all`: `omarkable is removed from the tablet: the reMarkable OS is on both slots, AutoUpdate is back as it was, /home/root/omarkable is gone.` Full mode's slot gets back exactly the reMarkable release it held before, checked by sha256. Running it again says there is nothing to remove.
- If something goes wrong: [Recovery](docs/recovery.md).

## Status

Works, tested on a Paper Pro with reMarkable OS 3.29.1.0:

- Full mode on the spare slot: install and uninstall from a Mac or a Linux computer, booting into the Omarchy Shell desktop, back to reMarkable and back to omarkable again. The whole round trip (remove everything, a fresh light install, a full install) passed on 2026-12-25.
- Full mode on omarkable's own kernel, built from reMarkable's published source: switching to it and back to reMarkable's, from either side, was verified on 2026-12-25. New installs start omarkable's kernel by default (release v6.12.49-omk8, downloaded from its public GitHub release); reMarkable's kernel stays a choice (`--kernel stock`). A tablet on an older omarkable kernel moves to it with `omarkable update --kernel` ([Updates](docs/guide/updates.md#a-new-kernel)).
- Full mode's home and its large apps on the reMarkable's encrypted data partition, opened at every start with the tablet's own hardware-held key, so full mode has the same apps as light mode (Brave, 1Password, Codex and the compiler included).
- Back to omarkable from the reMarkable OS with the Type Folio (Ctrl + Alt + the reMarkable key, twice), into full mode. The launcher starts with every start of the reMarkable OS; tested with the key presses injected into the keyboard's input, also across a restart of the reMarkable side.
- The Omarchy Shell desktop on the panel in full mode: the bar with Omarchy's dropdown panels (battery and power profiles, calendar, weather, LocalSend, front light, refresh level, color), the Omarchy menu, the touch app grid, Settings (Display & power, Network, General), the power menu with confirmations, the PIN lock, the first-run questions and eight e-ink themes, each in a paper and a color variant. Interface size Medium by default.
- The e-ink bridge: fast black and white updates while you type, a gray cleanup when the screen is idle, a full refresh on demand, three refresh levels, color where you tick it (status bar, wallpaper, color apps; a key typed over a color wallpaper stays fast), and a pen mode that draws ink as solid lines while you write.
- Pen and finger gestures (menus, app grid, workspaces, a Window menu, right-click), the on-screen keyboard for text fields, palm rejection and auto-rotation, tested on the panel in full mode with synthetic touches and pen strokes.
- Charging in full mode on kernel v6.12.49-omk8: asleep on a 15 W charger about 1.4 A goes into the battery instead of 9 mA (64 % to 77 % in a 15-minute sleep), and Battery care (Settings > Display & power > Charging: Full by default, with an Overnight hold at 80 %, or Limit to 80 % or 90 %) holds the battery flat while the charger runs the tablet. The Marker charges in its holder the way the reMarkable OS charges it, up to 80 % (95 % on a charger) and at most 30 minutes at a time: [Display and power](docs/guide/display-and-power.md).
- The screen and the on-screen keyboard, on by default for new installs: a menu, a window or a page is drawn once in its final gray or color, the full refresh that clears ghosting comes right after a change you made, never while you read, and Xournal++ draws ink under the pen at once; the keyboard has black keys, Super and shortcut keys, accents on a held letter, and lies over the page in KOReader, Xournal++ and the viewer. An updated tablet keeps its own settings and installs the keyboard's program by itself; [six switches](docs/guide/display-and-power.md#developer-switches) turn the new keyboard on.
- Power profiles, and sleep in full mode: auto-sleep (5, 15, 30, 45 or 60 minutes, or Never; 30 by default), the power button and the folio cover (so far only a timed sleep and wake was tested).
- The tablet as a USB drive (full mode on omarkable's kernel, Settings > USB): a Mac mounted it and wrote to it, and the tablet went back to its network link by itself after 120 seconds.
- reMarkable sync: pairing with a real reMarkable account, a copy of the library as PDFs, uploads, and new pages and strokes written into a notebook.
- The Type Folio keyboard, with Mac or PC shortcut styles.
- Wi-Fi in Settings > Network, and the front light, battery and pen battery in the bar.
- Wake on LAN in full mode (Settings > Network, off by default): on omarkable's kernel v6.12.49-omk4 a magic packet from another computer woke the sleeping tablet 3 times out of 3, within about a second of the packet, and SSH answered 5.6 s after it; a network connection (an SSH attempt) wakes it too. On reMarkable's kernel only a network connection does.
- Printing in full mode (Settings > Network > Printers): the tablet found two network printers, both appeared in an app's Print dialog, and a test job went through CUPS's driverless path to a test printer.
- LocalSend: sending and receiving files with phones and computers.
- Signal and WhatsApp tiles, up to the QR code your phone scans.
- Updates in full mode: an update sent from a computer over Wi-Fi (`./install-omarchy.sh --update`) installed by the tablet's own updater, and a rollback and back (`omarkable update --rollback`). The tablet's own check (`omarkable update`, Omarchy menu > Update > omarkable) pulls from this repository, public from v1.0 on.
- Light mode: install, rerun and uninstall from a Mac or a Linux computer. A light-mode session with this release's desktop ran on the panel on 2026-12-25; what light mode does differently (palm rejection set up for the session, Settings rows it leaves out, the reMarkable OS's power settings given back) is covered by tests on a computer.
- The default apps, each opened on the panel alone and tiled two and three across: [Apps](docs/guide/apps.md), [App audit](docs/app-audit.md).

In progress:

- Touch, pen and gestures by hand. Synthetic taps land within 1 pixel; tests with a real finger and the real pen are next.
- Light mode on the panel for this release's new parts: themes, gestures, palm rejection and the light-mode Settings were checked on the panel in full mode only.
- Pairing a Bluetooth keyboard or mouse: in full mode the radio comes up at every start and finds devices nearby, but pairing one has not been tried on a tablet yet ([Bluetooth](docs/guide/bluetooth.md)).
- Starting light mode from the reMarkable screen (today it takes one SSH command).
- The bar's Wi-Fi panel (full mode) on the tablet: tried in the session simulator against a stand-in for the tablet's Wi-Fi.
- A page printed on a real printer.
- Battery life with the cable unplugged, and waking by the power button or the cover tried by a person. Going to sleep can take 2 to 4 automatic attempts, because the screen's power chip refuses the first.
- VPN: Tailscale turns on from the bar and signs in with a QR code; full mode on omarkable's kernel runs it on the TUN device (IPv4 only inside the tailnet), reMarkable's kernel in userspace mode. Traffic through it, WireGuard and other VPNs are not yet tested.
- Linking Signal and WhatsApp with a real phone, the USB drive with a Windows or Linux computer, and the reMarkable software opening a notebook omarkable wrote on.
- Encrypting full mode's system slot (your files there already are).
- Updates in light mode on the panel, and the tablet's own check against the public repository.

## How it works

omarkable runs Arch Linux ARM on the tablet. A headless sway compositor draws an Omarchy-style desktop with upstream's Omarchy Shell, all in software: reMarkable's kernel keeps the tablet's GPU switched off, and with omarkable's own kernel the GPU works but measured slower than software for this e-ink screen. A small bridge program then copies every change onto the e-ink panel through reMarkable's own display engine, picking a fast black and white refresh while you type and a cleaner gray one when the screen is idle. That engine is read from your own tablet, never shipped. Light mode runs the Arch root beside the stock reMarkable OS, in `/home/root/omarkable`; full mode starts it from the tablet's spare system slot and keeps reMarkable on the other one. Nothing of reMarkable's is in this repository or in any download: the display engine, waveforms, stock kernel and firmware stay on your tablet.

## Documentation

- User guides: [Installing, step by step](docs/guide/install-step-by-step.md), [Getting started](docs/guide/getting-started.md), [Keyboard shortcuts](docs/guide/keyboard.md), [Pen and touch](docs/guide/pen-and-touch.md), [Display and power](docs/guide/display-and-power.md), [Network](docs/guide/network.md), [Updates](docs/guide/updates.md), [Printing](docs/guide/printing.md), [Themes](docs/guide/themes.md), [Apps](docs/guide/apps.md), [reMarkable sync](docs/guide/remarkable-sync.md), [LocalSend](docs/guide/localsend.md), [Tailscale](docs/guide/tailscale.md), [USB modes](docs/guide/usb.md), [Bluetooth](docs/guide/bluetooth.md), [Troubleshooting](docs/guide/troubleshooting.md).
- Commands: [every command omarkable adds](docs/commands.md), on the tablet and on your computer, with where it runs and its own `--help` text.
- Found a problem? [Report it](docs/guide/troubleshooting.md#report-a-problem).
- Every document, with one line each: [docs/README.md](docs/README.md).

## Contributing

Pull requests and bug reports are welcome! [CONTRIBUTING.md](CONTRIBUTING.md) explains how to get started, with or without a tablet.

### Testing new versions on your own tablet

Testing a new version on your own Paper Pro means installing it again and again. `tools/dev/devstate.sh` saves your Bluetooth pairings, Wi-Fi networks, reMarkable cloud pairing and files to your computer (never into the repository) and puts them back after a test install, so you do not pair and add everything each time: [Keep your pairings between test installs](docs/development.md#keep-your-pairings-between-test-installs).

Found a bug? See [Report a problem](docs/guide/troubleshooting.md#report-a-problem) and [open a GitHub issue](https://github.com/peconi/omarkable/issues).

The [kernel](https://github.com/peconi/omarkable-kernel) and [website](https://github.com/peconi/omarkable-web) have their own repositories.

## Credits

omarkable stands on a lot of other people's work:

- [Omarchy](https://github.com/omacom/omarchy): the desktop this is all about. omarkable runs upstream's Omarchy Shell and packages from its aarch64 repository, follows its key bindings, and uses its logo with attribution.
- [Omarchy A](https://github.com/OrchardLinux/omarchy-a) from Orchard Linux, and [Omamobile](https://github.com/omamobile/omamobile): Omarchy ports whose low-memory settings and ways of tracking upstream showed the way.
- [Arch Linux ARM](https://archlinuxarm.org): the base system.
- quill and rmpp-display-notes: what is known about the Paper Pro's display engine.
- The Paper Pro homebrew projects, among them [reMarkable-Android](https://github.com/chalidm/reMarkable-Android), [android-on-remarkable-paper-pro](https://github.com/MaximeRivest/android-on-remarkable-paper-pro), [chiappa](https://github.com/gitman-101111/chiappa) and [remarkable-nixos](https://github.com/gitman-101111/remarkable-nixos), xovi and AppLoad: safe slot-switching patterns and many hard-won facts about the tablet.
- [KOReader](https://github.com/koreader/koreader), [Xournal++](https://github.com/xournalpp/xournalpp) and [LocalSend](https://github.com/localsend/localsend): reading, pen notes and file sharing.
- [Standard Ebooks](https://standardebooks.org): the public-domain classics in KOReader's starter library, downloaded at install time and dedicated to the public domain under CC0 1.0, and the catalog KOReader browses for more.
- [eBible.org](https://ebible.org): the King James Bible in KOReader's starter library (the public-domain 1769 text), downloaded at install time.
- sway, wlroots, foot, and every project in the default app set.

## Built the way reMarkable made possible

reMarkable built Developer Mode into the Paper Pro. It gives you root access over SSH, with the password in the tablet's Settings. The installer needs no other access. It is not a jailbreak. omarkable uses no exploit and never modifies the bootloaders, fuses or secure-boot state.

This repository and all omarkable downloads contain no reMarkable files or binaries and none of reMarkable's proprietary code, decompiled or otherwise. Our bridge loads reMarkable's display engine already on your tablet and uses its internal interface. The engine never leaves your tablet.

Full mode installs omarkable in the tablet's spare A/B slot. The reMarkable OS stays on the other slot, a restart away. We build our kernel from the Linux kernel source reMarkable publishes under GPL-2.0.

Thank you, reMarkable, for letting owners choose what runs on the Paper Pro instead of locking it down.

## Disclaimer

**omarkable comes "as is" with no warranty of any kind. You use it at your own risk. The omarkable contributors are not responsible for a tablet that no longer starts, damage to your tablet, lost notebooks or other data, any effect on your tablet's warranty or on support from reMarkable, or any other loss caused by using omarkable. Most problems can be undone, but recovery is not guaranteed. Back up your notebooks before you turn on Developer Mode or install omarkable.**

Read the [full disclaimer](docs/disclaimer.md) and the [MIT License](LICENSE).

omarkable is an independent community project. It is not affiliated with, endorsed by or sponsored by reMarkable AS, the Omarchy project or the Omacom Foundation.

reMarkable and Paper Pro are trademarks of reMarkable AS. Omarchy is a trademark of its owners and is used here with attribution. Other names are trademarks of their respective owners.

## Credits

Developed and ported to the reMarkable Paper Pro by [Petar Smilajkov (Peconi)](https://github.com/peconi).

Made possible by [Cloud Propeller](https://cloudpropeller.com/?ref=omarkable), where I work, and [1PodcastApp](https://1podcastapp.com/go/omarkable), my podcast app.

As a courtesy, please keep the [NOTICE](NOTICE) and its credits when forking or redistributing omarkable.

## License

MIT, see [LICENSE](LICENSE) and [NOTICE](NOTICE). The apps omarkable installs come from their own sources under their own licenses.

These separate programs are downloaded from their own releases when you install, checked by SHA-256 and run unmodified; none is part of this repository: [KOReader](https://github.com/koreader/koreader) (AGPL-3.0), [gurk](https://github.com/boxdot/gurk-rs) for Signal (AGPL-3.0), [rmapi](https://github.com/ddvk/rmapi) for reMarkable sync (AGPL-3.0) and the [LocalSend](https://github.com/localsend/localsend) CLI (Apache-2.0). Two more are built by omarkable from their unmodified upstream source and published, each with that source, on this repository's releases: [Chocolate Doom](https://github.com/chocolate-doom/chocolate-doom) 3.1.1 (GPL-2.0-or-later, release `chocolate-doom-3.1.1`, `apps/doom/build.sh`) and [discordo](https://github.com/ayn2op/discordo) for Discord (GPL-3.0, release `discordo-2026.11.17-976d758`, `apps/discord/build.sh`).
