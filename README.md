

<div align="center">
<img src="docs/public/images/icon.png" width="150" alt="Icon"/>
<h1>SvcHub</h1>
  
  <p>
    <b>把手机变成小 “NAS” ，无容器裸核运行服务，开机自启、保活、更新一站式搞定</b>
  </p>
  <p>
    <b>初衷就是为了聚合运行一些服务，省得一个服务装一个模块，统一管理服务。若你觉得好用，欢迎给仓库来个 Star ⭐~</b>
  </p>

  <p>
    <a href="https://developer.android.com">
      <img src="https://img.shields.io/badge/Platform-Android-green?style=flat-square&logo=android" alt="Platform" />
    </a>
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
     中文 | <a href="./README.en.md">English</a> 
  <p>
    在线文档：<a href="https://limpidmo.github.io/SvcHub">limpidmo.github.io/SvcHub</a>
  </p>
</div>

## 界面概览
<div align="center">

| 服务状态 | 服务配置 | 功能设置|
|---------|---------|---------|
| ![服务状态](docs/public/images/01-status.png) | ![服务配置](docs/public/images/02-config.png) | ![功能设置](docs/public/images/03-settings.png) |
| 启停策略 | 二进制更新 | 资源下载 |
| ![启停策略](docs/public/images/04-start_stop.png) | ![二进制更新](docs/public/images/05-update.png) | ![资源下载](docs/public/images/06-resource.png) |
</div>

## 核心功能

- **WebUI**：中英双语界面，统一管理服务启停、配置管理及文件编辑、查看服务日志及占用、开机命令及测试命令等；网页访问支持 PWA 安装至桌面
- **两类服务**：支持 **Termux 服务** 与 **二进制服务** 的启动配置及收尾命令管理。Termux 服务无需软件挂后台，可以 root 执行
- **多种启停策略**：支持定时窗口启停、亮屏启停、Wi-Fi 启停等策略满足多样化启停需求
- **巡检保活**：默认 60 秒巡检一次（可配置 10~86400 秒），自动拉起带 `start` 标签的服务，日志自动轮转
- 下载与更新：支持来源于 GitHub 仓库的二进制/运行环境文件下载、更新，可按每小时/天/周检查版本，可开启自动更新，替换失败自动回滚

> [!TIP]
> 本模块默认不开启唤醒锁，如需减少锁屏 Doze 或 CPU 休眠的对巡检、更新检查等的影响，可在「基本设置」开启唤醒锁

## 快速开始

1. [Releases](https://github.com/LimpidMo/SvcHub/releases/) 中下载模块 ZIP
2. 在 Root 管理器中 → 模块 → 从本地安装，选择对应 ZIP 文件刷入，音量键可选是否挂载 DNS 解析配置，默认不挂载
3. 安装完成后重启设备，升级时自动保留已有配置
4. 在 KernelSU 或 APatch 等管理器 → 模块 → 点击打开 SvcHub → 进入 WebUI
5. 添加服务项，编辑配置并启动

> [!NOTE]
> 对于 Magisk 用户无管理器 WebUI 入口，首次安装默认开启外部访问；浏览器访问 `http://127.0.0.1:5555`，默认密码 `admin`，首次登录强制修改。


## 项目文档

完整使用说明与开发文档见 [https://limpidmo.github.io/SvcHub](https://limpidmo.github.io/SvcHub)。

**指南**

- [简介](https://limpidmo.github.io/SvcHub/guide/) — 模块定位与基本概念
- [服务配置示例](https://limpidmo.github.io/SvcHub/guide/examples) — Termux 服务与二进制服务配置范例
- [注意事项](https://limpidmo.github.io/SvcHub/guide/notes) · [常见问题](https://limpidmo.github.io/SvcHub/guide/faq) — 使用须知与排错

**功能介绍**

- [启停功能](https://limpidmo.github.io/SvcHub/guide/features) — 定时 / 亮屏 / Wi-Fi 启停与优先级
- [巡检保活](https://limpidmo.github.io/SvcHub/guide/keepalive) — 巡检间隔与服务保活机制

**服务配置参考**

- [Termux 服务](https://limpidmo.github.io/SvcHub/guide/termux) · [二进制服务](https://limpidmo.github.io/SvcHub/guide/binary) — 两类服务的配置参考
- [更新配置](https://limpidmo.github.io/SvcHub/guide/update) — 二进制服务更新 JSON 配置

**其他**

- [更新日志](https://limpidmo.github.io/SvcHub/guide/changelog) — 各版本变更记录

**开发**

- [本地开发联调](https://limpidmo.github.io/SvcHub/dev/) — 电脑沙盒运行真实脚本
- [模块构建](https://limpidmo.github.io/SvcHub/dev/build) — 打包与校验流程

## 注意事项

- 请自行确认服务以及命令的安全性，再放到模块中应用和执行，自行对操作和处理结果负责
- Termux 服务依赖已安装的 Termux 应用并下载`pkg install`对应软件包，二进制服务自行从可信渠道下载使用，并赋权（`chmod +x`）使用。
- 所有脚本为 POSIX sh，兼容 Android `/system/bin/sh`
- 玩机有风险，请自行备份数据。代码全公开，请自行检阅后按需刷入

## Star History
若你觉得好用，欢迎给仓库来个 Star ⭐，你的支持是更新维护的最大动力~

<div align="center">
<img src="docs/public/images/thanks_star.gif" alt="感谢 Star" width="120" />

[![Star History Chart](https://api.star-history.com/svg?repos=LimpidMo/SvcHub&type=Date)](https://star-history.com/#LimpidMo/SvcHub&Date)

</div>

## 许可证

[GNU General Public License v3.0](https://www.gnu.org/licenses/gpl-3.0.html) · 完整文本见 [LICENSE](LICENSE)

Copyright (C) 2026 LimpidMo
