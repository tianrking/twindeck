package main

import (
	"bytes"
	"compress/gzip"
	"crypto/sha256"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"
)

type Manifest struct {
	SchemaVersion int                     `json:"schemaVersion"`
	ID            string                  `json:"id"`
	Name          string                  `json:"name"`
	Version       string                  `json:"version"`
	Category      string                  `json:"category,omitempty"`
	Model3D       string                  `json:"model3D,omitempty"`
	CustomRig     map[string]any          `json:"customRig,omitempty"`
	Description   string                  `json:"description,omitempty"`
	Runtime       string                  `json:"runtime"`
	DeviceFilter  map[string]any          `json:"deviceFilter,omitempty"`
	GATT          map[string]GATTEndpoint `json:"gatt"`
	Pages         []DashboardPage         `json:"pages"`
}

type GATTEndpoint struct {
	Service        string `json:"service"`
	Characteristic string `json:"characteristic"`
	WriteType      string `json:"writeType,omitempty"`
	Notify         *bool  `json:"notify,omitempty"`
}

type DashboardPage struct {
	ID      string           `json:"id"`
	Title   string           `json:"title"`
	Icon    string           `json:"icon,omitempty"`
	Widgets []map[string]any `json:"widgets"`
}

type ProfilePackage struct {
	FormatVersion int               `json:"formatVersion"`
	Manifest      Manifest          `json:"manifest"`
	Script        string            `json:"script"`
	URDF          string            `json:"urdf,omitempty"`
	Assets        map[string][]byte `json:"assets,omitempty"`
	Revision      string            `json:"revision"`
	UpdatedAt     string            `json:"updatedAt"`
	Source        string            `json:"source"`
}

func LoadProfileDir(dir string, source string) (*ProfilePackage, error) {
	manifestPath := filepath.Join(dir, "manifest.json")
	rawManifest, err := os.ReadFile(manifestPath)
	if err != nil {
		return nil, fmt.Errorf("读取 manifest.json 失败: %w", err)
	}

	var manifest Manifest
	if err := json.Unmarshal(rawManifest, &manifest); err != nil {
		return nil, fmt.Errorf("解析 manifest.json 失败: %w", err)
	}

	if err := ValidateManifest(&manifest); err != nil {
		return nil, err
	}

	var script string
	switch manifest.Runtime {
	case "lua":
		b, err := os.ReadFile(filepath.Join(dir, "protocol.lua"))
		if err != nil {
			return nil, fmt.Errorf("runtime=lua 但缺少 protocol.lua: %w", err)
		}
		script = string(b)
	case "js":
		b, err := os.ReadFile(filepath.Join(dir, "protocol.js"))
		if err != nil {
			return nil, fmt.Errorf("runtime=js 但缺少 protocol.js: %w", err)
		}
		script = string(b)
	case "none", "":
		manifest.Runtime = "none"
	default:
		return nil, fmt.Errorf("不支持的 runtime: %s（仅支持 lua / js / none）", manifest.Runtime)
	}

	// Auto-discover optional robot.urdf (or first *.urdf) and STL/OBJ/DAE meshes in root, meshes/ and assets/
	var urdfXML string
	if b, err := os.ReadFile(filepath.Join(dir, "robot.urdf")); err == nil {
		urdfXML = string(b)
	} else if entries, err := os.ReadDir(dir); err == nil {
		for _, e := range entries {
			if !e.IsDir() && strings.EqualFold(filepath.Ext(e.Name()), ".urdf") {
				if b, err := os.ReadFile(filepath.Join(dir, e.Name())); err == nil {
					urdfXML = string(b)
					break
				}
			}
		}
	}

	assets := map[string][]byte{}
	paths, err := profileFiles(dir)
	if err != nil {
		return nil, err
	}
	counts := map[string]int{}
	for _, path := range paths {
		if isMesh(path) {
			counts[strings.ToLower(filepath.Base(path))]++
		}
	}
	for _, path := range paths {
		if !isMesh(path) {
			continue
		}
		data, err := os.ReadFile(filepath.Join(dir, path))
		if err != nil {
			return nil, err
		}
		// Keep legacy basename keys when unambiguous. Two matching filenames
		// in different directories must resolve to separate visual geometries.
		key := filepath.Base(path)
		if counts[strings.ToLower(key)] > 1 {
			key = filepath.ToSlash(path)
		}
		assets[key] = data
	}
	if len(assets) == 0 {
		assets = nil
	}

	now := time.Now().UTC()
	return &ProfilePackage{
		FormatVersion: 1,
		Manifest:      manifest,
		Script:        script,
		URDF:          urdfXML,
		Assets:        assets,
		Revision:      now.Format("20060102-150405"),
		UpdatedAt:     now.Format(time.RFC3339),
		Source:        source,
	}, nil
}

func ValidateManifest(m *Manifest) error {
	if m.SchemaVersion != 1 {
		return fmt.Errorf("不支持的 schemaVersion: %d（期望 1）", m.SchemaVersion)
	}
	if strings.TrimSpace(m.ID) == "" {
		return errors.New("manifest.id 不能为空")
	}
	if strings.TrimSpace(m.Name) == "" {
		return errors.New("manifest.name 不能为空")
	}
	if len(m.Pages) == 0 {
		return errors.New("manifest.pages 至少包含 1 个页面")
	}

	seenPages := map[string]bool{}
	seenWidgets := map[string]bool{}
	for _, p := range m.Pages {
		if p.ID == "" {
			return errors.New("存在缺少 id 的页面")
		}
		if seenPages[p.ID] {
			return fmt.Errorf("重复的页面 id: %s", p.ID)
		}
		seenPages[p.ID] = true
		for _, w := range p.Widgets {
			wid, _ := w["id"].(string)
			if wid == "" {
				return fmt.Errorf("页面 %s 中存在缺少 id 的组件", p.ID)
			}
			if seenWidgets[wid] {
				return fmt.Errorf("重复的组件 id: %s", wid)
			}
			seenWidgets[wid] = true
			if tgt, ok := w["target"].(string); ok && tgt != "" {
				if _, exists := m.GATT[tgt]; !exists {
					return fmt.Errorf("组件 %s 引用了未定义的 gatt 别名: %s", wid, tgt)
				}
			}
		}
	}
	return nil
}

func EncodePackageBinary(pkg *ProfilePackage, compress bool) ([]byte, error) {
	raw, err := json.MarshalIndent(pkg, "", "  ")
	if err != nil {
		return nil, err
	}
	if !compress {
		return raw, nil
	}
	var buf bytes.Buffer
	gw := gzip.NewWriter(&buf)
	if _, err := gw.Write(raw); err != nil {
		return nil, err
	}
	if err := gw.Close(); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}

func BuildSelfDescribingMeta(payload []byte, chunkSize uint16, gzipped bool) []byte {
	totalChunks := uint16((len(payload) + int(chunkSize) - 1) / int(chunkSize))
	sum := sha256.Sum256(payload)
	flags := uint16(0)
	if gzipped {
		flags = 1
	}

	meta := make([]byte, 48)
	copy(meta[0:4], []byte("BFP1"))
	binary.LittleEndian.PutUint16(meta[4:6], 1)
	binary.LittleEndian.PutUint16(meta[6:8], flags)
	binary.LittleEndian.PutUint32(meta[8:12], uint32(len(payload)))
	binary.LittleEndian.PutUint16(meta[12:14], chunkSize)
	binary.LittleEndian.PutUint16(meta[14:16], totalChunks)
	copy(meta[16:48], sum[:])
	return meta
}

func GenerateFirmwareHeader(pkg *ProfilePackage, chunkSize uint16) (string, error) {
	if chunkSize < 20 {
		chunkSize = 180
	}
	blob, err := EncodePackageBinary(pkg, true)
	if err != nil {
		return "", err
	}
	meta := BuildSelfDescribingMeta(blob, chunkSize, true)
	totalChunks := (len(blob) + int(chunkSize) - 1) / int(chunkSize)

	var sb strings.Builder
	sb.WriteString("/* Auto-generated by bleforge firmware-header */\n")
	sb.WriteString(fmt.Sprintf("/* Profile: %s (%s) rev=%s */\n", pkg.Manifest.Name, pkg.Manifest.ID, pkg.Revision))
	sb.WriteString("#ifndef BLEFORGE_PROFILE_H\n#define BLEFORGE_PROFILE_H\n\n")
	sb.WriteString("#include <stdint.h>\n\n")
	sb.WriteString(fmt.Sprintf("#define BLEFORGE_PROFILE_SIZE %dU\n", len(blob)))
	sb.WriteString(fmt.Sprintf("#define BLEFORGE_PROFILE_CHUNK_SIZE %dU\n", chunkSize))
	sb.WriteString(fmt.Sprintf("#define BLEFORGE_PROFILE_TOTAL_CHUNKS %dU\n\n", totalChunks))

	sb.WriteString("static const uint8_t BLEFORGE_PROFILE_META[48] = {\n")
	writeHexArray(&sb, meta)
	sb.WriteString("};\n\n")

	sb.WriteString(fmt.Sprintf("static const uint8_t BLEFORGE_PROFILE_DATA[%d] = {\n", len(blob)))
	writeHexArray(&sb, blob)
	sb.WriteString("};\n\n#endif /* BLEFORGE_PROFILE_H */\n")
	return sb.String(), nil
}

func writeHexArray(sb *strings.Builder, data []byte) {
	for i, b := range data {
		if i%12 == 0 {
			sb.WriteString("    ")
		}
		sb.WriteString(fmt.Sprintf("0x%02X", b))
		if i+1 < len(data) {
			sb.WriteString(", ")
		}
		if (i+1)%12 == 0 || i+1 == len(data) {
			sb.WriteString("\n")
		}
	}
}

func isMesh(path string) bool {
	ext := strings.ToLower(filepath.Ext(path))
	return ext == ".stl" || ext == ".obj" || ext == ".dae"
}

// Use the same deterministic file set for packaging and live reload.
func profileFiles(dir string) ([]string, error) {
	var files []string
	err := filepath.WalkDir(dir, func(path string, entry os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel, err := filepath.Rel(dir, path)
		if err != nil {
			return err
		}
		if entry.IsDir() {
			if rel != "." && filepath.Dir(rel) == "." && rel != "meshes" && rel != "assets" {
				return filepath.SkipDir
			}
			return nil
		}
		if !entry.Type().IsRegular() {
			return nil
		}
		if isMesh(rel) {
			files = append(files, rel)
		} else if filepath.Dir(rel) == "." {
			switch strings.ToLower(filepath.Ext(rel)) {
			case ".json", ".lua", ".js", ".urdf", ".xml":
				files = append(files, rel)
			}
		}
		return nil
	})
	return files, err
}

func ComputeDirFingerprint(dir string) (string, error) {
	h := sha256.New()
	files, err := profileFiles(dir)
	if err != nil {
		return "", err
	}
	for _, path := range files {
		data, err := os.ReadFile(filepath.Join(dir, path))
		if err != nil {
			return "", err
		}
		fmt.Fprintf(h, "%q:%d:", filepath.ToSlash(path), len(data))
		h.Write(data)
	}
	return fmt.Sprintf("%x", h.Sum(nil)), nil
}
