# Privacy Policy — TwinDeck

**Effective Date:** December 25, 2026  
**App Name:** TwinDeck (孪控台)  
**Bundle Identifier:** `eu.w0x7ce.twindeck`  
**Contact:** https://github.com/tianrking/twindeck/issues

---

## English

### 1. Local-First, Zero-Tracking Principle
TwinDeck is a local-first Bluetooth Low Energy (BLE) & 3D robotics hardware developer workbench. **We do not collect, store, sell, or share any personal data, analytics, advertising identifiers, or hardware telemetry.**

### 2. Permissions & How They Are Used
- **Bluetooth (`NSBluetoothAlwaysUsageDescription`)**: Used strictly to scan, connect to, read, write, and monitor BLE peripherals and robotics hardware selected by you. All BLE traffic stays on your device (or is bridged strictly to a local PC WebSocket client that you explicitly enable).
- **Local Network (`NSLocalNetworkUsageDescription`)**: Used solely for LAN hot-reload (`HTTP /api/v1/reload`), Bonjour discovery (`_twindeck._tcp`), your local WebSocket BLE bridge (`/api/v1/ws`), and optional user-configured Relay or MQTT brokers.
- **iCloud Drive & Files (Optional)**: Used only when you export, import, or sync `.tdpkg` / `.blepkg` / `.urdf` profile packages across your own Apple devices.

### 3. Open-Source 3D Model Downloads
When you browse or download open-source URDF/STL/OBJ robot descriptions from the Model Hub, TwinDeck makes direct HTTPS requests to the open-source hosts you select (e.g., jsDelivr CDN, GitHub, HuggingFace, or your own custom URL). No user account or device identifier is transmitted by TwinDeck.

### 4. In-App Purchases
Subscriptions and lifetime purchases (`eu.w0x7ce.twindeck.pro.*`) are processed exclusively by Apple via StoreKit 2. TwinDeck never sees or stores your payment information.

### 5. Children's Privacy & Changes
TwinDeck does not knowingly collect any personal information from anyone, including children under 13. Updates to this policy will be published at this URL.

---

## 简体中文（隐私政策）

1. **本地优先、零数据上报**：TwinDeck 是一款面向开发者的本地 BLE 与 3D 机器人调试工具。本应用**不收集、不上传、不出售任何个人身份信息、行为埋点、广告标识符或您的蓝牙硬件通信数据**。
2. **系统权限用途**：
   - **蓝牙权限**：仅用于扫描、连接和调试您主动选择的 BLE 设备、机器人与飞控硬件；
   - **本地网络权限**：仅用于局域网 PC 热重载、Bonjour 服务发现、您主动开启的双向 WebSocket 透传网关以及您手动配置的 Relay / MQTT 服务器；
   - **文件与 iCloud**：仅在您主动导入/导出或同步 `.tdpkg`/`.blepkg`/`.urdf` 配置包时使用。
3. **社区开源模型下载**：在模型库下载开源 URDF/STL/OBJ 几何文件时，应用仅向公开托管节点或您自定义的地址发起只读 HTTPS 请求，不附带任何账号或设备追踪标识。
4. **应用内购买**：所有订阅与买断交易均通过 Apple StoreKit 2 完成，TwinDeck 无法获取也不保存您的任何支付信息。
