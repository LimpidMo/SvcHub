# Introduction

SvcHub is a root module for KernelSU, Magisk and APatch. It starts and keeps alive Termux and binary services on boot, and manages them in one WebUI.

The goal is to run services on a bare kernel and manage them in one place. You do not need one module per service.

## Two Service Types

| | Termux Service | Binary Service |
|---|---|---|
| Environment | Termux environment | System root environment |
| Runs as | Termux user, with an optional per-service "run as root" switch | root |
| Working directory | `/data/data/com.termux/files/home` | Configurable, default `/data/media/0/Server` |

::: tip
Note: Starting a service inside Termux does not start the Termux background app; no autostart helper is needed.
:::

## Screenshots

| Service Status | Service Config | Settings |
|---------|---------|---------|
| ![Service status](../../images/01-status.png) | ![Service config](../../images/02-config.png) | ![Settings](../../images/03-settings.png) |
| Start/Stop Features | Update | Resource Downloads |
| ![Start/stop](../../images/04-start_stop.png) | ![Update](../../images/05-update.png) | ![Resource downloads](../../images/06-resource.png) |

## Getting Started

1. Download the module ZIP from [Releases](https://github.com/LimpidMo/SvcHub/releases/)
2. In your root manager → Modules → Install from local storage, flash the ZIP; volume keys offer an optional DNS resolve mount (skipped by default)
3. Reboot after installation; existing configuration is preserved on upgrade
4. In KernelSU or APatch manager → Modules → open SvcHub → enter the WebUI; swipe to browse pages

> Magisk users have no in-manager WebUI entry. A fresh install enables external access by default. Visit `http://127.0.0.1:5555` with the default password `admin`. The first login forces a change. KernelSU and APatch start with web access off. Change the password in the manager to enable it.

Configuration guides for each service type: [Termux Service](/en/guide/termux) and [Binary Service](/en/guide/binary). See [Service Examples](/en/guide/examples) for complete configurations.

See [Start/Stop Services](/en/guide/features) and [Patrol Keep-alive](/en/guide/keepalive) for feature details, and [Notes](/en/guide/notes) for must-reads.
