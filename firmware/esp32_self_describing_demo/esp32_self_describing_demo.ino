/*
 * BleForge Channel 2: Hardware BLE Self-Describing Firmware Reference (ESP32 Arduino)
 *
 * 使用步骤：
 * 1. 在 PC 上编写好 manifest.json + protocol.lua
 * 2. 运行: bleforge firmware-header ./samples/robot-chassis-lua -o bleforge_profile.h
 * 3. 将生成的 bleforge_profile.h 放入本目录并烧录到 ESP32
 * 4. 使用 iOS BleForge App 连接设备，即可自动从 ESP32 Flash 拉取 UI 与脚本并热渲染！
 */

#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include <BLE2902.h>
#include <cstring>

// 由 `bleforge firmware-header` 生成，包含:
//   BLEFORGE_PROFILE_META[48]
//   BLEFORGE_PROFILE_DATA[]
//   BLEFORGE_PROFILE_SIZE
//   BLEFORGE_PROFILE_CHUNK_SIZE
//   BLEFORGE_PROFILE_TOTAL_CHUNKS
#include "bleforge_profile.h"

#define BF_DESC_SVC_UUID   "BF000001-7CE0-4B1E-8F00-000000000001"
#define BF_DESC_META_UUID  "BF000002-7CE0-4B1E-8F00-000000000001"
#define BF_DESC_CTRL_UUID  "BF000003-7CE0-4B1E-8F00-000000000001"
#define BF_DESC_DATA_UUID  "BF000004-7CE0-4B1E-8F00-000000000001"

static BLECharacteristic *gDataChar = nullptr;
static volatile bool gStreamRequested = false;
static volatile int32_t gSingleChunkReq = -1;

static void sendChunk(uint16_t chunkIndex) {
    if (!gDataChar || chunkIndex >= BLEFORGE_PROFILE_TOTAL_CHUNKS) return;

    const uint32_t offset = (uint32_t)chunkIndex * BLEFORGE_PROFILE_CHUNK_SIZE;
    uint32_t len = BLEFORGE_PROFILE_SIZE - offset;
    if (len > BLEFORGE_PROFILE_CHUNK_SIZE) {
        len = BLEFORGE_PROFILE_CHUNK_SIZE;
    }

    uint8_t pkt[2 + BLEFORGE_PROFILE_CHUNK_SIZE];
    pkt[0] = (uint8_t)(chunkIndex & 0xFF);
    pkt[1] = (uint8_t)((chunkIndex >> 8) & 0xFF);
    memcpy(pkt + 2, BLEFORGE_PROFILE_DATA + offset, len);

    gDataChar->setValue(pkt, len + 2);
    gDataChar->notify();
}

class SelfDescribingControlCallbacks : public BLECharacteristicCallbacks {
    void onWrite(BLECharacteristic *pCharacteristic) override {
        std::string val = pCharacteristic->getValue();
        if (val.size() < 2) return;
        uint16_t cmd = (uint8_t)val[0] | ((uint16_t)(uint8_t)val[1] << 8);
        if (cmd == 0xFFFF) {
            gStreamRequested = true;
        } else {
            gSingleChunkReq = cmd;
        }
    }
};

void setupBleForgeSelfDescribing(BLEServer *server) {
    BLEService *svc = server->createService(BF_DESC_SVC_UUID);

    BLECharacteristic *metaChar = svc->createCharacteristic(
        BF_DESC_META_UUID,
        BLECharacteristic::PROPERTY_READ
    );
    metaChar->setValue((uint8_t *)BLEFORGE_PROFILE_META, sizeof(BLEFORGE_PROFILE_META));

    BLECharacteristic *ctrlChar = svc->createCharacteristic(
        BF_DESC_CTRL_UUID,
        BLECharacteristic::PROPERTY_WRITE | BLECharacteristic::PROPERTY_WRITE_NR
    );
    ctrlChar->setCallbacks(new SelfDescribingControlCallbacks());

    gDataChar = svc->createCharacteristic(
        BF_DESC_DATA_UUID,
        BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_NOTIFY
    );
    gDataChar->addDescriptor(new BLE2902());

    svc->start();
    BLEDevice::getAdvertising()->addServiceUUID(BF_DESC_SVC_UUID);
}

void loopBleForgeSelfDescribing() {
    if (gStreamRequested) {
        gStreamRequested = false;
        for (uint16_t i = 0; i < BLEFORGE_PROFILE_TOTAL_CHUNKS; i++) {
            sendChunk(i);
            delay(18); // 给 BLE 链路留出发送缓冲时间
        }
    }
    if (gSingleChunkReq >= 0) {
        uint16_t idx = (uint16_t)gSingleChunkReq;
        gSingleChunkReq = -1;
        sendChunk(idx);
    }
}
