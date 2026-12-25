# TwinDeck App Store Submission Checklist

## 1. Identifiers & Signing (Pre-Configured)
- **App Name**: `TwinDeck` (`zh-Hans`: `TwinDeck 孪控台`)
- **Bundle ID**: `eu.w0x7ce.twindeck`
- **Version**: `1.1.0` (`CURRENT_PROJECT_VERSION = 1`)
- **Team ID**: `K27V85YAPH`
- **Export Compliance**: `ITSAppUsesNonExemptEncryption = NO` (configured in `Info.plist`)
- **Privacy Manifest**: `BleForge/Resources/PrivacyInfo.xcprivacy` (`CA92.1` UserDefaults, `C617.1` FileTimestamp, zero tracking, zero data collection)

## 2. App Store Connect In-App Purchase Setup
Create Subscription Group **`TwinDeck Pro`** and add these exact Product IDs:
1. `eu.w0x7ce.twindeck.pro.yearly` — Auto-Renewable Subscription (1 Year) · **¥148 / $19.99** · 7-day Free Trial · Family Sharing ON
2. `eu.w0x7ce.twindeck.pro.monthly` — Auto-Renewable Subscription (1 Month) · **¥22 / $2.99**
3. `eu.w0x7ce.twindeck.pro.lifetime` — Non-Consumable · **¥328 / $49.99** · Family Sharing ON

## 3. URLs for App Store Connect Metadata
- **Privacy Policy URL**: `https://github.com/tianrking/twindeck/blob/main/PRIVACY.md`
- **Terms of Use (EULA) URL**: `https://github.com/tianrking/twindeck/blob/main/TERMS.md`
- **Support URL**: `https://github.com/tianrking/twindeck/issues`
- **Marketing URL**: `https://github.com/tianrking/twindeck`

## 4. Recommended App Store Review Notes (Copy-Paste to Reviewer)
> **Hardware-Free Testing Instructions**:
> TwinDeck includes built-in simulated BLE hardware devices so you can test every feature without physical robots or drones:
> 1. On the **Workbench** tab, drag the 3D robot arm joints directly, switch to **End IK**, or switch models from the top-right menu (e.g., **PX4 Tiltrotor VTOL**) and drag the 3D vehicle attitude directly.
> 2. Tap **Sim Robot Arm** / **Sim PX4 FC** on the Workbench status card (or open **Devices → Hardware Sim**) to connect a virtual BLE device and stream real-time MAVLink v2 / joint telemetry frames visible in the **Monitor** tab and **GATT Service Explorer**.
> 3. Open the **Models** tab → **Online Hub (120+)** to search and download open-source URDF/STL robot descriptions (pure 3D geometric assets; no remote executable code is downloaded or run).
> 4. Tap the top-left crown icon to test StoreKit 2 subscriptions & Restore Purchases. No login or account is required.
