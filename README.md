# BleForge — 可编程、支持全通道热加载的 iOS BLE 上位机

**BleForge**（Bundle ID: `eu.w0x7ce.bleforge`，测试目标 `eu.w0x7ce.bleforge.tests`）是一套面向机器人与嵌入式智能硬件研发的通用 BLE 调试上位机与 PC 工具链。

无需针对每款硬件或每次协议修改重新编译上架 iOS App，只需将声明式 UI 清单（`manifest.json`）与协议脚本（**Lua 5.4** 或 **JavaScript**）放进固件代码仓库，即可通过 **局域网实时热重载 / Relay 中继 / MQTT 3.1.1 / 硬件 BLE 自描述 / `.blepkg` 单文件** 任意通道加载到手机，不断开蓝牙连接即时刷新调试界面。

---

## 核心特性

1. **双脚本安全沙盒 + 不断连原子热切换**
   - 内置精简沙盒 **Lua 5.4.7**（支持原生位运算与 `string.pack/unpack`，屏蔽 `os`/`io`/`loadfile`/`dofile`，带指令步数防死循环钩子）与系统原生 **JavaScriptCore**。
   - 内置 `bleforge.crc16`（MODBUS）、`bleforge.crc8`（MAXIM）、`bleforge.crc16_mavlink`（MAVLink X.25）、`toHex`、`fromHex`、`log`。
   - 热加载前先做 Schema + 语法预编译检查，出错时**保留旧界面与旧蓝牙连接继续运行**并在顶部提示精准错误信息。
2. **12 套真实开源官方 STL 3D 数字孪生 + 运动学示教 + 载具拖动仿真**
   - 内置 **16 套开箱即用配置模板**，分类检索覆盖：
     - **NVIDIA 开源机器人（6 款）**：Franka Emika Panda / FR3、Universal Robots UR10e、Unitree G1 / GR00T 人形机器人、Unitree Go2 四足机器人、Allegro Hand 灵巧手、Clearpath Husky AMR；
     - **PX4 经典载具全系（7 款，内置真实 MAVLink v2 `0xFD` Lua 脚本）**：多旋翼、固定翼、VTOL 倾转旋翼、直升机、Rover 无人车、USV 无人船、BlueROV2 水下潜器；
     - **基础与通用（3 款）**：履带车底盘、环境传感器、自定义通用蓝牙模板（支持 App 内可视化向导自定义 Service/TX/RX UUID、关节数与 3D 形态）。
   - 全部 12 套 3D 模型均采用开源官方真实 STL 网格（66 个优化二进制 STL），配备 360° 无阴影工作室照明、双面 PBR 材质、自动接地与全景取景：
     - **机械臂 / 人形 / 四足 / 灵巧手**：点击任意关节弹出高精度示教卡片（0 延迟 60fps 滑块、步进微调、限位/零偏/反向参数配置、单轴锁定 🔒），支持机械臂约束 CCD 末端 IK 拖动与笛卡尔 XYZ 点动、四足 12 轴解析腿部 IK、人形闭链蹲起运动学；
     - **PX4 全部 7 类载具**：默认开启「操控载具」模式，支持直接 3D 拖动控制俯仰/横滚/航向/速度、内联姿态与高度滑块、VTOL 吊舱 0°↔90° 倾转、Husky 四轮滚动与离线双摇杆数字孪生同步。
3. **声明式动态仪表盘 + 透传抓包 + 底层 GATT 浏览器**
   - 支持 13 种交互与遥测组件：`button`、`toggle`、`slider`、`dpad`、`value`、`status`、`chart`（Swift Charts 多通道实时波形）、`input`（HEX/UTF-8）、`console`、`joystick`（双轴虚拟摇杆）、`attitude`（航空人工地平线）、`joint_group`（多关节协同组）、`mode_picker`（飞行/工作模式切换器）。
   - 独立「透传抓包」页实时记录全部 BLE TX/RX 与 WebSocket 帧，支持 HEX/ASCII/解码字段检索与导出，并内置完整底层 GATT 服务/特征读写与 Notify 浏览器。
   - 内置 4 套虚拟硬件仿真器（`BF-PX4-MAVLink`、`BF-Arm6DOF-M1`、`BF-Robot-X1`、`BF-EnvSensor-S2`），无物理硬件也能完整闭环体验。
4. **三通道热加载 + 双向 WebSocket BLE 透传网关**
   - **通道 1A（局域网热重载 + 双向 WS 网关）**：App 内置 `NWListener` HTTP Server + Bonjour (`_bleforge._tcp`) + RFC 6455 `/api/v1/ws`，配合 `bleforge watch` 保存即刷新、`bleforge bridge` 让 PC 直接借用 iPhone 收发真实 BLE 数据。
   - **通道 1B（Relay 中继服务器）**：`bleforge relay` 轻量 HTTP + WebSocket 房间广播，跨网段一键拉取或实时订阅。
   - **通道 1C（原生 MQTT 3.1.1）**：App 内置纯 Swift `NWConnection` MQTT 客户端，对接任意标准 Broker（Mosquitto / EMQX），支持 Retained 与 TLS。
   - **通道 2（硬件 BLE 自描述加载）**：手机连上硬件后自动读取专用 GATT 服务（`BF000001-...`）的 48 字节 Meta 头与分片数据，支持丢包补传、SHA-256 完整性校验与 GZIP 解压；提供 `bleforge firmware-header` 一键生成 ESP32/MCU 可直接 `#include` 的 C 头文件。
   - **通道 3（`.blepkg` 单文件交付与同步）**：注册自定义 UTI (`eu.w0x7ce.bleforge.profile`)，支持 AirDrop / 文件 App 导入导出、iCloud Drive 同步监听以及 App 内置 JSON/脚本编辑器。

---

## 快速开始

### 1. 生成并运行 iOS 工程
```bash
xcodegen generate
open BleForge.xcodeproj
```
或在命令行运行 iOS 全部单元测试：
```bash
xcodebuild test -project BleForge.xcodeproj -scheme BleForge \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' CODE_SIGNING_ALLOWED=NO
```

### 2. 编译 PC 端 Go CLI（零外部依赖）
```bash
cd tools/bleforge-cli
go test ./...
go build -o bleforge .
```

### 3. 常用工作流命令

- **通道 1A：局域网自动发现 + 一键推送 / 保存即热重载**
  ```bash
  ./tools/bleforge-cli/bleforge discover
  ./tools/bleforge-cli/bleforge push ./samples/robot-chassis-lua            # 省略 --target 时自动 Bonjour 发现
  ./tools/bleforge-cli/bleforge watch ./samples/robot-chassis-lua --target http://<手机IP>:8765
  ```
- **双向 WebSocket BLE 透传网关（PC 直接借用 iPhone 收发真实 BLE 数据）**
  ```bash
  # 交互调试终端（输入 tx AA 01 01 / action set_speed 80 / read rx / reload ./panel）
  ./tools/bleforge-cli/bleforge bridge --target ws://<手机IP>:8765/api/v1/ws

  # 自动化测试 JSONL 管道模式（适合 Python / CI 自动化驱动 iPhone BLE）
  ./tools/bleforge-cli/bleforge bridge --json --target ws://<手机IP>:8765/api/v1/ws
  ```
- **通道 1B：启动中继服务器并跨网段推送**
  ```bash
  ./tools/bleforge-cli/bleforge relay --addr :8787 --token mysecret
  ./tools/bleforge-cli/bleforge watch ./samples/robot-chassis-lua --relay http://127.0.0.1:8787 --room robot-1 --token mysecret
  ```
- **通道 1C：推送到标准 MQTT Broker**
  ```bash
  ./tools/bleforge-cli/bleforge mqtt-push ./samples/robot-chassis-lua --broker 127.0.0.1:1883 --topic bleforge/profiles/robot-1 --retain
  ```
- **通道 2：一键生成硬件 Flash 自描述 C 头文件**
  ```bash
  ./tools/bleforge-cli/bleforge firmware-header ./samples/robot-chassis-lua -o ./firmware/esp32_self_describing_demo/bleforge_profile.h
  ```
- **通道 3：打包单文件 `.blepkg`（可用于 AirDrop / 文件 App / iCloud）**
  ```bash
  ./tools/bleforge-cli/bleforge pack ./samples/robot-chassis-lua -o robot.blepkg
  ```

---

## 协议规范与参考文档
- 完整配置 Schema、脚本 API 与各通道二进制协议详见 [docs/PROFILE_SPEC.md](docs/PROFILE_SPEC.md)
- ESP32 通道 2 自描述参考固件见 [firmware/esp32_self_describing_demo/esp32_self_describing_demo.ino](firmware/esp32_self_describing_demo/esp32_self_describing_demo.ino)
