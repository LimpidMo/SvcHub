<div align="center">
<img src="docs/public/images/icon.png" width="150" alt="Icon"/>
<h1>SvcHub</h1>
  
  <p>
    <b>Turn your phone into a small NAS. Run services on a bare kernel without containers. SvcHub starts them on boot, keeps them alive and updates them.</b>
  </p>
  <p>
    <b>One module runs several services, so you do not need one module per service. If SvcHub is useful to you, give the repo a star.</b>
  </p>

  <p>
    <a href="https://developer.android.com">
      <img src="https://img.shields.io/badge/Platform-Android-green?style=flat-square&logo=android" alt="Platform" /></a>
    <a href="https://www.gnu.org/software/bash/">
      <img src="https://img.shields.io/badge/Language-Shell-green?style=flat-square&logo=gnubash&logoColor=white" alt="Shell" />
    </a>
    <a href="https://kernelsu.org">
      <img src="https://img.shields.io/badge/Root-KernelSU%20/%20Magisk%20/%20Apatch-blue?style=flat-square" alt="Root" />
    </a>
    <a href="https://github.com/LimpidMo/SvcHub/blob/master/LICENSE">
      <img src="https://img.shields.io/badge/License-GPL--3.0-blue?style=flat-square" alt="License" />
    </a>
    <a href="https://t.me/mkbkhouse">
      <img src="https://img.shields.io/badge/Telegram-mkbkhouse-blue?style=flat-square&logo=telegram" alt="Telegram" />
    </a>
    <a href="https://github.com/LimpidMo/SvcHub/releases">
      <img src="https://img.shields.io/github/downloads/LimpidMo/SvcHub/total?style=social" alt="Downloads" />
    </a>
    <a href="https://github.com/LimpidMo/SvcHub/releases">
      <img src="https://img.shields.io/github/v/release/LimpidMo/SvcHub?style=social" alt="Release" />
    </a>
    <a href="https://github.com/LimpidMo/SvcHub/stargazers">
      <img src="https://img.shields.io/github/stars/LimpidMo/SvcHub?style=social&label=Stars" alt="GitHub stars" />
    </a>
  </p>
  <a href="./README.md">中文</a> | English
  <p>
    Online docs: <a href="https://limpidmo.github.io/SvcHub">limpidmo.github.io/SvcHub</a>
  </p>
</div>

## Screenshots
<div align="center">

| Service Status | Service Config | Settings |
|---------|---------|---------|
| ![Service status](docs/public/images/01-status.png) | ![Service config](docs/public/images/02-config.png) | ![Settings](docs/public/images/03-settings.png) |
| Start/Stop Strategy | Binary Update | Resource Downloads |
| ![Start/stop](docs/public/images/04-start_stop.png) | ![Update](docs/public/images/05-update.png) | ![Resource downloads](docs/public/images/06-resource.png) |
</div>

## Core features

- **WebUI**: bilingual interface in Chinese and English. Start and stop services, edit configuration and files, read logs and resource usage, and manage boot commands and test commands. Install it as a progressive web app on the home screen.
- **Two service types**: startup configuration and cleanup commands for Termux services and binary services. Termux services need no background app and can run as root.
- **Multiple start/stop strategies**: scheduled windows, screen state and Wi-Fi connections each control service state. Combine them as needed.
- **Patrol keep-alive**: patrols every 60 seconds by default, configurable from 10 to 86400 seconds. SvcHub revives services tagged `start` and rotates logs above 1 MB.
- **Downloads and updates**: downloads binaries and runtime files from GitHub repositories. It checks hourly, daily or weekly, applies updates automatically when enabled, and rolls back a failed replacement.

> [!TIP]
> SvcHub leaves wake lock off by default. Doze or CPU sleep can delay patrols and update checks. Turn on wake lock in Basic Settings to reduce that effect.

## Getting started

1. Download the module ZIP from [Releases](https://github.com/LimpidMo/SvcHub/releases/).
2. In your root manager, open Modules and install the ZIP from local storage. Volume keys offer a DNS resolver mount, skipped by default.
3. Reboot. Upgrades preserve existing configuration.
4. In KernelSU or APatch, open Modules, tap SvcHub and open the WebUI.
5. Add services, edit configuration and start them.

> [!NOTE]
> Magisk has no manager WebUI entry. A first install enables external access by default. Open `http://127.0.0.1:5555` in a browser, use the default password `admin` and change it on first login. KernelSU and APatch disable external access by default. Enable it in the manager after changing the password.

## Documentation

Full user guide and development docs: [https://limpidmo.github.io/SvcHub](https://limpidmo.github.io/SvcHub).

- [Docs Home](https://limpidmo.github.io/SvcHub/en/) gives an overview and links to every page.

**Guide**

- [Introduction](https://limpidmo.github.io/SvcHub/en/guide/) explains the module's scope and core concepts.
- [Service Examples](https://limpidmo.github.io/SvcHub/en/guide/examples) shows Termux and binary service configurations.
- [Notes](https://limpidmo.github.io/SvcHub/en/guide/notes) and [FAQ](https://limpidmo.github.io/SvcHub/en/guide/faq) cover usage notes and troubleshooting.

**Features**

- [Start/Stop Services](https://limpidmo.github.io/SvcHub/en/guide/features) covers scheduled, screen and Wi-Fi control, plus priority.
- [Patrol Keep-alive](https://limpidmo.github.io/SvcHub/en/guide/keepalive) explains patrol intervals and service revival.

**Service Configuration**

- [Termux Service](https://limpidmo.github.io/SvcHub/en/guide/termux) and [Binary Service](https://limpidmo.github.io/SvcHub/en/guide/binary) are the configuration references.
- [Update Config](https://limpidmo.github.io/SvcHub/en/guide/update) holds binary update JSON configs.

**Other**

- [Changelog](https://limpidmo.github.io/SvcHub/guide/changelog) lists release changes.

**Development**

- [Local Development](https://limpidmo.github.io/SvcHub/en/dev/) runs real scripts in a PC sandbox.
- [Module Build](https://limpidmo.github.io/SvcHub/en/dev/build) covers packaging and validation.

## Notes

- Check that your services and commands are safe before adding them to the module. You are responsible for the results.
- Termux services need the Termux app and packages installed with `pkg install`. Download binaries for binary services from trusted sources and run `chmod +x` on them.
- All scripts use POSIX sh and run under Android `/system/bin/sh`.
- Back up your data before flashing. The code is public. Review it first.

## Star History
If SvcHub is useful to you, give the repo a star. Your support keeps the project maintained.

<div align="center">
<img src="docs/public/images/thanks_star.gif" alt="Thanks for the stars" width="120" />

[![Star History Chart](https://api.star-history.com/svg?repos=LimpidMo/SvcHub&type=Date)](https://star-history.com/#LimpidMo/SvcHub&Date)

</div>

## License

Licensed under [GNU General Public License v3.0](https://www.gnu.org/licenses/gpl-3.0.html). Full text in [LICENSE](LICENSE).

Copyright (C) 2026 LimpidMo
