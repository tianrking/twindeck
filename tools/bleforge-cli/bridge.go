package main

import (
	"bufio"
	"crypto/rand"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"net"
	"net/url"
	"os"
	"strings"
	"sync"
	"time"
)

type WSBridgeClient struct {
	conn net.Conn
	br   *bufio.Reader
	wmu  sync.Mutex
}

func DialWSBridge(rawURL string) (*WSBridgeClient, error) {
	normalized := normalizeWSURL(rawURL)
	u, err := url.Parse(normalized)
	if err != nil {
		return nil, err
	}
	host := u.Host
	if !strings.Contains(host, ":") {
		host += ":8765"
	}
	path := u.RequestURI()
	if path == "" || path == "/" {
		path = "/api/v1/ws"
	}

	conn, err := net.DialTimeout("tcp", host, 6*time.Second)
	if err != nil {
		return nil, fmt.Errorf("连接 WebSocket 网关失败 (%s): %w", host, err)
	}

	var keyBytes [16]byte
	_, _ = rand.Read(keyBytes[:])
	wsKey := base64.StdEncoding.EncodeToString(keyBytes[:])

	handshake := fmt.Sprintf(
		"GET %s HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n\r\n",
		path, host, wsKey,
	)
	if _, err := conn.Write([]byte(handshake)); err != nil {
		_ = conn.Close()
		return nil, err
	}

	br := bufio.NewReader(conn)
	statusLine, err := br.ReadString('\n')
	if err != nil || !strings.Contains(statusLine, "101") {
		_ = conn.Close()
		return nil, fmt.Errorf("WebSocket 握手失败: %s (%v)", strings.TrimSpace(statusLine), err)
	}
	for {
		line, err := br.ReadString('\n')
		if err != nil {
			_ = conn.Close()
			return nil, err
		}
		if line == "\r\n" {
			break
		}
	}

	return &WSBridgeClient{conn: conn, br: br}, nil
}

func normalizeWSURL(raw string) string {
	s := strings.TrimSpace(raw)
	if strings.HasPrefix(s, "http://") {
		s = "ws://" + strings.TrimPrefix(s, "http://")
	} else if strings.HasPrefix(s, "https://") {
		s = "wss://" + strings.TrimPrefix(s, "https://")
	} else if !strings.HasPrefix(s, "ws://") && !strings.HasPrefix(s, "wss://") {
		s = "ws://" + s
	}
	if !strings.Contains(strings.TrimPrefix(strings.TrimPrefix(s, "ws://"), "wss://"), "/") {
		s += "/api/v1/ws"
	}
	return s
}

func (c *WSBridgeClient) Close() error {
	_ = c.writeClientFrame(0x08, nil)
	return c.conn.Close()
}

func (c *WSBridgeClient) SendText(text string) error {
	return c.writeClientFrame(0x01, []byte(text))
}

func (c *WSBridgeClient) writeClientFrame(opcode byte, payload []byte) error {
	c.wmu.Lock()
	defer c.wmu.Unlock()

	var mask [4]byte
	_, _ = rand.Read(mask[:])

	var hdr []byte
	hdr = append(hdr, 0x80|(opcode&0x0F))
	n := len(payload)
	if n < 126 {
		hdr = append(hdr, 0x80|byte(n))
	} else if n <= 65535 {
		hdr = append(hdr, 0x80|126, byte(n>>8), byte(n))
	} else {
		var ext [8]byte
		binary.BigEndian.PutUint64(ext[:], uint64(n))
		hdr = append(hdr, 0x80|127)
		hdr = append(hdr, ext[:]...)
	}
	hdr = append(hdr, mask[:]...)

	masked := make([]byte, n)
	for i := 0; i < n; i++ {
		masked[i] = payload[i] ^ mask[i&3]
	}
	if _, err := c.conn.Write(hdr); err != nil {
		return err
	}
	if n > 0 {
		_, err := c.conn.Write(masked)
		return err
	}
	return nil
}

func (c *WSBridgeClient) ReadMessage() (byte, []byte, error) {
	for {
		var h [2]byte
		if _, err := io.ReadFull(c.br, h[:]); err != nil {
			return 0, nil, err
		}
		opcode := h[0] & 0x0F
		masked := (h[1] & 0x80) != 0
		length := uint64(h[1] & 0x7F)
		if length == 126 {
			var ext [2]byte
			if _, err := io.ReadFull(c.br, ext[:]); err != nil {
				return 0, nil, err
			}
			length = uint64(binary.BigEndian.Uint16(ext[:]))
		} else if length == 127 {
			var ext [8]byte
			if _, err := io.ReadFull(c.br, ext[:]); err != nil {
				return 0, nil, err
			}
			length = binary.BigEndian.Uint64(ext[:])
		}
		var mask [4]byte
		if masked {
			if _, err := io.ReadFull(c.br, mask[:]); err != nil {
				return 0, nil, err
			}
		}
		payload := make([]byte, length)
		if _, err := io.ReadFull(c.br, payload); err != nil {
			return 0, nil, err
		}
		if masked {
			for i := range payload {
				payload[i] ^= mask[i&3]
			}
		}
		if opcode == 0x09 { // Ping -> Pong
			_ = c.writeClientFrame(0x0A, payload)
			continue
		}
		if opcode == 0x0A { // Pong
			continue
		}
		return opcode, payload, nil
	}
}

func cmdDiscover(args []string) error {
	fs := flag.NewFlagSet("discover", flag.ContinueOnError)
	timeout := fs.Duration("timeout", 2*time.Second, "扫描超时")
	if err := fs.Parse(reorderFlagsFirst(args, nil)); err != nil {
		return err
	}
	devices, err := DiscoverDevices(*timeout)
	if err != nil {
		return err
	}
	if len(devices) == 0 {
		fmt.Println("未在局域网发现 BleForge 设备（请确认手机与电脑在同一 Wi-Fi 且 App 在前台开启了局域网服务）")
		return nil
	}
	fmt.Printf("发现 %d 台 BleForge 设备:\n", len(devices))
	for _, d := range devices {
		fmt.Printf("  - %-22s HTTP: %-28s WS: %-36s BLE=%v Profile=%s\n", d.Name, d.HTTPURL, d.WSURL, d.BLEOnline, d.ProfileID)
	}
	return nil
}

func resolveAutoTarget(explicit string) (string, error) {
	if explicit != "" {
		return explicit, nil
	}
	devices, err := DiscoverDevices(3500 * time.Millisecond)
	if err != nil || len(devices) == 0 {
		return "", fmt.Errorf("未提供 --target 且局域网自动发现无结果，请指定 --target http://<iPhone-IP>:8765")
	}
	fmt.Printf("自动发现设备: %s (%s)\n", devices[0].Name, devices[0].HTTPURL)
	return devices[0].HTTPURL, nil
}

func cmdBridge(args []string) error {
	fs := flag.NewFlagSet("bridge", flag.ContinueOnError)
	target := fs.String("target", "", "iPhone 地址 (如 http://192.168.1.20:8765 或 ws://...:8765/api/v1/ws，留空自动 Bonjour 发现)")
	jsonMode := fs.Bool("json", false, "JSONL 管道模式（适合 Python/自动化脚本直接读写 stdin/stdout）")
	if err := fs.Parse(reorderFlagsFirst(args, map[string]bool{"json": true})); err != nil {
		return err
	}

	resolved, err := resolveAutoTarget(*target)
	if err != nil {
		return err
	}
	client, err := DialWSBridge(resolved)
	if err != nil {
		return err
	}
	defer client.Close()

	if !*jsonMode {
		fmt.Printf("已连接到 iPhone BLE 双向透传网关: %s\n", normalizeWSURL(resolved))
		fmt.Println("可用交互命令: tx <hex...> | tx <alias> <hex...> | utf8 <alias> <text> | action <name> [json_val] | read <alias> | scan | connect <uuid> | disconnect | status | reload <dir> | quit")
	}

	done := make(chan struct{})
	go func() {
		defer close(done)
		for {
			opcode, payload, err := client.ReadMessage()
			if err != nil || opcode == 0x08 {
				if !*jsonMode {
					fmt.Fprintf(os.Stderr, "\n[BRIDGE] 连接已断开: %v\n", err)
				}
				return
			}
			if *jsonMode {
				fmt.Println(string(payload))
			} else {
				printPrettyWSEvent(payload)
			}
		}
	}()

	stdinScanner := bufio.NewScanner(os.Stdin)
	seq := 0
	for stdinScanner.Scan() {
		line := strings.TrimSpace(stdinScanner.Text())
		if line == "" {
			continue
		}
		if *jsonMode {
			if err := client.SendText(line); err != nil {
				return err
			}
			continue
		}
		if line == "quit" || line == "exit" {
			return nil
		}
		seq++
		cmdJSON, err := translateInteractiveLine(line, fmt.Sprintf("cli-%d", seq))
		if err != nil {
			fmt.Fprintf(os.Stderr, "[ERR] %v\n", err)
			continue
		}
		if err := client.SendText(cmdJSON); err != nil {
			return err
		}
	}
	<-done
	return nil
}

func translateInteractiveLine(line string, id string) (string, error) {
	fields := strings.Fields(line)
	if len(fields) == 0 {
		return "", fmt.Errorf("空指令")
	}
	verb := strings.ToLower(fields[0])
	payload := map[string]any{"id": id}

	switch verb {
	case "status":
		payload["type"] = "status"
	case "scan":
		payload["type"] = "scan"
	case "disconnect":
		payload["type"] = "disconnect"
	case "connect":
		if len(fields) < 2 {
			return "", fmt.Errorf("用法: connect <device-uuid>")
		}
		payload["type"] = "connect"
		payload["deviceId"] = fields[1]
	case "read":
		if len(fields) < 2 {
			return "", fmt.Errorf("用法: read <alias>")
		}
		payload["type"] = "ble_read"
		payload["alias"] = fields[1]
	case "notify":
		if len(fields) < 3 {
			return "", fmt.Errorf("用法: notify <alias> on|off")
		}
		payload["type"] = "ble_notify"
		payload["alias"] = fields[1]
		payload["enabled"] = (strings.ToLower(fields[2]) == "on" || fields[2] == "true" || fields[2] == "1")
	case "tx":
		if len(fields) < 2 {
			return "", fmt.Errorf("用法: tx <hex...> 或 tx <alias> <hex...>")
		}
		payload["type"] = "ble_write"
		// If second token is not a 2-char hex byte, treat it as alias
		if len(fields) >= 3 && !isHexToken(fields[1]) {
			payload["alias"] = fields[1]
			payload["hex"] = strings.Join(fields[2:], " ")
		} else {
			payload["alias"] = "tx"
			payload["hex"] = strings.Join(fields[1:], " ")
		}
	case "utf8":
		if len(fields) < 3 {
			return "", fmt.Errorf("用法: utf8 <alias> <text>")
		}
		payload["type"] = "ble_write"
		payload["alias"] = fields[1]
		idx := strings.Index(line, fields[1])
		text := strings.TrimSpace(line[idx+len(fields[1]):])
		payload["utf8"] = text
	case "action":
		if len(fields) < 2 {
			return "", fmt.Errorf("用法: action <name> [json_value]")
		}
		payload["type"] = "action"
		payload["action"] = fields[1]
		if len(fields) >= 3 {
			rawVal := strings.Join(fields[2:], " ")
			var parsed any
			if json.Unmarshal([]byte(rawVal), &parsed) == nil {
				payload["value"] = parsed
			} else {
				payload["value"] = rawVal
			}
		}
	case "reload":
		if len(fields) < 2 {
			return "", fmt.Errorf("用法: reload <profile-dir>")
		}
		pkg, err := LoadProfileDir(fields[1], "lan")
		if err != nil {
			return "", err
		}
		blob, err := EncodePackageBinary(pkg, true)
		if err != nil {
			return "", err
		}
		payload["type"] = "reload"
		payload["packageBase64"] = base64.StdEncoding.EncodeToString(blob)
	default:
		return "", fmt.Errorf("未知交互命令: %s", verb)
	}

	b, err := json.Marshal(payload)
	return string(b), err
}

func isHexToken(s string) bool {
	if len(s) != 2 {
		return false
	}
	for _, r := range s {
		if !((r >= '0' && r <= '9') || (r >= 'a' && r <= 'f') || (r >= 'A' && r <= 'F')) {
			return false
		}
	}
	return true
}

func printPrettyWSEvent(raw []byte) {
	var m map[string]any
	if json.Unmarshal(raw, &m) != nil {
		fmt.Println(string(raw))
		return
	}
	t, _ := m["type"].(string)
	switch t {
	case "ble_rx":
		alias, _ := m["alias"].(string)
		hexStr, _ := m["hex"].(string)
		if dec, ok := m["decoded"]; ok && dec != nil {
			decBytes, _ := json.Marshal(dec)
			fmt.Printf("[BLE RX] %-6s HEX=[%s] DECODED=%s\n", alias, hexStr, string(decBytes))
		} else {
			fmt.Printf("[BLE RX] %-6s HEX=[%s]\n", alias, hexStr)
		}
	case "ble_tx":
		alias, _ := m["alias"].(string)
		hexStr, _ := m["hex"].(string)
		fmt.Printf("[BLE TX] %-6s HEX=[%s]\n", alias, hexStr)
	case "ack":
		ok, _ := m["ok"].(bool)
		if ok {
			fmt.Printf("[ACK OK] %v %v\n", m["id"], m["detail"])
		} else {
			fmt.Printf("[ACK ERR] %v %v\n", m["id"], m["error"])
		}
	default:
		fmt.Printf("[%s] %s\n", strings.ToUpper(t), string(raw))
	}
}
