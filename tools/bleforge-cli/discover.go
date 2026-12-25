package main

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"os/exec"
	"regexp"
	"runtime"
	"strings"
	"time"
)

type DiscoveredDevice struct {
	Name       string `json:"name"`
	Host       string `json:"host"`
	IP         string `json:"ip"`
	Port       int    `json:"port"`
	HTTPURL    string `json:"httpUrl"`
	WSURL      string `json:"wsUrl"`
	ProfileID  string `json:"profileId,omitempty"`
	BLEOnline  bool   `json:"bleConnected"`
}

func DiscoverDevices(timeout time.Duration) ([]DiscoveredDevice, error) {
	if runtime.GOOS != "darwin" {
		return nil, fmt.Errorf("自动 Bonjour 发现当前优先支持 macOS，请直接通过 --target http://<iPhone-IP>:8765 指定")
	}

	seen := map[string]bool{}
	var devices []DiscoveredDevice
	for _, svcType := range []string{"_twindeck._tcp", "_bleforge._tcp"} {
		found := discoverServiceType(svcType, timeout/2)
		for _, d := range found {
			key := fmt.Sprintf("%s:%d", d.IP, d.Port)
			if !seen[key] {
				seen[key] = true
				devices = append(devices, d)
			}
		}
		if len(devices) > 0 {
			break
		}
	}
	return devices, nil
}

func discoverServiceType(svcType string, timeout time.Duration) []DiscoveredDevice {
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()

	cmd := exec.CommandContext(ctx, "dns-sd", "-B", svcType, "local.")
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return nil
	}
	if err := cmd.Start(); err != nil {
		return nil
	}

	dotType := svcType + "."
	instanceNames := map[string]bool{}
	scanner := bufio.NewScanner(stdout)
	for scanner.Scan() {
		line := scanner.Text()
		if !strings.Contains(line, dotType) || !strings.Contains(line, "Add") {
			continue
		}
		idx := strings.Index(line, dotType)
		if idx >= 0 {
			name := strings.TrimSpace(line[idx+len(dotType):])
			if name != "" {
				instanceNames[name] = true
			}
		}
	}
	_ = cmd.Wait()

	var devices []DiscoveredDevice
	for name := range instanceNames {
		dev, err := resolveDNSSDInstance(name, svcType)
		if err != nil {
			continue
		}
		probeHealth(&dev)
		devices = append(devices, dev)
	}
	return devices
}

var lookupHostPortRe = regexp.MustCompile(`can be reached at\s+([^\s:]+):(\d+)`)

func resolveDNSSDInstance(name string, svcType string) (DiscoveredDevice, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 1500*time.Millisecond)
	defer cancel()

	cmd := exec.CommandContext(ctx, "dns-sd", "-L", name, svcType, "local.")
	out, _ := cmd.CombinedOutput()
	m := lookupHostPortRe.FindStringSubmatch(string(out))
	if len(m) < 3 {
		return DiscoveredDevice{}, fmt.Errorf("无法解析服务 %s", name)
	}
	host := strings.TrimSuffix(m[1], ".")
	var port int
	_, _ = fmt.Sscanf(m[2], "%d", &port)

	ip := host
	if ips, err := net.LookupIP(host); err == nil {
		var fallback string
		for _, candidate := range ips {
			if v4 := candidate.To4(); v4 != nil {
				s := v4.String()
				if !strings.HasPrefix(s, "169.254.") {
					ip = s
					break
				}
				if fallback == "" {
					fallback = s
				}
			}
		}
		if ip == host && fallback != "" {
			ip = fallback
		}
	}

	return DiscoveredDevice{
		Name:    name,
		Host:    host,
		IP:      ip,
		Port:    port,
		HTTPURL: fmt.Sprintf("http://%s:%d", ip, port),
		WSURL:   fmt.Sprintf("ws://%s:%d/api/v1/ws", ip, port),
	}, nil
}

func probeHealth(dev *DiscoveredDevice) {
	client := &http.Client{Timeout: 1200 * time.Millisecond}
	resp, err := client.Get(dev.HTTPURL + "/api/v1/health")
	if err != nil {
		return
	}
	defer resp.Body.Close()
	var snap struct {
		ActiveProfileID string `json:"activeProfileID"`
		BLEConnected    bool   `json:"bleConnected"`
	}
	if json.NewDecoder(resp.Body).Decode(&snap) == nil {
		dev.ProfileID = snap.ActiveProfileID
		dev.BLEOnline = snap.BLEConnected
	}
}
