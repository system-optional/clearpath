# ClearPath

**Browse Web3. Discover what's out there.**

ClearPath is a web browser that treats Web3 as a first-class part of the internet instead of an add-on.
Type a Web3 name (for example `.eth`, `.sns`, `.arns`, or an Unstoppable Domains name) into the address bar and it opens,
the same way a `.com` does. No extension, no workaround, no account and no wallet needed to look around.

**First release.** A few rough edges are known and will be fixed in updates soon.

## What it does

- **Opens Web3 names directly.** Supported Web3 names open from the address bar.
- **Shows you what you are on.** A clear label tells you whether a site is ordinary Web2, "Web2.1"
  (dressed up as Web3 but leading back to the ordinary web) or real Web3 (the name lives on a blockchain).
- **Helps you find Web3 sites.** A Directory of Web3 sites to browse, and a search that runs on your own
  device, so your searches are not sent to a search company.
- **Private by default.** No account, no tracking. Connect a wallet only when you want to.

**We took Google out wherever we could.** There is no Google account or sync in the browser, no Google search built in,
no Google Safe Browsing, no page translation and no usage reports. Some things still come from Google's servers: the lists
that check website certificates, a wallet you choose to install (and its updates, if you switch them on), and a spelling
dictionary if you switch spell check on. [Details](#details) are at the end.

## Download

All downloads are on the **[latest release](https://github.com/system-optional/clearpath/releases/latest)** page.

| Your device | File to download | Needs |
|---|---|---|
| Windows | the file ending in `-win-x64-setup.exe` | Windows 10 or 11, 64-bit |
| Mac | the file ending in `-mac-arm64.zip` | Apple silicon (M1 or later), macOS 13 or later |
| Linux | **both** `clearpath_…_amd64.deb` and `clearpath-updater_…_all.deb` | Ubuntu 24.04 or later, 64-bit |
| Android | the file ending in `-android-arm64.apk` | 64-bit ARM phone or tablet |

Next to every file is a check file with the same name ending in `.sha256`. Download it into the same folder
(see "Check your download" below).

## Install

**Windows:** run the setup file. Windows will say "Unknown publisher" (ClearPath does not pay for a
code-signing certificate). Choose **More info**, check the file name starts with `ClearPath-`, then **Run anyway**.

**Mac:** open the `.zip` and drag **ClearPath** into **Applications**. The first time, macOS blocks it
(ClearPath does not pay Apple to sign it). Click **Done**, then open **System Settings → Privacy & Security**,
find the message about ClearPath and click **Open Anyway**.

**Linux:** put both `.deb` files in one folder, open a Terminal in that folder and run:

```
sudo apt install ./clearpath_*_amd64.deb ./clearpath-updater_*_all.deb
```

Then start ClearPath from your applications.

**Android:** download the `.apk` on your phone and open it. Allow your browser to "install unknown apps"
when Android asks, then tap **Install**. ClearPath is not available in any app store.

## Check your download

Each `.sha256` file holds the file's fingerprint. To check it, open a terminal in the download folder:

- Linux: `sha256sum -c <file>.sha256` (it must print `OK`)
- Mac: `shasum -a 256 -c <file>.sha256` (it must print `OK`)
- Windows (PowerShell): `Get-FileHash <file> -Algorithm SHA256`, then compare with the first part of the `.sha256` file

## Help

Inside ClearPath, open **Help** from the menu. The **Getting started** walk-through explains the basics.
To report a problem, use [Issues](https://github.com/system-optional/clearpath/issues).

## Licence

ClearPath's own code is published in this repository under the licence in `LICENSE`.
The licences of the open-source software it is built on are listed inside the app on the **Licences** page (open **Help**, then **Licences**).

## Details

ClearPath asks Google for the lists it uses to check website certificates. Each time, Google learns your exact system version. After the first time it also learns the days you first and last asked, a random number from last time, and a group name Google gave your copy.

**What it asks Google for.** ClearPath keeps its lists of unsafe and trusted website certificates current from Google's
servers, while the automatic updates of its safety lists are on. They start after a notice at first run.

To stop them, open Settings (on the phone: ⋮ menu, then ClearPath settings) and press **Turn off automatic updates**.
This also stops the updates of the lists that block malware, phishing sites and ads. It is not the switch for new
versions of ClearPath, which is off until you turn it on.

Each check sends:

- which list it wants, and which copy of it you have (its version and a fingerprint of the file, called a checksum);
- the version of the browser engine;
- your kind of system and processor, and the exact version of the system;
- random numbers made up new for each check;
- from the second check on: the days of your first and last check, a random value made at the last check, and the
  update group Google's server put your copy in.

No cookie, no account, nothing about the sites you visit. Google sees your Internet address.

**Wallets.** Installing a wallet from its publisher goes through Google's download address, and only when you press the button.
Later updates from there are off until you switch them on for that wallet; then ClearPath asks about once a day. Google
sees which wallet and which version you have, the main version number of the browser and your Internet address. No cookie, no account.
