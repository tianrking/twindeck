<p align="center">
  <img src="docs/twindeck-logo.png" width="132" height="132" alt="TwinDeck Logo" />
</p>

<h1 align="center">TwinDeck · 孪控台</h1>

<p align="center">
  <strong>可编程 3D 数字孪生机器人、PX4 飞控 &amp; 全通道热加载 BLE 硬件工作台（iOS）</strong>
</p>

<p align="center">
  <a href="README.md">English</a> &nbsp;|&nbsp; <strong>简体中文</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-iOS%2017%2B%20%7C%20iPadOS-0EA5E9?style=flat-square&logo=apple" alt="iOS 17+" />
  <img src="https://img.shields.io/badge/Swift-5.10%20%7C%20SwiftUI%20%7C%20SceneKit-F05138?style=flat-square&logo=swift" alt="Swift 5.10" />
  <img src="https://img.shields.io/badge/Sandbox-Lua%205.4.7%20%2B%20JS-6366F1?style=flat-square&logo=lua" alt="Lua 5.4 + JS" />
  <img src="https://img.shields.io/badge/3D%20Engine-URDF%20%2B%20STL%20%2B%20OBJ%20%2B%20DAE-84CC16?style=flat-square" alt="URDF STL OBJ DAE" />
  <img src="https://img.shields.io/badge/CLI-Go%20Zero--Deps-00ADD8?style=flat-square&logo=go" alt="Go CLI" />
  <img src="https://img.shields.io/badge/i18n-8%20Languages-10B981?style=flat-square" alt="8 Languages" />
  <img src="https://img.shields.io/badge/License-%E4%BB%85%E9%99%90%E9%9D%9E%E5%95%86%E4%B8%9A%E8%87%AA%E7%94%A8-orange?style=flat-square" alt="仅限非商业自用许可" />
</p>

---

## 项目简介

做嵌入式智能硬件、机器人或 PX4 无人机研发时，最耗时的痛点往往是：**每次改了一点蓝牙协议字段、增减了一个关节、换了一套机械结构，就要重新修改 iOS 上位机代码、重新编译签名甚至重新上架审核。**

**TwinDeck（孪控台）**（Bundle ID: `eu.w0x7ce.twindeck`）将 iOS 硬件上位机彻底解耦为 **「原生 3D 渲染与蓝牙内核 + 可热加载配置包」**：

- 把声明式 UI 清单（`manifest.json`）、协议编解码脚本（**Lua 5.4** 或 **JavaScript**）以及**任意机械结构的 `robot.urdf` + `.stl`/`.obj`/`.dae` 3D 网格**放进你的固件代码仓库；
- PC 端运行 `twindeck watch ./my_robot`，保存瞬间自动热推送到 iPhone，**不断开蓝牙连接**即刻刷新界面、协议与 3D 机械模型；
- 同时通过内置 **双向 WebSocket BLE 透传网关**（`twindeck bridge`），让 PC 端 Python / Go / CI 自动化脚本直接借用 iPhone 收发真实蓝牙字节流，形成完整研发闭环。

---

## 真实实机截图与核心功能导览

<table>
  <tr>
    <td width="33%" align="center" valign="top">
      <img src="docs/screenshots/01-workbench-3d-arm.png" width="250" alt="3D 数字孪生工作台" /><br/>
      <strong>1. 3D 数字孪生与关节示教工作台</strong><br/>
      <sub>点击任意 3D 关节即弹出 60fps 零延迟示教滑块、微调步进、软限位/零偏参数设定、单轴锁定 🔒，以及约束笛卡尔末端 CCD 逆运动学（IK）拖拽。</sub>
    </td>
    <td width="33%" align="center" valign="top">
      <img src="docs/screenshots/02-px4-vtol-3d.png" width="250" alt="PX4 3D 载具控制" /><br/>
      <strong>2. PX4 载具 3D 操控与 MAVLink v2</strong><br/>
      <sub>支持直接 3D 拖动机身控制姿态/航向、Pitch/Roll/Yaw/高度实时滑块、VTOL 倾转吊舱 MC↔FW（0°/90°）一键转换、人工地平线与真实 MAVLink v2（<code>0xFD</code>）Lua 协议。</sub>
    </td>
    <td width="33%" align="center" valign="top">
      <img src="docs/screenshots/03-model-hub-online.png" width="250" alt="统一模型库与在线扩展中心" /><br/>
      <strong>3. 统一模型库与 120+ 社区扩展</strong><br/>
      <sub>离线地图式下载体验：18 套内置精品 + 36 款 NVIDIA Isaac / PhysicalAI + 102 款官方锁定 <code>robot-descriptions</code> URDF + HuggingFace &amp; GitHub 实时搜索 + 自建源。</sub>
    </td>
  </tr>
  <tr>
    <td width="33%" align="center" valign="top">
      <img src="docs/screenshots/04-packet-monitor.png" width="250" alt="实时 BLE 与 WebSocket 抓包监控" /><br/>
      <strong>4. 实时 BLE 透传抓包与 WS 网关</strong><br/>
      <sub>毫秒级记录全部 BLE TX/RX 与 PC WebSocket 透传字节流，支持 HEX/ASCII/脚本解码字段同屏对照、按方向过滤、快捷发帧与 JSONL 抓包导出。</sub>
    </td>
    <td width="33%" align="center" valign="top">
      <img src="docs/screenshots/05-devices-channels.png" width="250" alt="设备连接与三通道热重载枢纽" /><br/>
      <strong>5. 设备管理、GATT 与三通道枢纽</strong><br/>
      <sub>一站式管理 LAN HTTP/Bonjour、双向 WS 网关、Relay 中继与 MQTT 3.1.1；支持真实蓝牙与内置硬件仿真无缝切换、底层 GATT 读写浏览器与通道 2 硬件自描述拉取。</sub>
    </td>
    <td width="33%" align="center" valign="top">
      <img src="docs/screenshots/06-twindeck-pro.png" width="250" alt="TwinDeck Pro 内购页" /><br/>
      <strong>6. StoreKit 2 订阅与全局设置中心</strong><br/>
      <sub>透明的 Free vs Pro 权益对比、7 天免费试用与家人共享、恢复购买与订阅管理；并配齐 8 语言实时切换、深浅主题、触觉反馈、防熄屏、3D 网格与 BLE 发包频率全局设置。</sub>
    </td>
  </tr>
</table>

---

## 核心特性一览

### 1. 通用 URDF + 自定义 STL / OBJ / DAE 动态 3D 引擎与运动学
- **任意结构免改代码热加载**：原生 ROS XML `URDFParser` 与声明式 `customRig` JSON，完整支持 `revolute`、`continuous`、`prismatic`（直线平移）与 `fixed` 关节，以及 `rotor`、`wheel`、`tilt_pod`、`vehicle` 角色标签。
- **3D 网格解析**：内置零依赖二进制/ASCII **`.stl`**、Wavefront **`.obj`** 与静态 COLLADA **`.dae`** 解析器，自动重算几何法线、双面 PBR 材质、360° 无阴影工作室照明、自动接地与全景取景。
- **全形态运动学**：
  - 机械臂与任意串联 URDF 支链支持 **通用世界空间 CCD 逆运动学（IK）**（单轴锁定 🔒 绝对不动）；
  - 四足机器狗 12 轴解析腿部 IK（身高/俯仰联动）、人形机器人双腿闭链蹲起运动学；
  - 全部 7 类 PX4 载具（多旋翼/固定翼/VTOL/直升机/Rover/USV/BlueROV2）支持直接 3D 机身拖动、倾转动画与离线双摇杆数字孪生同步。

### 2. 统一「模型库」：18 套内置 + 120+ 社区离线模型 + 全网无限直搜
- **18 套开箱即用内置模板**（内置 66 个官方开源真实 STL）：
  - **NVIDIA 开源机器人（6 款）**：Franka Emika Panda / FR3、UR10e、Unitree G1 / GR00T 人形、Unitree Go2 四足、Allegro Hand 灵巧手、Clearpath Husky AMR；
  - **PX4 经典载具全系（7 款）**：多旋翼、固定翼、VTOL 倾转旋翼、直升机、Rover 无人车、USV 无人船、BlueROV2 水下潜器；
  - **动态 URDF 示范（2 款）**：18 自由度 ROS URDF 六足蜘蛛、履带底盘 + 4 轴 IK 臂 + 平移夹爪复合机器人；
  - **通用硬件（3 款）**：机器人底盘、传感器中心（JS）、通用 UART。
- **在线扩展中心（免限流多镜像高速下载）**：
  - **精选直连（20 款）**：HuggingFace LeRobot SO-101 / SO-100、AgileX 松灵 Piper、Booster T1、Unitree 全系（H1/B2/B2-W/Go2-W/A1/Go1/Aliengo/Laikago）、Kinova Gen3 6/7 轴、DeepMind Barkour、ANYmal C、NVIDIA DD100；
  - **NVIDIA Isaac / PhysicalAI 专区（36 款）**：覆盖 `nvidia/PhysicalAI-Robotics-*`、`nvidia/GR00T-*` 及 Isaac Lab 标杆开源 URDF 映射；
  - **百款官方 URDF 注册表（102 款）**：源自 `robot-descriptions` 锁定精确 Commit SHA（ABB YuMi、KUKA iiwa7/14、Baxter、Atlas、Agility Cassie、Fourier GR-1/N1、TALOS、TIAGo、Fetch、PR2、Stretch、Ability/LEAP/Aero 灵巧手、Crazyflie 2.0、Skydio X2 等）；
  - **HuggingFace & GitHub 实时搜索 + 自建源**：自动容灾 `jsDelivr CDN ↔ GitHub Raw` 与 `huggingface.co ↔ hf-mirror.com`，并支持添加自有仓库、直连 `.urdf`/`.tdpkg` URL 或团队 JSON 目录源。

### 3. 三通道全场景热加载 + 双向 WebSocket BLE 透传网关
| 通道 | 适用场景 | 核心机制 |
| :--- | :--- | :--- |
| **通道 1A · 局域网实时热重载** | 研发期毫秒级调试 | App 内置 `NWListener` HTTP Server + Bonjour (`_twindeck._tcp`)，PC 运行 `twindeck watch` 保存即刷新 |
| **通道 1B / 1C · Relay & MQTT** | 跨网段 / 团队多机同步 | 轻量 HTTP+WS 中继房间（`twindeck relay`）+ 原生 Swift MQTT 3.1.1 客户端（支持 TLS / Retained） |
| **通道 2 · 硬件 BLE 自描述** | 硬件自带上位机，免装配置 | MCU Flash 内嵌 GZIP 配置包 + 48B `BFP1` 校验头，手机连上自动拉取、丢包补传与 SHA-256 验签 |
| **通道 3 · `.tdpkg` 单文件交付** | 日常分享与归档 | 自定义 UTI（`eu.w0x7ce.twindeck.profile`），支持 AirDrop / 文件 App / iCloud Drive 自动同步 |
| **双向 WebSocket BLE 网关** | PC 自动化测试与固件闭环 | `/api/v1/ws` 实时双向透传，PC 端 `twindeck bridge` 直接借用 iPhone 收发真实 BLE 字节与抓包 |

### 4. 双脚本安全沙盒、8 语言国际化、StoreKit 2 与全局设置中心
- **安全沙盒**：精简 **Lua 5.4.7**（禁用 `os`/`io`/`loadfile`/`dofile`，带指令步数防死循环钩子，内置 `crc16`/`crc8`/`crc16_mavlink`）+ 原生 **JavaScriptCore**，热重载出错自动回滚保留旧版。
- **8 种主流语言原生 i18n**：完整 `.lproj` 支持 **简体中文、繁體中文、English、日本語、한국어、Deutsch、Français、Español**，应用内实时无重启切换。
- **StoreKit 2 内购闭环**：支持 `eu.w0x7ce.twindeck.pro.yearly` / `.monthly` / `.lifetime` 及 7 天免费试用与家人共享，内置 `TwinDeck.storekit` 本地沙盒测试配置。

---

## 支持的 3D 网格格式（STL / OBJ / DAE / URDF）与 Lua 5.4.7 示例

### 3D 网格与运动学格式规范（`STLMeshLoader` + `URDFParser`）
| 格式 | 支持程度 | 关键说明 |
| :--- | :--- | :--- |
| **Binary `.stl`** *(推荐)* | 完整支持 | 标准 80B 头 + `uint32` 小端面数 + `N × 50B` 三角面片（校验 `size == 84 + 50*N`），体积最小、加载最快。 |
| **ASCII `.stl`** | 完整支持 | 标准 UTF-8 `solid ... vertex x y z ... endsolid`，非二进制头时自动回退解析。 |
| **Wavefront `.obj`** | 完整支持 | 解析 `v` 顶点与 `f` 面片（三角形/四边形/凸多边形自动三角化，兼容 `v/vt/vn` 与负索引）；颜色通过 URDF `<material>` 或 `customRig` 配置（不加载 `.mtl`）。 |
| **ROS `robot.urdf` 与 `customRig` JSON** | 完整支持 | 支持 `revolute`/`continuous`/`prismatic`/`fixed` 关节及 `<box>`/`<cylinder>`/`<sphere>`；单位推荐**米**（Z-up，`rpy` 为弧度），自动重算干净法线 + 双面 PBR 渲染。 |
| **COLLADA `.dae`** | 静态网格 | 支持三角形、凸多边形 `polylist`、单位、向上轴及嵌套节点变换。材质取自 URDF。不加载外部纹理、骨骼或动画。 |
| **`.usd` / `.glb` / `.fbx`** | 需先转换 | 请用 Blender / MeshLab 转为 Binary `.stl` 或 `.obj`（`twindeck watch`/`pack` 自动打包根目录的 URDF 及根目录、`meshes/` 和 `assets/` 下的 STL、OBJ、DAE）。 |

### 内嵌 Lua 5.4.7 沙盒版本与示例
- **精确版本**：官方 **Lua 5.4.7**（`LUA_VERSION_NUM = 504`，源码位于 `ThirdParty/CLua/` 纯 C 内嵌），原生支持 **`string.pack` / `string.unpack`** 二进制结构体打包解包与 64 位位运算（`& | ~ << >> //`）。
- **安全沙盒**：开放 `base`（精简）、`table`、`string`、`math`、`utf8`、`coroutine`；移除 `os`/`io`/`package`/`debug`/`load`/`dofile`/`loadfile`/`require` 且禁止字节码；初始化限 20 万条、单次回调限 25 万条 VM 指令防死循环。
- **内置宿主函数（`bleforge.*`）**：`crc16`（MODBUS）、`crc16Mavlink(bytes, crcExtra)`、`crc8`（MAXIM）、`toHex`、`fromHex`、`log` / `print`（同时兼容 1-based 字节表与 `string.pack` 二进制串）。

```lua
-- 极简 Lua 5.4.7 示例：3D 关节拖动编码发包 + 下位机回报驱动 3D 同步
function encode(action, value, state)
  if action == "set_joint" and type(value) == "table" then
    local body = string.pack("<BBh", 0xAA, 0x40, math.floor((tonumber(value.value) or 0) * 10))
    return { target = "tx", bytes = body .. string.pack("<H", bleforge.crc16(body)) }
  end
end

function decode(alias, bytes, state)
  if #bytes < 5 or bytes[1] ~= 0x55 then return nil end
  local raw = string.char(table.unpack(bytes))
  local _, deg10, crc = string.unpack("<BhH", raw)
  if bleforge.crc16(raw:sub(1, 3)) ~= crc then return nil end
  return { j1_yaw = deg10 / 10.0 }
end
```

👉 **5 套完整可运行示例工程**（自定义 URDF + STL、6 轴机械臂、PX4 MAVLink v2、差速底盘、JS 传感器中心）：详见 **[samples/README.zh-CN.md](samples/README.zh-CN.md)** 与 **[docs/PROFILE_SPEC.md](docs/PROFILE_SPEC.md)**。

---

## 系统架构

```mermaid
flowchart LR
  subgraph PC["PC 研发端 (Go CLI / Firmware Repo)"]
    REPO["manifest.json + protocol.lua/js<br/>+ robot.urdf + meshes/*.stl/.obj/.dae"]
    CLI["twindeck CLI<br/>watch / push / bridge / relay / pack"]
    REPO --> CLI
  end

  subgraph IOS["TwinDeck iOS App (eu.w0x7ce.twindeck)"]
    HUB["模型库 & 在线扩展<br/>NVIDIA / 102 URDF / HF / GitHub"]
    CHAN["三通道热加载引擎<br/>LAN HTTP · Relay · MQTT · BLE自描述"]
    SANDBOX["原子热切换沙盒<br/>Lua 5.4.7 / JS"]
    UI3D["3D 数字孪生 + 运动学示教<br/>SceneKit · URDF · 通用 CCD IK"]
    DASH["声明式 SwiftUI 仪表盘 & 透传抓包"]
    BLE["CoreBluetooth / Mock 仿真传输层"]

    CHAN --> SANDBOX
    HUB --> SANDBOX
    SANDBOX --> UI3D
    SANDBOX --> DASH
    UI3D <--> BLE
    DASH <--> BLE
  end

  HW["真实 BLE 智能硬件 / 机器人 / PX4 飞控<br/>(支持通道 2 Flash 自描述)"]

  CLI -- "HTTP Hot-Reload / Relay / MQTT" --> CHAN
  CLI <-- "WebSocket /api/v1/ws 双向 BLE 透传" --> BLE
  BLE <-- "CoreBluetooth GATT (MTU分片/Notify)" --> HW
```

---

## 快速开始

### 1. 编译与测试 iOS 工程
前置要求：macOS + Xcode 16+ + [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）。

```bash
git clone https://github.com/tianrking/twindeck.git
cd twindeck
xcodegen generate
open BleForge.xcodeproj
```

命令行运行全部 **40 项 iOS 单元测试**：
```bash
xcodebuild test -project BleForge.xcodeproj -scheme BleForge \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' CODE_SIGNING_ALLOWED=NO
```

### 2. 编译 PC 端 Go CLI（零外部依赖）
```bash
cd tools/bleforge-cli
go test -v ./...
go build -o twindeck .
```

### 3. 常用研发闭环命令
```bash
# 1. 局域网自动发现 + 保存即热重载 URDF / STL / Lua
./tools/bleforge-cli/twindeck discover
./tools/bleforge-cli/twindeck watch ./samples/custom-urdf-robot --target http://<手机IP>:8765

# 2. 双向 WebSocket BLE 透传网关（交互调试或 JSONL 自动化管道）
./tools/bleforge-cli/twindeck bridge --target ws://<手机IP>:8765/api/v1/ws
./tools/bleforge-cli/twindeck bridge --json --target ws://<手机IP>:8765/api/v1/ws

# 3. 跨网段 Relay 房间或 MQTT 3.1.1 推送
./tools/bleforge-cli/twindeck relay --addr :8787 --token mysecret
./tools/bleforge-cli/twindeck mqtt-push ./samples/robot-chassis-lua --broker 127.0.0.1:1883 --topic bleforge/profiles/lab-1 --retain

# 4. 生成通道 2 硬件自描述 C 头文件（ESP32 / STM32 直接 #include）
./tools/bleforge-cli/twindeck firmware-header ./samples/robot-chassis-lua -o ./firmware/esp32_self_describing_demo/bleforge_profile.h

# 5. 打包单文件 .tdpkg（AirDrop / 文件 App / iCloud）
./tools/bleforge-cli/twindeck pack ./samples/custom-urdf-robot -o my_robot.tdpkg
```

---

## 获取方式、请我喝一杯咖啡（Buy Me a Coffee）与自编译说明

你可以通过以下**两种方式**使用 TwinDeck：

1. **自己编译与二次开发自用（免费）**：完整源码开放，Clone 后使用 Xcode 即可直接编译安装到你自己的 iPhone / iPad，并可按需求自由二次开发**供个人非商业自用**（详见下方许可协议）。
2. **请我喝一杯咖啡 → 获取 TestFlight / App Store 正式版**：不想折腾 Xcode 签名，或者想支持独立开发者持续维护更新，请我喝一杯咖啡我就把 **TestFlight** 邀请发给你，也可以直接扫码从 App Store 下载体验！

<table>
  <tr>
    <td align="center" width="180">
      <a href="https://apps.apple.com/app/id6852052174">
        <img src="docs/appstore-qr.png" width="150" alt="扫码获取 TwinDeck App Store 版" />
      </a><br/>
      <sub><strong>扫码直达 App Store</strong><br/>(<a href="https://apps.apple.com/app/id6852052174">App ID: 6852052174</a>)</sub>
    </td>
    <td valign="middle">
      <strong>☕ Buy Me a Coffee · 请我喝一杯咖啡送 TestFlight</strong>
      <ul>
        <li>请我喝一杯咖啡并备注你的 Apple ID 邮箱（或通过 <a href="https://github.com/tianrking/twindeck/issues">GitHub Issues</a> / <code>tienjuiwong@gmail.com</code> 联系我），即可收到 <strong>TestFlight</strong> 邀请链接！</li>
        <li>也可以直接用 iPhone / iPad 扫描左侧二维码，从 <strong>App Store</strong> 下载安装（覆盖海外 174 个国家/地区）。</li>
        <li>喜欢自己动手的话，随时拉取本仓库源码用 Xcode 免费编译自用。</li>
      </ul>
    </td>
  </tr>
</table>

---

## 文档与开源许可（严禁商用）

- 完整配置 Schema、STL/OBJ/URDF 网格规范、Lua 5.4.7 API、通道 2 二进制帧头与 WebSocket 协议详见 [docs/PROFILE_SPEC.md](docs/PROFILE_SPEC.md)
- 5 套完整可运行示例工程与 STL/Lua 教程详见 [samples/README.zh-CN.md](samples/README.zh-CN.md)
- 内置官方开源机器人 STL 网格版权归属详见 [BleForge/Resources/Meshes/LICENSES.md](BleForge/Resources/Meshes/LICENSES.md)
- **许可协议（禁止商用，仅限个人自用）**：本项目采用 **[TwinDeck 非商业个人自用许可协议](LICENSE)**：
  - ✅ **允许**：个人学习、研究、使用 Xcode 自行编译安装到个人设备，以及基于源码进行**个人非商业二次开发自用**；
  - ❌ **严禁**：未经作者书面授权的任何商业用途，包括但不限于直接或修改后重新打包上架 App Store / 第三方商店、作为商业硬件/机器人配套 App 对外分发销售、用于商业付费服务或去除版权声明。如需企业或商业授权，请通过 GitHub Issues 或邮件 `tienjuiwong@gmail.com` 联系作者。
