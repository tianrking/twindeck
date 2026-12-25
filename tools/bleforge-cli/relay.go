package main

import (
	"bufio"
	"crypto/sha1"
	"encoding/base64"
	"encoding/binary"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"strings"
	"sync"
)

type RelayServer struct {
	Token string

	mu       sync.RWMutex
	packages map[string][]byte
	clients  map[string]map[*wsConn]struct{}
}

type wsConn struct {
	conn net.Conn
	mu   sync.Mutex
}

func (c *wsConn) sendBinary(payload []byte) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	return writeWSFrame(c.conn, 0x02, payload)
}

func (c *wsConn) sendPong(payload []byte) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	return writeWSFrame(c.conn, 0x0A, payload)
}

func NewRelayServer(token string) *RelayServer {
	return &RelayServer{
		Token:    token,
		packages: make(map[string][]byte),
		clients:  make(map[string]map[*wsConn]struct{}),
	}
}

func (s *RelayServer) Handler() http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if s.Token != "" {
			auth := r.Header.Get("Authorization")
			if auth != "Bearer "+s.Token {
				http.Error(w, `{"ok":false,"error":"unauthorized"}`, http.StatusUnauthorized)
				return
			}
		}

		// Expect /api/v1/rooms/{room}/package or /api/v1/rooms/{room}/ws
		trimmed := strings.TrimPrefix(r.URL.Path, "/api/v1/rooms/")
		parts := strings.Split(trimmed, "/")
		if len(parts) != 2 || parts[0] == "" {
			http.Error(w, `{"ok":false,"error":"not found"}`, http.StatusNotFound)
			return
		}
		room, action := parts[0], parts[1]

		switch action {
		case "package":
			if r.Method == http.MethodPost {
				body, err := io.ReadAll(io.LimitReader(r.Body, 4*1024*1024))
				if err != nil || len(body) == 0 {
					http.Error(w, `{"ok":false,"error":"empty body"}`, http.StatusBadRequest)
					return
				}
				s.storeAndBroadcast(room, body)
				w.Header().Set("Content-Type", "application/json")
				_, _ = fmt.Fprintf(w, `{"ok":true,"room":%q,"bytes":%d}`, room, len(body))
				return
			}
			if r.Method == http.MethodGet {
				s.mu.RLock()
				data, ok := s.packages[room]
				s.mu.RUnlock()
				if !ok {
					http.Error(w, `{"ok":false,"error":"no package in room"}`, http.StatusNotFound)
					return
				}
				w.Header().Set("Content-Type", "application/octet-stream")
				_, _ = w.Write(data)
				return
			}
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)

		case "ws":
			s.handleWebSocket(w, r, room)
		default:
			http.NotFound(w, r)
		}
	})
}

func (s *RelayServer) storeAndBroadcast(room string, payload []byte) {
	copied := append([]byte(nil), payload...)
	s.mu.Lock()
	s.packages[room] = copied
	var targets []*wsConn
	for c := range s.clients[room] {
		targets = append(targets, c)
	}
	s.mu.Unlock()

	for _, c := range targets {
		if err := c.sendBinary(copied); err != nil {
			s.removeClient(room, c)
			_ = c.conn.Close()
		}
	}
}

func (s *RelayServer) addClient(room string, c *wsConn) []byte {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.clients[room] == nil {
		s.clients[room] = make(map[*wsConn]struct{})
	}
	s.clients[room][c] = struct{}{}
	return s.packages[room]
}

func (s *RelayServer) removeClient(room string, c *wsConn) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if set := s.clients[room]; set != nil {
		delete(set, c)
	}
}

// RFC 6455 zero-dependency WebSocket server upgrade & read loop
func (s *RelayServer) handleWebSocket(w http.ResponseWriter, r *http.Request, room string) {
	key := r.Header.Get("Sec-WebSocket-Key")
	if key == "" {
		http.Error(w, "missing Sec-WebSocket-Key", http.StatusBadRequest)
		return
	}
	hj, ok := w.(http.Hijacker)
	if !ok {
		http.Error(w, "hijacking not supported", http.StatusInternalServerError)
		return
	}
	conn, bufRW, err := hj.Hijack()
	if err != nil {
		return
	}

	accept := computeWSAccept(key)
	resp := "HTTP/1.1 101 Switching Protocols\r\n" +
		"Upgrade: websocket\r\n" +
		"Connection: Upgrade\r\n" +
		"Sec-WebSocket-Accept: " + accept + "\r\n\r\n"
	if _, err := conn.Write([]byte(resp)); err != nil {
		_ = conn.Close()
		return
	}

	client := &wsConn{conn: conn}
	latest := s.addClient(room, client)
	log.Printf("[RELAY] 房间 [%s] 新设备已订阅 WebSocket", room)
	if len(latest) > 0 {
		_ = client.sendBinary(latest)
	}

	go func() {
		defer func() {
			s.removeClient(room, client)
			_ = conn.Close()
		}()
		readWSLoop(bufRW.Reader, client)
	}()
}

func computeWSAccept(key string) string {
	const guid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
	h := sha1.Sum([]byte(key + guid))
	return base64.StdEncoding.EncodeToString(h[:])
}

func writeWSFrame(w io.Writer, opcode byte, payload []byte) error {
	var hdr []byte
	hdr = append(hdr, 0x80|opcode) // FIN=1
	n := len(payload)
	if n < 126 {
		hdr = append(hdr, byte(n))
	} else if n <= 65535 {
		hdr = append(hdr, 126, byte(n>>8), byte(n))
	} else {
		var ext [8]byte
		binary.BigEndian.PutUint64(ext[:], uint64(n))
		hdr = append(hdr, 127)
		hdr = append(hdr, ext[:]...)
	}
	if _, err := w.Write(hdr); err != nil {
		return err
	}
	_, err := w.Write(payload)
	return err
}

func readWSLoop(r *bufio.Reader, c *wsConn) {
	for {
		var h [2]byte
		if _, err := io.ReadFull(r, h[:]); err != nil {
			return
		}
		opcode := h[0] & 0x0F
		masked := (h[1] & 0x80) != 0
		length := uint64(h[1] & 0x7F)
		if length == 126 {
			var ext [2]byte
			if _, err := io.ReadFull(r, ext[:]); err != nil {
				return
			}
			length = uint64(binary.BigEndian.Uint16(ext[:]))
		} else if length == 127 {
			var ext [8]byte
			if _, err := io.ReadFull(r, ext[:]); err != nil {
				return
			}
			length = binary.BigEndian.Uint64(ext[:])
		}
		var maskKey [4]byte
		if masked {
			if _, err := io.ReadFull(r, maskKey[:]); err != nil {
				return
			}
		}
		if length > 4*1024*1024 {
			return
		}
		payload := make([]byte, length)
		if _, err := io.ReadFull(r, payload); err != nil {
			return
		}
		if masked {
			for i := range payload {
				payload[i] ^= maskKey[i%4]
			}
		}
		switch opcode {
		case 0x08: // Close
			return
		case 0x09: // Ping
			_ = c.sendPong(payload)
		}
	}
}
