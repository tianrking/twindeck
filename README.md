# BleForge — 可编程、支持热加载的 iOS BLE 调试上位机

**BleForge**（Bundle ID: `eu.w0x7ce.bleforge`）是一款面向机器人与嵌入式硬件研发的通用 BLE 调试上位机。无需为每款硬件重新编译上架 iOS App，只需加载对应的声明式 UI 配置（JSON）和协议编解码脚本（**Lua 5.4** 或 **JavaScript**），即可在手机上实时变身专属调试与控制终端。

## 核心能力
- **双脚本引擎沙盒**：原生嵌入 Lua 5.4.7（支持位运算与 `string.pack/unpack`）+ iOS 内置 `JavaScriptCore`，带预编译检查、指令超时保护和不断连原子热切换。
- **声明式工业仪表盘**：支持按钮、开关、滑块、方向键（D-Pad）、数值卡、状态灯、多通道实时折线图（Swift Charts）、HEX/UTF-8 输入发送、协议日志终端以及底层 GATT 浏览器。
- **全通道热加载**：
  - **通道 1A（局域网实时热重载）**：App 内置 HTTP Server + Bonjour 广播，配合 PC 端 `bleforge push` / `bleforge watch` 毫秒级不断连刷新。
  - **通道 1B（Relay 中继）**：`bleforge relay` 轻量中继服务（HTTP + WebSocket 房间推送），跨网段一键同步。
  - **通道 1C（MQTT 3.1.1）**：App 内置纯 Swift 原生 MQTT 客户端，对接任意标准 Broker 订阅下发。
  - **通道 2（硬件 BLE 自描述加载）**：手机连上硬件后直接从专用 GATT 特征值读取分片配置并验证 SHA-256/GZIP 渲染，支持 `bleforge firmware-header` 一键生成 C 头文件。
  - **通道 3（单文件交付与同步）**：`.blepkg` 自定义文档类型、AirDrop / 文件 App 导入导出、iCloud Drive 配置库。

## 规范文档
详见 [docs/PROFILE_SPEC.md](docs/PROFILE_SPEC.md)。
