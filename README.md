<p align="center">
  <img src="docs/twindeck-logo.png" width="136" height="136" alt="TwinDeck Logo" />
</p>

<h1 align="center">TwinDeck · 孪控台</h1>

<p align="center">
  <strong>Programmable 3D Digital-Twin Robotics, PX4 &amp; Hot-Reloadable BLE Workbench for iOS</strong><br/>
  可编程 3D 数字孪生 · 通用 URDF/STL 动态热加载 · 全通道 BLE 智能硬件上位机与双向透传工具链
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-iOS%2017%2B%20%7C%20iPadOS-0EA5E9?style=flat-square&logo=apple" alt="iOS 17+" />
  <img src="https://img.shields.io/badge/Swift-5.10%20%7C%20SwiftUI%20%7C%20SceneKit-F05138?style=flat-square&logo=swift" alt="Swift 5.10" />
  <img src="https://img.shields.io/badge/Script-Lua%205.4.7%20%2B%20JS-6366F1?style=flat-square&logo=lua" alt="Lua 5.4 + JS" />
  <img src="https://img.shields.io/badge/3D%20Engine-URDF%20%2B%20STL%20%2B%20OBJ-84CC16?style=flat-square" alt="URDF STL OBJ" />
  <img src="https://img.shields.io/badge/CLI-Go%20Zero--Deps-00ADD8?style=flat-square&logo=go" alt="Go CLI" />
  <img src="https://img.shields.io/badge/i18n-8%20Languages-10B981?style=flat-square" alt="8 Languages" />
  <img src="https://img.shields.io/badge/License-MIT-slate?style=flat-square" alt="MIT License" />
</p>

---

## 为什么做 TwinDeck？

做嵌入式、机器人和无人机研发时，最痛的循环莫过于：**每次改了蓝牙协议字段、增减了一个关节、换了一套机械结构，就要重新改 iOS 上位机代码、重新编译签名、甚至重新上架 App Store。**

**TwinDeck（孪控台）**（Bundle ID: `eu.w0x7ce.twindeck`）把 iOS 上位机彻底解耦成 **「原生 3D 渲染与蓝牙内核 + 可热加载配置包」**：

- 把声明式 UI 清单（`manifest.json`）、协议编解码脚本（**Lua 5.4** 或 **JavaScript**）以及**任意机械结构的 `robot.urdf` + `.stl`/`.obj` 3D 网格**放进你的固件代码仓库；
- PC 端运行 `twindeck watch ./my_robot`，保存瞬间自动热推送到 iPhone，**不断开蓝牙连接**即刻刷新界面、协议与 3D 机械模型；
- 同时通过内置 **双向 WebSocket BLE 透传网关**（`twindeck bridge`），让 PC 端 Python / Go / CI 自动化脚本直接借用 iPhone 收发真实蓝牙字节流，形成完整闭环。

---

## 核心特性一览

### 1. 通用 URDF + 自定义 STL / OBJ 动态 3D 引擎 & 运动学示教
- **任意机械结构免改代码加载**：原生 ROS XML `URDFParser` 与声明式 `customRig` JSON 连杆树，支持 `revolute`、`continuous`、`prismatic`（直线平移）与 `fixed` 关节，以及 `rotor`、`wheel`、`tilt_pod`、`vehicle` 角色标签。
- **双格式 3D 网格解析**：内置零依赖二进制/ASCII **`.stl`** 与 Wavefront **`.obj`** 解析器（自动法线重算 + 双面 PBR 材质 + 360° 无阴影工作室照明 + 自动接地与全景取景）。
- **零延迟 60fps 3D 交互示教**：
  - 点击 3D 任意关节弹出精密示教卡片（实时滑块、微调步进、软限位/零偏/反向参数配置、单轴锁定 🔒）；
  - 机械臂 & 任意串联 URDF 支链支持 **约束世界空间 CCD 逆运动学（IK）拖拽**（锁定的轴绝对不动）与笛卡尔 ±X/Y/Z 点动；
  - 四足机器狗 12 轴解析腿部 IK（身高/俯仰联动）、人形机器人双腿闭链蹲起运动学；
  - 全部 7 类 PX4 载具与无人车支持 **直接 3D 机身拖动仿真**、姿态/高度/航速实时滑块、VTOL 吊舱 0°↔90° 倾转、车轮滚动与离线 Mode 2 双摇杆数字孪生同步。

### 2. 统一「模型库」：18 套内置精品 + 120+ 社区离线模型 + 全网无限直搜
像下载**离线地图**一样管理机器人模型：
- **18 套开箱即用内置模板**（内置 66 个真实官方开源 STL）：
  - **NVIDIA 开源机器人（6 款）**：Franka Emika Panda / FR3、UR10e、Unitree G1 / GR00T 人形、Unitree Go2 四足、Allegro Hand 灵巧手、Clearpath Husky AMR；
  - **PX4 经典载具全系（7 款，真实 MAVLink v2 `0xFD` Lua 脚本）**：多旋翼、固定翼、VTOL 倾转旋翼、直升机、Rover 无人车、USV 无人船、BlueROV2 水下潜器；
  - **动态 URDF 示范（2 款）**：18 自由度 ROS URDF 六足蜘蛛、履带底盘 + 4 轴 CCD IK 臂 + 平移夹爪复合机器人；
  - **通用硬件（3 款）**：差速底盘、传感器中心、通用 UART 透传。
- **在线扩展中心（免限流多镜像高速下载）**：
  - **精选直连（20 款）**：HuggingFace LeRobot SO-101 / SO-100、AgileX 松灵 Piper、Booster T1、Unitree 全系（H1/B2/B2-W/Go2-W/A1/Go1/Aliengo/Laikago）、Kinova Gen3 6/7 轴、DeepMind Barkour、ANYmal C、NVIDIA DD100；
  - **NVIDIA Isaac / PhysicalAI 专区（36 款）**：覆盖 `nvidia/PhysicalAI-Robotics-*`、`nvidia/GR00T-*` 及 Isaac Lab 标杆开源 URDF 映射；
  - **百款官方 URDF 注册表（102 款）**：源自 `robot-descriptions` 锁定精确 Commit SHA，涵盖 ABB YuMi、KUKA iiwa7/14、Baxter、Atlas、Agility Cassie、Fourier GR-1/N1、TALOS、TIAGo、Fetch、PR2、Stretch、Ability/LEAP/Aero 灵巧手、Crazyflie 2.0、Skydio X2 等；
  - **HuggingFace & GitHub 实时搜索 + 自建源**：支持 `huggingface.co ↔ hf-mirror.com` 与 `jsDelivr CDN ↔ GitHub Raw` 自动容灾，并支持添加自有 GitHub 仓库、HuggingFace 仓库、直连 `.urdf`/`.tdpkg` URL 或团队 JSON 目录源。

### 3. 三通道全场景热加载 + 双向 WebSocket BLE 透传网关
| 通道 | 适用场景 | 核心机制 |
| :--- | :--- | :--- |
| **通道 1A · 局域网实时热重载** | 研发期毫秒级调试 | App 内置 `NWListener` HTTP Server + Bonjour (`_twindeck._tcp`)，PC 运行 `twindeck watch` 保存即刷新 |
| **通道 1B / 1C · Relay & MQTT** | 跨网段 / 团队多机同步 | 轻量 HTTP+WS 中继房间（`twindeck relay`）+ 纯 Swift 原生 MQTT 3.1.1 客户端（支持 TLS / Retained） |
| **通道 2 · 硬件 BLE 自描述** | 硬件自带上位机，免装配置 | MCU Flash 内嵌 GZIP 配置包 + 48B `BFP1` 校验头，手机连上自动拉取、丢包补传与 SHA-256 验签 |
| **通道 3 · `.tdpkg` 单文件交付** | 日常分享与归档 | 注册自定义 UTI（`eu.w0x7ce.twindeck.profile`），支持 AirDrop / 文件 App / iCloud Drive 自动同步 |
| **双向 WebSocket BLE 网关** | PC 自动化测试与固件闭环 | `/api/v1/ws` 实时双向透传，PC 端 `twindeck bridge` 直接借用 iPhone 收发真实 BLE 字节与抓包 |

### 4. 双脚本安全沙盒、8 语言国际化、StoreKit 2 与全局设置中心
- **安全沙盒**：精简 **Lua 5.4.7**（禁用 `os`/`io`/`loadfile`/`dofile`，带指令步数防死循环钩子，内置 `crc16`/`crc8`/`crc16_mavlink`）+ 原生 **JavaScriptCore**；热重载前先执行 Schema 与语法预编译校验，出错自动保留旧界面与旧蓝牙连接。
- **8 种主流语言原生 i18n**：完整 `.lproj` 支持 **简体中文、繁體中文、English、日本語、한국어、Deutsch、Français、Español**，支持应用内实时无重启切换。
- **StoreKit 2 内购闭环**：`eu.w0x7ce.twindeck.pro.yearly` / `.monthly` / `.lifetime`，含本地 `TwinDeck.storekit` 沙盒测试配置与完整恢复购买/订阅管理。
- **全局设置中心**：持久化的外观主题、触觉反馈、调试防熄屏、3D 地面网格、BLE 发包频率（10/20/30Hz）、镜像策略与离线缓存一键清理。

---

## 系统架构

```mermaid
flowchart LR
  subgraph PC["PC 研发端 (Go CLI / Firmware Repo)"]
    REPO["manifest.json + protocol.lua/js<br/>+ robot.urdf + meshes/*.stl/.obj"]
    CLI["twindeck CLI<br/>watch / push / bridge / relay / pack"]
    REPO --> CLI
  end

  subgraph IOS["TwinDeck iOS App (eu.w0x7ce.twindeck)"]
    HUB["模型库 & 在线扩展<br/>NVIDIA / 102 URDF / HF / GitHub"]
    CHAN["三通道热加载引擎<br/>LAN HTTP · Relay · MQTT · BLE自描述"]
    SANDBOX["原子热切换沙盒<br/>Lua 5.4.7 / JS"]
    UI3D["3D 数字孪生 + 运动学示教<br/>SceneKit · URDF · CCD IK"]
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

### 1. 编译与运行 iOS 工程
前置要求：macOS + Xcode 16+ + [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）。

```bash
git clone https://github.com/tianrking/twindeck.git
cd twindeck
xcodegen generate
open BleForge.xcodeproj
```

命令行运行全部 **38 项 iOS 单元测试**：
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

- **局域网自动发现 + 保存即热重载（含 `robot.urdf` 与 `meshes/*.stl` 自动打包）**
  ```bash
  ./tools/bleforge-cli/twindeck discover
  ./tools/bleforge-cli/twindeck push ./samples/custom-urdf-robot
  ./tools/bleforge-cli/twindeck watch ./samples/custom-urdf-robot --target http://<手机IP>:8765
  ```
- **双向 WebSocket BLE 透传网关（PC 借用 iPhone 收发真实 BLE 数据）**
  ```bash
  # 交互调试终端（支持 tx AA 01 02 / action set_speed 80 / read rx / reload ./panel）
  ./tools/bleforge-cli/twindeck bridge --target ws://<手机IP>:8765/api/v1/ws

  # 自动化测试 JSONL 管道模式（适合 Python / CI 驱动真实蓝牙硬件）
  ./tools/bleforge-cli/twindeck bridge --json --target ws://<手机IP>:8765/api/v1/ws
  ```
- **通道 1B：启动跨网段 Relay 中继房间**
  ```bash
  ./tools/bleforge-cli/twindeck relay --addr :8787 --token mysecret
  ./tools/bleforge-cli/twindeck watch ./samples/robot-chassis-lua --relay http://127.0.0.1:8787 --room lab-1 --token mysecret
  ```
- **通道 1C：推送至标准 MQTT 3.1.1 Broker**
  ```bash
  ./tools/bleforge-cli/twindeck mqtt-push ./samples/robot-chassis-lua --broker 127.0.0.1:1883 --topic bleforge/profiles/lab-1 --retain
  ```
- **通道 2：生成硬件 BLE 自描述 C 头文件（ESP32 / STM32 直接 `#include`）**
  ```bash
  ./tools/bleforge-cli/twindeck firmware-header ./samples/robot-chassis-lua -o ./firmware/esp32_self_describing_demo/bleforge_profile.h
  ```
- **通道 3：打包单文件 `.tdpkg`（AirDrop / 文件 App / iCloud Drive）**
  ```bash
  ./tools/bleforge-cli/twindeck pack ./samples/custom-urdf-robot -o my_robot.tdpkg
  ```

---

## 目录结构

```text
.
├── project.yml                         # XcodeGen 工程描述 (eu.w0x7ce.twindeck)
├── BleForge/
│   ├── App/                            # 入口、Info.plist、全局协调器 AppCoordinator
│   ├── Core/
│   │   ├── BLE/                        # CoreBluetooth、Mock 仿真器、通道 2 自描述加载器
│   │   ├── Channels/                   # LAN HTTP/WS 网关、Relay、原生 MQTT 3.1.1
│   │   ├── Hub/                        # 120+ 社区模型广场引擎 (NVIDIA / URDF / HF / GitHub)
│   │   ├── Kinematics/                 # 机械臂 CCD IK、四足解析 IK、人形闭链蹲起
│   │   ├── Localization/               # 8 语言实时国际化管理器
│   │   ├── Models/                     # Manifest、.tdpkg/GZIP、DynamicRigSpec + ROS URDFParser
│   │   ├── Monetization/               # StoreKit 2 订阅与永久买断管理器
│   │   ├── Script/                     # Lua 5.4.7 沙盒与 JavaScriptCore 原子热切换容器
│   │   ├── Settings/                   # 持久化全局偏好 AppPreferences
│   │   └── Storage/                    # 18 套内置模板、ProfileStore 与 iCloud 同步
│   ├── UI/                             # 4 大主 Tab、SceneKit 3D 引擎、Pro 内购页与全局设置中心
│   └── Resources/                      # 66 个官方 STL、102 款 URDF 注册表、8 套 .lproj、AppIcon、StoreKit 配置
├── BleForgeTests/                      # 38 项 iOS 单元测试
├── ThirdParty/CLua/                    # 精简沙盒化 Lua 5.4.7 C 源码
├── tools/bleforge-cli/                 # 零依赖 Go PC 端 CLI 工具与单元测试
├── samples/                            # 4 套端到端示例（含 custom-urdf-robot URDF+STL）
├── firmware/esp32_self_describing_demo/# ESP32 通道 2 自描述参考固件
└── docs/PROFILE_SPEC.md                # 完整配置 Schema、脚本 API 与二进制协议规范
```

---

## 协议文档与开源许可

- 完整配置 Schema、Lua/JS 脚本 API、通道 2 二进制帧头与 WebSocket 协议规范详见 [docs/PROFILE_SPEC.md](docs/PROFILE_SPEC.md)
- 内置官方开源机器人 STL 网格版权归属详见 [BleForge/Resources/Meshes/LICENSES.md](BleForge/Resources/Meshes/LICENSES.md)
- 本项目主代码基于 [MIT License](LICENSE) 开源。
