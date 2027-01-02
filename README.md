# ClearPath

**Browse Web3. Discover what's out there.**

ClearPath is a web browser that treats Web3 as a first-class part of the internet instead of an add-on.
Type a Web3 name (for example `.eth`, `.sns`, `.arns`, or an Unstoppable Domains name) into the address bar and it opens,
the same way a `.com` does. No extension, no workaround, no account and no wallet needed to look around.

## What it does

- **Opens Web3 names directly.** Supported Web3 names open from the address bar.
- **Shows you what you are on.** A clear label tells you whether a site is ordinary Web2, "Web2.1"
  (dressed up as Web3 but leading back to the ordinary web) or real Web3 (the name lives on a blockchain).
- **Helps you find Web3 sites.** A Directory of Web3 sites to browse, and a search that runs on your own
  device, so your searches are not sent to a search company. Web3 sites you open are listed in your Directory too; that list
  stays on your device, and private windows add nothing.
- **Private by default.** No account, no tracking. Connect a wallet only when you want to.

**We took Google out wherever we could.** There is no Google account or sync in the browser, no Google search built in,
no Google Safe Browsing, no page translation and no usage reports. Some things still use Google's servers: the lists
that check website certificates, and a few features only when you use them, such as installing a wallet or spell check.
The full list is in [Details](#details) at the end.

## Download

All downloads are on the **[latest release](https://github.com/system-optional/clearpath/releases/latest)** page.

| Your device | File to download | Needs |
|---|---|---|
| Windows | the file ending in `-win-x64-setup.exe` | Windows 10 or 11, 64-bit |
| Mac | the file ending in `-mac-arm64.zip` | Apple silicon (M1 or later), macOS 13 or later |
| Linux | **both** `clearpath_…_amd64.deb` and `clearpath-updater_…_all.deb` | Ubuntu 24.04 or later, 64-bit |
| Android | the file ending in `-android-arm64.apk` | Android 10 or later, 64-bit ARM phone or tablet |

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
The licences of the open-source software it is built on are listed inside the app on the **Licenses and credits** page (open **Help**, then **Licenses**).

## Details

**What it asks Google for.** ClearPath keeps its lists of unsafe and trusted website certificates current from Google's
servers, while automatic updates are on. A check sends the list's name, version and checksum, the updater's name, the engine version, random numbers new for each check, and your
kind of device, system and processor. No cookie, no account, nothing about the sites you visit. Google sees your Internet address.

To stop the checks, open ClearPath settings (on the phone it is in the ⋮ menu) and press **Turn off list updates**.
This also stops the updates of the lists that block malware, phishing sites and ads. It is not the switch for new
versions of ClearPath, which is off until you turn it on.

**Features that use Google only when you use them.** On computers: installing a wallet (see below), the spelling
dictionary if you switch spell check on, speech recognition if you let a website use your microphone for it, and signing
in with a passkey from an Android phone. On all devices: secure DNS, if your device already uses Google's DNS or you choose it.

**If the usual download places cannot be reached.** While update checks are on, ClearPath then looks on Arweave, at
clearpath.sns. If GitHub cannot be reached, ClearPath on Windows, Mac and phone looks on Arweave for the signed update notice; the update itself still comes from GitHub.
If ClearPath's own download site cannot be reached, the Linux updater looks on Arweave for the same signed update. Both work only once we have uploaded the update. Not every version is put on Arweave. ClearPath ignores a copy that is not newer than the version you have. The servers asked for that name and the Arweave gateways see
your Internet address.

**Wallets.** Installing a wallet from its publisher goes through Google's download address, and only when you press the button.
Later updates from there are off until you switch them on for that wallet; then ClearPath asks about once a day. Google
sees which wallet and which version you have, the name ClearPath-Index, the main version number of the browser and your Internet address. No cookie, no account.
