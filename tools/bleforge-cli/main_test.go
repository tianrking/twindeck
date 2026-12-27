package main

import (
	"bufio"
	"bytes"
	"compress/gzip"
	"crypto/sha256"
	"encoding/binary"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestLoadPackAndFirmwareHeader(t *testing.T) {
	pkg, err := LoadProfileDir("../../samples/robot-chassis-lua", "ble_self_describing")
	if err != nil {
		t.Fatalf("LoadProfileDir failed: %v", err)
	}
	blob, err := EncodePackageBinary(pkg, true)
	if err != nil {
		t.Fatalf("EncodePackageBinary failed: %v", err)
	}
	if len(blob) < 2 || blob[0] != 0x1F || blob[1] != 0x8B {
		t.Fatalf("expected gzip header")
	}

	// Verify gzip decompresses back to valid JSON
	gr, err := gzip.NewReader(bytes.NewReader(blob))
	if err != nil {
		t.Fatalf("gzip reader failed: %v", err)
	}
	plain, err := io.ReadAll(gr)
	if err != nil || !bytes.Contains(plain, []byte("eu.w0x7ce.sample.robot-chassis-lua")) {
		t.Fatalf("unexpected decompressed payload: err=%v", err)
	}

	meta := BuildSelfDescribingMeta(blob, 180, true)
	if len(meta) != 48 || string(meta[0:4]) != "BFP1" {
		t.Fatalf("invalid meta header")
	}
	sum := sha256.Sum256(blob)
	if !bytes.Equal(meta[16:48], sum[:]) {
		t.Fatalf("meta SHA256 mismatch")
	}

	hdr, err := GenerateFirmwareHeader(pkg, 180)
	if err != nil || !strings.Contains(hdr, "BLEFORGE_PROFILE_META") || !strings.Contains(hdr, "BLEFORGE_PROFILE_DATA") {
		t.Fatalf("GenerateFirmwareHeader invalid: %v", err)
	}
}

func TestRelayHTTPAndWebSocketBroadcast(t *testing.T) {
	relay := NewRelayServer("devtoken")
	ts := httptest.NewServer(relay.Handler())
	defer ts.Close()

	// Connect raw WebSocket client to /api/v1/rooms/lab/ws
	addr := strings.TrimPrefix(ts.URL, "http://")
	conn, err := net.Dial("tcp", addr)
	if err != nil {
		t.Fatalf("dial failed: %v", err)
	}
	defer conn.Close()

	reqStr := "GET /api/v1/rooms/lab/ws HTTP/1.1\r\n" +
		"Host: " + addr + "\r\n" +
		"Upgrade: websocket\r\n" +
		"Connection: Upgrade\r\n" +
		"Authorization: Bearer devtoken\r\n" +
		"Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n" +
		"Sec-WebSocket-Version: 13\r\n\r\n"
	if _, err := conn.Write([]byte(reqStr)); err != nil {
		t.Fatalf("ws handshake write failed: %v", err)
	}
	br := bufio.NewReader(conn)
	statusLine, err := br.ReadString('\n')
	if err != nil || !strings.Contains(statusLine, "101") {
		t.Fatalf("expected 101 Switching Protocols, got %q (err=%v)", statusLine, err)
	}
	for {
		line, err := br.ReadString('\n')
		if err != nil || line == "\r\n" {
			break
		}
	}

	// POST a package to the room and verify WS receives binary frame
	payload := []byte("BLEFORGE_TEST_PAYLOAD_12345")
	code, _, err := pushHTTP(ts.URL+"/api/v1/rooms/lab/package", "devtoken", payload)
	if err != nil || code != 200 {
		t.Fatalf("POST relay package failed: code=%d err=%v", code, err)
	}

	// Read WS binary frame
	var fh [2]byte
	if _, err := io.ReadFull(br, fh[:]); err != nil {
		t.Fatalf("read ws frame header failed: %v", err)
	}
	if fh[0] != 0x82 {
		t.Fatalf("expected FIN+Binary 0x82, got 0x%02X", fh[0])
	}
	n := int(fh[1] & 0x7F)
	rx := make([]byte, n)
	if _, err := io.ReadFull(br, rx); err != nil {
		t.Fatalf("read ws payload failed: %v", err)
	}
	if !bytes.Equal(rx, payload) {
		t.Fatalf("ws payload mismatch: got %q", string(rx))
	}

	// Verify HTTP GET returns latest package
	getReq, _ := http.NewRequest(http.MethodGet, ts.URL+"/api/v1/rooms/lab/package", nil)
	getReq.Header.Set("Authorization", "Bearer devtoken")
	resp, err := http.DefaultClient.Do(getReq)
	if err != nil || resp.StatusCode != 200 {
		t.Fatalf("GET relay package failed: err=%v", err)
	}
	got, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if !bytes.Equal(got, payload) {
		t.Fatalf("GET payload mismatch")
	}
}

func TestMQTTPublishOnceAgainstMockBroker(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("listen failed: %v", err)
	}
	defer ln.Close()

	var receivedTopic string
	var receivedPayload []byte
	done := make(chan struct{})

	go func() {
		defer close(done)
		c, err := ln.Accept()
		if err != nil {
			return
		}
		defer c.Close()
		// 1. Read CONNECT -> reply CONNACK OK
		hdr, _, err := mqttReadPacket(c)
		if err != nil || (hdr>>4) != 1 {
			return
		}
		_, _ = c.Write([]byte{0x20, 0x02, 0x00, 0x00})
		// 2. Read PUBLISH -> reply PUBACK
		hdr, body, err := mqttReadPacket(c)
		if err != nil || (hdr>>4) != 3 {
			return
		}
		tLen := int(binary.BigEndian.Uint16(body[0:2]))
		receivedTopic = string(body[2 : 2+tLen])
		pid := binary.BigEndian.Uint16(body[2+tLen : 4+tLen])
		receivedPayload = append([]byte(nil), body[4+tLen:]...)
		_, _ = c.Write([]byte{0x40, 0x02, byte(pid >> 8), byte(pid)})
	}()

	wantPayload := []byte{0x1F, 0x8B, 0x08, 0x00, 0xAA, 0xBB}
	if err := MQTTPublishOnce(ln.Addr().String(), "bleforge/test", "u", "p", true, wantPayload); err != nil {
		t.Fatalf("MQTTPublishOnce failed: %v", err)
	}
	<-done
	if receivedTopic != "bleforge/test" || !bytes.Equal(receivedPayload, wantPayload) {
		t.Fatalf("broker mismatch: topic=%q payload=%x", receivedTopic, receivedPayload)
	}
}

func TestWSBridgeClientAndInteractiveCommands(t *testing.T) {
	cmd, err := translateInteractiveLine("tx AA 01 02", "t1")
	if err != nil || !strings.Contains(cmd, `"ble_write"`) || !strings.Contains(cmd, `"AA 01 02"`) {
		t.Fatalf("unexpected tx translation: %s (%v)", cmd, err)
	}
	act, err := translateInteractiveLine("action set_speed 75", "t2")
	if err != nil || !strings.Contains(act, `"set_speed"`) || !strings.Contains(act, `75`) {
		t.Fatalf("unexpected action translation: %s (%v)", act, err)
	}

	// Verify WSBridgeClient connects and receives server binary/text frame cleanly against RelayServer WS
	relay := NewRelayServer("")
	ts := httptest.NewServer(relay.Handler())
	defer ts.Close()

	wsURL := strings.Replace(ts.URL, "http://", "ws://", 1) + "/api/v1/rooms/testbridge/ws"
	client, err := DialWSBridge(wsURL)
	if err != nil {
		t.Fatalf("DialWSBridge failed: %v", err)
	}
	defer client.Close()

	want := []byte("HELLO_BRIDGE_WS")
	code, _, err := pushHTTP(ts.URL+"/api/v1/rooms/testbridge/package", "", want)
	if err != nil || code != 200 {
		t.Fatalf("pushHTTP failed: %d %v", code, err)
	}
	op, got, err := client.ReadMessage()
	if err != nil || op != 0x02 || !bytes.Equal(got, want) {
		t.Fatalf("ReadMessage mismatch: op=0x%02X got=%q err=%v", op, string(got), err)
	}
}

func TestLoadProfileDirEmbedsURDFAndBinarySTLAssets(t *testing.T) {
	pkg, err := LoadProfileDir("../../samples/custom-urdf-robot", "lan")
	if err != nil {
		t.Fatalf("LoadProfileDir custom-urdf-robot failed: %v", err)
	}
	if !strings.Contains(pkg.URDF, "custom_desktop_arm_urdf") {
		t.Fatalf("expected embedded URDF XML, got %q", pkg.URDF)
	}
	stl, ok := pkg.Assets["base_plate.stl"]
	if !ok || len(stl) != 684 {
		t.Fatalf("expected embedded base_plate.stl (684 bytes), got ok=%v len=%d", ok, len(stl))
	}
	if pkg.Manifest.Model3D != "custom" {
		t.Fatalf("expected model3D=custom, got %q", pkg.Manifest.Model3D)
	}

	blob, err := EncodePackageBinary(pkg, true)
	if err != nil || len(blob) < 60 {
		t.Fatalf("EncodePackageBinary failed: len=%d err=%v", len(blob), err)
	}
	gr, err := gzip.NewReader(bytes.NewReader(blob))
	if err != nil {
		t.Fatalf("gzip decode failed: %v", err)
	}
	plain, _ := io.ReadAll(gr)
	if !bytes.Contains(plain, []byte(`"urdf"`)) || !bytes.Contains(plain, []byte(`"base_plate.stl"`)) {
		t.Fatalf("compressed payload missing urdf or stl assets")
	}
}

func TestNestedOBJWatchAndDuplicateBasenames(t *testing.T) {
	dir := t.TempDir()
	for _, file := range []string{"manifest.json", "protocol.lua"} {
		data, err := os.ReadFile(filepath.Join("../../samples/custom-urdf-robot", file))
		if err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(dir, file), data, 0600); err != nil {
			t.Fatal(err)
		}
	}
	for _, sub := range []string{"meshes/left", "assets/right"} {
		if err := os.MkdirAll(filepath.Join(dir, sub), 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(dir, sub, "hand.obj"), []byte(sub), 0600); err != nil {
			t.Fatal(err)
		}
	}
	pkg, err := LoadProfileDir(dir, "lan")
	if err != nil {
		t.Fatal(err)
	}
	if string(pkg.Assets["meshes/left/hand.obj"]) != "meshes/left" || string(pkg.Assets["assets/right/hand.obj"]) != "assets/right" {
		t.Fatalf("mesh paths lost: %v", pkg.Assets)
	}
	before, err := ComputeDirFingerprint(dir)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "assets/right/hand.obj"), []byte("updated"), 0600); err != nil {
		t.Fatal(err)
	}
	after, err := ComputeDirFingerprint(dir)
	if err != nil || before == after {
		t.Fatalf("watch missed OBJ update: %v", err)
	}
	if err := os.WriteFile(filepath.Join(dir, "assets/right/body.DAE"), []byte("<COLLADA/>"), 0600); err != nil {
		t.Fatal(err)
	}
	daeFingerprint, err := ComputeDirFingerprint(dir)
	if err != nil || daeFingerprint == after {
		t.Fatalf("watch missed DAE addition: %v", err)
	}
	pkg, err = LoadProfileDir(dir, "lan")
	if err != nil || len(pkg.Assets["body.DAE"])+len(pkg.Assets["assets/right/body.DAE"]) == 0 {
		t.Fatalf("package missed DAE addition: %v", err)
	}
}
