package main

import (
	"bytes"
	"flag"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"
)

func main() {
	if len(os.Args) < 2 {
		printUsage()
		os.Exit(1)
	}

	cmd := os.Args[1]
	args := os.Args[2:]

	var err error
	switch cmd {
	case "validate":
		err = cmdValidate(args)
	case "pack":
		err = cmdPack(args)
	case "discover":
		err = cmdDiscover(args)
	case "bridge":
		err = cmdBridge(args)
	case "push":
		err = cmdPush(args)
	case "watch":
		err = cmdWatch(args)
	case "relay":
		err = cmdRelay(args)
	case "mqtt-push":
		err = cmdMQTTPush(args)
	case "firmware-header":
		err = cmdFirmwareHeader(args)
	case "-h", "--help", "help":
		printUsage()
		return
	default:
		fmt.Fprintf(os.Stderr, "未知命令: %s\n\n", cmd)
		printUsage()
		os.Exit(1)
	}

	if err != nil {
		fmt.Fprintf(os.Stderr, "错误: %v\n", err)
		os.Exit(1)
	}
}

func printUsage() {
	fmt.Println(`BleForge CLI — PC 端配置打包、实时热重载、中继与固件自描述工具

用法:
  bleforge discover [--timeout 2s]
  bleforge bridge [--target ws://<iphone-ip>:8765/api/v1/ws] [--json]
  bleforge validate <dir>
  bleforge pack <dir> [-o out.blepkg] [--plain]
  bleforge push <dir> [--target http://<iphone-ip>:8765 | --relay http://<host>:8787 --room default]
  bleforge watch <dir> [--target ... | --relay ... --room ... | --mqtt host:1883 --topic ...]
  bleforge relay [--addr :8787] [--token secret]
  bleforge mqtt-push <dir> --broker host:1883 --topic bleforge/profiles/default [--user u --pass p --retain]
  bleforge firmware-header <dir> [-o bleforge_profile.h] [--chunk-size 180]`)
}

func cmdValidate(args []string) error {
	if len(args) < 1 {
		return fmt.Errorf("请指定配置目录")
	}
	pkg, err := LoadProfileDir(args[0], "file")
	if err != nil {
		return err
	}
	fmt.Printf("OK: %s (%s) runtime=%s pages=%d\n", pkg.Manifest.Name, pkg.Manifest.ID, pkg.Manifest.Runtime, len(pkg.Manifest.Pages))
	return nil
}

func reorderFlagsFirst(args []string, boolFlags map[string]bool) []string {
	var flags []string
	var positionals []string
	for i := 0; i < len(args); i++ {
		a := args[i]
		if strings.HasPrefix(a, "-") && a != "-" {
			flags = append(flags, a)
			name := strings.TrimLeft(a, "-")
			if !strings.Contains(name, "=") && !boolFlags[name] && i+1 < len(args) {
				i++
				flags = append(flags, args[i])
			}
		} else {
			positionals = append(positionals, a)
		}
	}
	return append(flags, positionals...)
}

func cmdPack(args []string) error {
	fs := flag.NewFlagSet("pack", flag.ContinueOnError)
	outPath := fs.String("o", "", "输出 .blepkg 路径")
	plain := fs.Bool("plain", false, "输出未压缩的明文 JSON")
	if err := fs.Parse(reorderFlagsFirst(args, map[string]bool{"plain": true})); err != nil {
		return err
	}
	if fs.NArg() < 1 {
		return fmt.Errorf("请指定配置目录")
	}
	dir := fs.Arg(0)
	pkg, err := LoadProfileDir(dir, "file")
	if err != nil {
		return err
	}
	data, err := EncodePackageBinary(pkg, !*plain)
	if err != nil {
		return err
	}
	dest := *outPath
	if dest == "" {
		dest = filepath.Base(filepath.Clean(dir)) + ".blepkg"
	}
	if err := os.WriteFile(dest, data, 0644); err != nil {
		return err
	}
	fmt.Printf("已打包 %s (%d 字节, gzip=%v)\n", dest, len(data), !*plain)
	return nil
}

func pushHTTP(url string, token string, payload []byte) (int, string, error) {
	req, err := http.NewRequest(http.MethodPost, url, bytes.NewReader(payload))
	if err != nil {
		return 0, "", err
	}
	req.Header.Set("Content-Type", "application/octet-stream")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	client := &http.Client{Timeout: 10 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return 0, "", err
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(resp.Body)
	return resp.StatusCode, strings.TrimSpace(string(body)), nil
}

func cmdPush(args []string) error {
	fs := flag.NewFlagSet("push", flag.ContinueOnError)
	target := fs.String("target", "", "iOS 局域网地址 (如 http://192.168.1.20:8765)")
	relay := fs.String("relay", "", "Relay 服务器地址 (如 http://127.0.0.1:8787)")
	room := fs.String("room", "default", "Relay 房间名")
	token := fs.String("token", "", "鉴权 Token (可选)")
	if err := fs.Parse(reorderFlagsFirst(args, nil)); err != nil {
		return err
	}
	if fs.NArg() < 1 {
		return fmt.Errorf("请指定配置目录")
	}
	dir := fs.Arg(0)

	if *target == "" && *relay == "" {
		autoTarget, err := resolveAutoTarget("")
		if err != nil {
			return err
		}
		*target = autoTarget
	}

	source := "lan"
	postURL := ""
	if *relay != "" {
		source = "relay"
		postURL = strings.TrimRight(*relay, "/") + "/api/v1/rooms/" + *room + "/package"
	} else {
		postURL = strings.TrimRight(*target, "/") + "/api/v1/reload"
	}

	pkg, err := LoadProfileDir(dir, source)
	if err != nil {
		return err
	}
	blob, err := EncodePackageBinary(pkg, true)
	if err != nil {
		return err
	}

	code, body, err := pushHTTP(postURL, *token, blob)
	if err != nil {
		return err
	}
	if code < 200 || code >= 300 {
		return fmt.Errorf("推送失败 (HTTP %d): %s", code, body)
	}
	fmt.Printf("热重载推送成功 [%s] rev=%s (%d B) -> %s\n", pkg.Manifest.ID, pkg.Revision, len(blob), body)
	return nil
}

func cmdWatch(args []string) error {
	fs := flag.NewFlagSet("watch", flag.ContinueOnError)
	target := fs.String("target", "", "iOS 局域网地址")
	relay := fs.String("relay", "", "Relay 服务器地址")
	room := fs.String("room", "default", "Relay 房间名")
	token := fs.String("token", "", "鉴权 Token")
	mqttBroker := fs.String("mqtt", "", "MQTT Broker (host:port)")
	mqttTopic := fs.String("topic", "bleforge/profiles/default", "MQTT 主题")
	mqttUser := fs.String("user", "", "MQTT 用户名")
	mqttPass := fs.String("pass", "", "MQTT 密码")
	interval := fs.Duration("interval", 300*time.Millisecond, "文件监听轮询周期")
	if err := fs.Parse(reorderFlagsFirst(args, nil)); err != nil {
		return err
	}
	if fs.NArg() < 1 {
		return fmt.Errorf("请指定要监听的配置目录")
	}
	dir := fs.Arg(0)
	if *target == "" && *relay == "" && *mqttBroker == "" {
		return fmt.Errorf("watch 模式至少需要指定 --target、--relay 或 --mqtt 之一")
	}

	triggerPush := func() {
		if *target != "" {
			if err := cmdPush([]string{"--target", *target, "--token", *token, dir}); err != nil {
				log.Printf("[WATCH][LAN] %v", err)
			}
		}
		if *relay != "" {
			if err := cmdPush([]string{"--relay", *relay, "--room", *room, "--token", *token, dir}); err != nil {
				log.Printf("[WATCH][RELAY] %v", err)
			}
		}
		if *mqttBroker != "" {
			if err := cmdMQTTPush([]string{
				"--broker", *mqttBroker,
				"--topic", *mqttTopic,
				"--user", *mqttUser,
				"--pass", *mqttPass,
				"--retain",
				dir,
			}); err != nil {
				log.Printf("[WATCH][MQTT] %v", err)
			}
		}
	}

	log.Printf("开始实时监听目录: %s（保存即自动热推送到手机，按 Ctrl+C 停止）", dir)
	lastFP := ""
	for {
		fp, err := ComputeDirFingerprint(dir)
		if err == nil && fp != lastFP {
			lastFP = fp
			triggerPush()
		}
		time.Sleep(*interval)
	}
}

func cmdRelay(args []string) error {
	fs := flag.NewFlagSet("relay", flag.ContinueOnError)
	addr := fs.String("addr", ":8787", "监听地址")
	token := fs.String("token", "", "可选 Bearer Token")
	if err := fs.Parse(args); err != nil {
		return err
	}
	srv := NewRelayServer(*token)
	log.Printf("BleForge Relay 中继服务器监听在 %s", *addr)
	log.Printf("  PC 推送:   POST http://<host>%s/api/v1/rooms/<room>/package", *addr)
	log.Printf("  手机订阅:  WS   ws://<host>%s/api/v1/rooms/<room>/ws", *addr)
	return http.ListenAndServe(*addr, srv.Handler())
}

func cmdMQTTPush(args []string) error {
	fs := flag.NewFlagSet("mqtt-push", flag.ContinueOnError)
	broker := fs.String("broker", "127.0.0.1:1883", "MQTT Broker 地址")
	topic := fs.String("topic", "bleforge/profiles/default", "MQTT Topic")
	user := fs.String("user", "", "用户名")
	pass := fs.String("pass", "", "密码")
	retain := fs.Bool("retain", true, "是否设置 Retain 标志")
	if err := fs.Parse(reorderFlagsFirst(args, map[string]bool{"retain": true})); err != nil {
		return err
	}
	if fs.NArg() < 1 {
		return fmt.Errorf("请指定配置目录")
	}
	pkg, err := LoadProfileDir(fs.Arg(0), "mqtt")
	if err != nil {
		return err
	}
	blob, err := EncodePackageBinary(pkg, true)
	if err != nil {
		return err
	}
	if err := MQTTPublishOnce(*broker, *topic, *user, *pass, *retain, blob); err != nil {
		return err
	}
	fmt.Printf("MQTT 发布成功 topic=%s rev=%s (%d B, retain=%v)\n", *topic, pkg.Revision, len(blob), *retain)
	return nil
}

func cmdFirmwareHeader(args []string) error {
	fs := flag.NewFlagSet("firmware-header", flag.ContinueOnError)
	outPath := fs.String("o", "bleforge_profile.h", "输出 C 头文件路径")
	chunkSize := fs.Int("chunk-size", 180, "BLE 单片载荷字节数")
	if err := fs.Parse(reorderFlagsFirst(args, nil)); err != nil {
		return err
	}
	if fs.NArg() < 1 {
		return fmt.Errorf("请指定配置目录")
	}
	pkg, err := LoadProfileDir(fs.Arg(0), "ble_self_describing")
	if err != nil {
		return err
	}
	header, err := GenerateFirmwareHeader(pkg, uint16(*chunkSize))
	if err != nil {
		return err
	}
	if err := os.WriteFile(*outPath, []byte(header), 0644); err != nil {
		return err
	}
	fmt.Printf("已生成通道 2 固件头文件: %s (chunkSize=%d)\n", *outPath, *chunkSize)
	return nil
}
