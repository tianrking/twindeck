package main

import (
	"bytes"
	"encoding/binary"
	"fmt"
	"io"
	"net"
	"time"
)

func mqttEncodeRemainingLength(n int) []byte {
	var out []byte
	for {
		b := byte(n % 128)
		n /= 128
		if n > 0 {
			b |= 0x80
		}
		out = append(out, b)
		if n == 0 {
			break
		}
	}
	return out
}

func mqttEncodeString(s string) []byte {
	b := make([]byte, 2+len(s))
	binary.BigEndian.PutUint16(b[0:2], uint16(len(s)))
	copy(b[2:], s)
	return b
}

func mqttReadPacket(r io.Reader) (byte, []byte, error) {
	var hdr [1]byte
	if _, err := io.ReadFull(r, hdr[:]); err != nil {
		return 0, nil, err
	}
	mult := 1
	remLen := 0
	for i := 0; i < 4; i++ {
		var b [1]byte
		if _, err := io.ReadFull(r, b[:]); err != nil {
			return 0, nil, err
		}
		remLen += int(b[0]&0x7F) * mult
		mult *= 128
		if (b[0] & 0x80) == 0 {
			break
		}
	}
	body := make([]byte, remLen)
	if _, err := io.ReadFull(r, body); err != nil {
		return 0, nil, err
	}
	return hdr[0], body, nil
}

// MQTTPublishOnce connects to a standard MQTT 3.1.1 broker, publishes a QoS 1 message, waits for PUBACK, and disconnects.
func MQTTPublishOnce(brokerAddr, topic, username, password string, retain bool, payload []byte) error {
	conn, err := net.DialTimeout("tcp", brokerAddr, 8*time.Second)
	if err != nil {
		return fmt.Errorf("连接 MQTT Broker 失败: %w", err)
	}
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(15 * time.Second))

	// 1. CONNECT
	var vh bytes.Buffer
	vh.Write(mqttEncodeString("MQTT"))
	vh.WriteByte(0x04) // MQTT 3.1.1
	var flags byte = 0x02 // CleanSession
	if username != "" {
		flags |= 0x80
	}
	if password != "" {
		flags |= 0x40
	}
	vh.WriteByte(flags)
	vh.Write([]byte{0x00, 0x1E}) // KeepAlive 30s

	var cp bytes.Buffer
	cp.Write(mqttEncodeString(fmt.Sprintf("bleforge-cli-%d", time.Now().UnixNano()%100000)))
	if username != "" {
		cp.Write(mqttEncodeString(username))
	}
	if password != "" {
		cp.Write(mqttEncodeString(password))
	}

	connectBody := append(vh.Bytes(), cp.Bytes()...)
	var connectPkt bytes.Buffer
	connectPkt.WriteByte(0x10)
	connectPkt.Write(mqttEncodeRemainingLength(len(connectBody)))
	connectPkt.Write(connectBody)

	if _, err := conn.Write(connectPkt.Bytes()); err != nil {
		return fmt.Errorf("发送 CONNECT 失败: %w", err)
	}

	// 2. CONNACK
	hdr, body, err := mqttReadPacket(conn)
	if err != nil {
		return fmt.Errorf("读取 CONNACK 失败: %w", err)
	}
	if (hdr>>4) != 2 || len(body) < 2 || body[1] != 0 {
		return fmt.Errorf("Broker 拒绝连接 (hdr=0x%02X body=%x)", hdr, body)
	}

	// 3. PUBLISH (QoS 1)
	var pubHeader byte = 0x32 // PUBLISH + QoS 1
	if retain {
		pubHeader |= 0x01
	}
	var pubBody bytes.Buffer
	pubBody.Write(mqttEncodeString(topic))
	pubBody.Write([]byte{0x00, 0x01}) // Packet ID = 1
	pubBody.Write(payload)

	var pubPkt bytes.Buffer
	pubPkt.WriteByte(pubHeader)
	pubPkt.Write(mqttEncodeRemainingLength(pubBody.Len()))
	pubPkt.Write(pubBody.Bytes())

	if _, err := conn.Write(pubPkt.Bytes()); err != nil {
		return fmt.Errorf("发送 PUBLISH 失败: %w", err)
	}

	// 4. PUBACK
	hdr, body, err = mqttReadPacket(conn)
	if err != nil {
		return fmt.Errorf("等待 PUBACK 失败: %w", err)
	}
	if (hdr >> 4) != 4 {
		return fmt.Errorf("期望 PUBACK，收到 packetType=%d", hdr>>4)
	}

	// 5. DISCONNECT
	_, _ = conn.Write([]byte{0xE0, 0x00})
	return nil
}
