<p align="center">
  <img src="docs/icon.png" alt="Denylist app icon" width="128" height="128">
</p>

<h1 align="center">Denylist</h1>

<p align="center">
  <strong>A native macOS app that puts your <a href="https://nextdns.io">NextDNS</a> controls right in your menu bar.</strong>
</p>

<p align="center">
  Block websites you don't want, allow the ones you trust, switch off whole apps like TikTok or YouTube with one click, and see which devices are using your profile, all from your menu bar or a regular window.
</p>

<img src="docs/screenshot.png" alt="Denylist app screenshot" width="100%">

---

## Features

<table>
  <tr>
    <td align="center" width="56">⭐</td>
    <td><b>Domain groups</b><br>Sort your blocked domains into groups such as "Social", "Shopping" or "Ads", and switch a whole group on or off with one click.</td>
  </tr>
  <tr>
    <td align="center" width="56">📝</td>
    <td><b>Notes on domains and groups</b><br>Add a short note to any domain or group so you remember <i>why</i> you blocked it. Groups and notes are saved only on your Mac and never sent anywhere.</td>
  </tr>
  <tr>
    <td align="center" width="56">🗑️</td>
    <td><b>Trash with undo</b><br>Deleted domains wait in the Trash, so you can restore one if you change your mind. You choose how long they stay: 1 day, 1 week or 1 month. Drag a domain onto the Trash button to delete it.</td>
  </tr>
  <tr>
    <td align="center" width="56">🚫</td>
    <td><b>Deny List</b><br>Block any website on every device that uses your profile. Add one domain or paste many, search, and switch blocks on or off.</td>
  </tr>
  <tr>
    <td align="center" width="56">✅</td>
    <td><b>Allow List</b><br>Keep trusted sites working. Domains here are never blocked, even if another rule would block them.</td>
  </tr>
  <tr>
    <td align="center" width="56">✋</td>
    <td><b>Block</b><br>One-click blocking of popular apps and services (YouTube, TikTok, Netflix, Discord and dozens more) and whole categories such as gambling or social media. Set "recreation time" hours when blocked items are let through.</td>
  </tr>
  <tr>
    <td align="center" width="56">🛡️</td>
    <td><b>Control & Security</b><br>Simple switches for SafeSearch, threat and malware protection, tracker and ad blocking, device telemetry blocking, and blocking of whole domain endings such as <code>.zip</code>.</td>
  </tr>
  <tr>
    <td align="center" width="56">💻</td>
    <td><b>Devices</b><br>See which devices used your profile, how many requests each made and how many were blocked, over any time frame from 30 minutes to 3 months.</td>
  </tr>
  <tr>
    <td align="center" width="56">👤</td>
    <td><b>Profiles</b><br>Switch between, create or delete your NextDNS profiles.</td>
  </tr>
  <tr>
    <td align="center" width="56">🍎</td>
    <td><b>Made for the Mac</b><br>Use it as a menu bar app or a regular window, open it from anywhere with your own keyboard shortcut, have it start at login, and get a quiet heads-up when a new version is out. It keeps a saved copy of your lists, so you still see them when you are offline.</td>
  </tr>
</table>

---

## Privacy and security

Denylist is built to do as little as possible with your data.

- Your API key stays **on your Mac**, inside the app's sandbox.
- The app talks to **`api.nextdns.io`** to manage your profile, and to **GitHub** once a day to look for a newer version. That check only reads the public latest-release number, sends nothing about you, and can be switched off in Settings.
- **No analytics, no tracking, no ads, no accounts.**
- Notes, groups and the Trash are stored only on your Mac, along with a saved copy of your Deny and Allow lists for offline use.
- The app runs in the macOS **App Sandbox** and makes outgoing connections only.

> **A quick note from the developer:** Denylist was built with the help of AI, originally just for my own use. I thought it might be useful to others too, so I took care to keep it clean and privacy-friendly and released it as open source on GitHub. I hope you enjoy it, but please use it at your own risk.

---

## Requirements

- A Mac running **macOS 26 or later**
- A free [NextDNS](https://nextdns.io) account
- **NextDNS already set up on your device.** Install the official NextDNS app (or configure NextDNS on your device or router) so that your internet traffic actually goes through NextDNS
- Your NextDNS **API key**: sign in at [my.nextdns.io/account](https://my.nextdns.io/account) and copy it from the bottom of the page

> **Denylist does not replace the NextDNS app.** The NextDNS app is what turns the protection on for your device. Denylist is a companion that only manages your NextDNS settings. It gives you controls the official app doesn't offer, such as a Deny List with groups and notes, one-click blocking of apps, recreation-time schedules and a per-device activity view. Think of it as a remote control: NextDNS does the filtering, Denylist changes the rules.

---

## How to install on macOS

1. Download the latest `Denylist.app` (or the zip containing it) from the [Releases](../../releases) page. Unzip it if needed.
2. Drag **Denylist.app** into your **Applications** folder.
3. Open **Terminal** and run this command to remove the download quarantine flag:

   ```bash
   xattr -cr /Applications/Denylist.app
   ```

4. Open Denylist from your Applications folder. On the welcome screen, choose how you want to use it, paste your API key and click **Continue**.

> **Why is this step needed?** Apple requires a $99/year developer certificate to "notarise" apps. Denylist is free and independent, so it skips that. The warning is Apple's way of flagging uncertified apps, not a sign that anything is wrong.

---

## License

Denylist's source code is released under the [MIT License](LICENSE). You are free to use, modify and share it, as long as the copyright notice stays with it. The software comes with no warranty.

The MIT License covers **only the code and original artwork of this project**. It does **not** cover the third-party names and logos described below.

---

## Disclaimer and trademarks

Denylist is an independent, free and non-commercial project. It is not affiliated with, endorsed by, sponsored by, or connected to NextDNS, Inc. or to any of the companies named below.

**Third-party names and logos.** The Block tab shows the names and logos of well-known apps and services (for example YouTube, Netflix, TikTok, Discord and Spotify) so you can recognise what you are blocking. All of these names, logos and brands are trademarks or registered trademarks of their respective owners, and all rights in them stay with those owners.

- They are used only to identify the service being blocked, in the same way any DNS or parental-control tool does. No endorsement or partnership is implied.
- They are **not** part of Denylist's MIT-licensed work and come with no license from this project. If you fork or redistribute Denylist, you are responsible for making sure your own use of those logos is allowed.
- "NextDNS" is a trademark of NextDNS, Inc.

**Removal requests.** If you own a name or logo shown here and would like it changed or removed, please open an issue on this repository and it will be taken out promptly.
