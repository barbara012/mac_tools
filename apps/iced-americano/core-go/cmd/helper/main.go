package main

import (
	"bufio"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"os/signal"
	"os/user"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"

	"golang.org/x/sys/unix"
)

const (
	socketPath     = "/var/run/iced-americano-helper.sock"
	installRoot    = "/Library/Application Support/IcedAmericano"
	pinnedCoreBin  = "/Library/Application Support/IcedAmericano/bin/iced-americano-core"
	tokenFilePath  = "/Library/Application Support/IcedAmericano/helper.token"
	allowedUIDPath = "/Library/Application Support/IcedAmericano/helper.uid"
	helperVersion  = "1.1.0"
)

type Request struct {
	Token      string `json:"token"`
	Cmd        string `json:"cmd"` // ping | status | start | flush | stop
	HomeDir    string `json:"homeDir,omitempty"`
	ConfigPath string `json:"configPath,omitempty"`
	ExtCtl     string `json:"extCtl,omitempty"`
	Secret     string `json:"secret,omitempty"`
	ParentPID  int    `json:"parentPid,omitempty"`
}

type Response struct {
	OK          bool   `json:"ok"`
	Error       string `json:"error,omitempty"`
	Running     bool   `json:"running"`
	PID         int    `json:"pid,omitempty"`
	Version     string `json:"version,omitempty"`
	CoreVersion string `json:"coreVersion,omitempty"`
}

type HelperServer struct {
	opMu         sync.Mutex // Serializes start/stop lifecycle transitions (never held by Wait goroutine)
	stateMu      sync.Mutex // Short-held lock protecting cmd & running state
	cmd          *exec.Cmd
	running      bool
	coreVersion  string
	expectedTok  string
	allowedUID   int
	allowedRoots []string
}

func main() {
	if len(os.Args) > 1 && os.Args[1] == "-version" {
		fmt.Println(helperVersion)
		return
	}

	tokBytes, err := os.ReadFile(tokenFilePath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "helper token missing: %v\n", err)
		os.Exit(1)
	}
	expectedToken := strings.TrimSpace(string(tokBytes))
	if len(expectedToken) < 32 {
		fmt.Fprintln(os.Stderr, "helper token invalid")
		os.Exit(1)
	}

	// Fail closed: allowedUID must be present and valid.
	uidBytes, err := os.ReadFile(allowedUIDPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "helper uid missing: %v\n", err)
		os.Exit(1)
	}
	allowedUID, err := strconv.Atoi(strings.TrimSpace(string(uidBytes)))
	if err != nil || allowedUID < 0 {
		fmt.Fprintf(os.Stderr, "helper uid invalid\n")
		os.Exit(1)
	}

	allowedRoots := resolveAllowedRoots(allowedUID)
	if len(allowedRoots) == 0 {
		fmt.Fprintf(os.Stderr, "failed to resolve allowed support roots for uid %d\n", allowedUID)
		os.Exit(1)
	}

	coreVer := detectCoreVersion()

	_ = os.Remove(socketPath)
	ln, err := net.Listen("unix", socketPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "listen unix failed: %v\n", err)
		os.Exit(1)
	}
	// Restrict socket ownership to allowedUID (and root) with mode 0600 so other local users cannot even connect.
	_ = os.Chown(socketPath, allowedUID, 0)
	_ = os.Chmod(socketPath, 0o600)

	srv := &HelperServer{
		expectedTok:  expectedToken,
		allowedUID:   allowedUID,
		allowedRoots: allowedRoots,
		coreVersion:  coreVer,
	}

	sigCh := make(chan os.Signal, 2)
	signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM)
	go func() {
		<-sigCh
		srv.opMu.Lock()
		srv.stopCoreLocked()
		srv.opMu.Unlock()
		_ = ln.Close()
		_ = os.Remove(socketPath)
		os.Exit(0)
	}()

	for {
		conn, err := ln.Accept()
		if err != nil {
			if errors.Is(err, net.ErrClosed) {
				return
			}
			continue
		}
		go srv.handleConn(conn)
	}
}

func resolveAllowedRoots(uid int) []string {
	roots := []string{}
	addRoot := func(p string) {
		clean := filepath.Clean(p)
		if resolved, err := filepath.EvalSymlinks(clean); err == nil {
			roots = append(roots, resolved)
		} else {
			roots = append(roots, clean)
		}
	}
	if u, err := user.LookupId(strconv.Itoa(uid)); err == nil && u.HomeDir != "" {
		addRoot(filepath.Join(u.HomeDir, "Library", "Application Support", "IcedAmericano"))
	}
	addRoot(installRoot)
	return roots
}

func detectCoreVersion() string {
	out, err := exec.Command(pinnedCoreBin, "-version").Output()
	if err != nil {
		return "unknown"
	}
	return strings.TrimSpace(string(out))
}

func verifyPeerUID(conn net.Conn, allowedUID int) error {
	uc, ok := conn.(*net.UnixConn)
	if !ok {
		return errors.New("not a unix socket")
	}
	rawConn, err := uc.SyscallConn()
	if err != nil {
		return err
	}
	peerUID := -1
	var credErr error
	if err := rawConn.Control(func(fd uintptr) {
		cred, err := unix.GetsockoptXucred(int(fd), unix.SOL_LOCAL, unix.LOCAL_PEERCRED)
		if err != nil {
			credErr = err
			return
		}
		peerUID = int(cred.Uid)
	}); err != nil {
		return err
	}
	if credErr != nil {
		return credErr
	}
	if peerUID != 0 && peerUID != allowedUID {
		return fmt.Errorf("unauthorized peer uid %d", peerUID)
	}
	return nil
}

func (s *HelperServer) handleConn(conn net.Conn) {
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(25 * time.Second))

	// Strict Fail-Closed peer UID verification via Darwin LOCAL_PEERCRED.
	if err := verifyPeerUID(conn, s.allowedUID); err != nil {
		writeResp(conn, Response{OK: false, Error: err.Error()})
		return
	}

	scanner := bufio.NewScanner(conn)
	scanner.Buffer(make([]byte, 0, 16*1024), 64*1024)
	if !scanner.Scan() {
		return
	}

	var req Request
	if err := json.Unmarshal(scanner.Bytes(), &req); err != nil {
		writeResp(conn, Response{OK: false, Error: "invalid json"})
		return
	}

	if subtle.ConstantTimeCompare([]byte(req.Token), []byte(s.expectedTok)) != 1 {
		writeResp(conn, Response{OK: false, Error: "invalid auth token"})
		return
	}

	switch req.Cmd {
	case "ping", "status":
		s.stateMu.Lock()
		resp := Response{
			OK:          true,
			Running:     s.running,
			Version:     helperVersion,
			CoreVersion: s.coreVersion,
		}
		if s.cmd != nil && s.cmd.Process != nil && s.running {
			resp.PID = s.cmd.Process.Pid
		}
		s.stateMu.Unlock()
		writeResp(conn, resp)

	case "start":
		resp := s.startCore(req)
		writeResp(conn, resp)

	case "flush":
		s.stateMu.Lock()
		if s.running && s.cmd != nil && s.cmd.Process != nil {
			_ = s.cmd.Process.Signal(syscall.SIGHUP)
		}
		running := s.running
		s.stateMu.Unlock()
		writeResp(conn, Response{OK: true, Running: running, Version: helperVersion})

	case "stop":
		s.opMu.Lock()
		s.stopCoreLocked()
		s.opMu.Unlock()
		writeResp(conn, Response{OK: true, Running: false, Version: helperVersion})

	default:
		writeResp(conn, Response{OK: false, Error: "unknown cmd"})
	}
}

func (s *HelperServer) validateContainedPath(p string, expectFile bool) (string, error) {
	if p == "" || !filepath.IsAbs(p) {
		return "", errors.New("path must be absolute")
	}
	clean := filepath.Clean(p)
	resolved, err := filepath.EvalSymlinks(clean)
	if err != nil {
		return "", fmt.Errorf("path cannot be resolved: %w", err)
	}
	info, err := os.Stat(resolved)
	if err != nil {
		return "", err
	}
	if expectFile && !info.Mode().IsRegular() {
		return "", errors.New("configPath must be a regular file")
	}
	if !expectFile && !info.IsDir() {
		return "", errors.New("homeDir must be a directory")
	}
	// Verify resolved path is strictly inside one of the allowed roots (no .. escape, no symlink escape).
	for _, root := range s.allowedRoots {
		rel, err := filepath.Rel(root, resolved)
		if err == nil && rel != ".." && !strings.HasPrefix(rel, ".."+string(os.PathSeparator)) {
			return resolved, nil
		}
	}
	return "", errors.New("path outside allowed IcedAmericano directory")
}

func validateLoopbackAddr(addr string) error {
	host, portStr, err := net.SplitHostPort(addr)
	if err != nil || host != "127.0.0.1" {
		return errors.New("extCtl must bind loopback 127.0.0.1:<port>")
	}
	port, err := strconv.Atoi(portStr)
	if err != nil || port < 1024 || port > 65535 {
		return errors.New("extCtl port out of range")
	}
	return nil
}

func (s *HelperServer) startCore(req Request) Response {
	homeDir, err := s.validateContainedPath(req.HomeDir, false)
	if err != nil {
		return Response{OK: false, Error: "invalid homeDir: " + err.Error()}
	}
	cfgPath, err := s.validateContainedPath(req.ConfigPath, true)
	if err != nil {
		return Response{OK: false, Error: "invalid configPath: " + err.Error()}
	}
	if err := validateLoopbackAddr(req.ExtCtl); err != nil {
		return Response{OK: false, Error: err.Error()}
	}
	if _, err := os.Stat(pinnedCoreBin); err != nil {
		return Response{OK: false, Error: "core binary not installed"}
	}

	s.opMu.Lock()
	defer s.opMu.Unlock()

	s.stopCoreLocked()

	args := []string{"-d", homeDir, "-f", cfgPath, "-ext-ctl", req.ExtCtl}
	if req.Secret != "" {
		args = append(args, "-secret", req.Secret)
	}
	if req.ParentPID > 1 {
		args = append(args, "-parent-pid", strconv.Itoa(req.ParentPID))
	}

	cmd := exec.Command(pinnedCoreBin, args...)
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return Response{OK: false, Error: err.Error()}
	}
	stderrBuf := &limitedBuffer{max: 8192}
	cmd.Stderr = stderrBuf

	if err := cmd.Start(); err != nil {
		return Response{OK: false, Error: "launch failed: " + err.Error()}
	}

	s.stateMu.Lock()
	s.cmd = cmd
	s.running = true
	s.stateMu.Unlock()

	// Unbounded-line reader for READY followed by io.Copy discard so stdout pipe can NEVER block.
	readyCh := make(chan struct{}, 1)
	go func() {
		br := bufio.NewReaderSize(stdout, 8192)
		for {
			line, err := br.ReadString('\n')
			if strings.HasPrefix(line, "READY ") {
				select {
				case readyCh <- struct{}{}:
				default:
				}
				break
			}
			if err != nil {
				return
			}
		}
		_, _ = io.Copy(io.Discard, br)
	}()

	// Waiter goroutine uses stateMu (NOT opMu!), eliminating the AB/BA deadlock on early exit!
	exitCh := make(chan error, 1)
	go func(c *exec.Cmd) {
		waitErr := c.Wait()
		s.stateMu.Lock()
		if s.cmd == c {
			s.running = false
			s.cmd = nil
		}
		s.stateMu.Unlock()
		exitCh <- waitErr
	}(cmd)

	select {
	case <-readyCh:
		return Response{
			OK:          true,
			Running:     true,
			PID:         cmd.Process.Pid,
			Version:     helperVersion,
			CoreVersion: s.coreVersion,
		}
	case err := <-exitCh:
		detail := strings.TrimSpace(stderrBuf.String())
		if detail == "" && err != nil {
			detail = err.Error()
		}
		return Response{OK: false, Running: false, Error: detail}
	case <-time.After(18 * time.Second):
		s.stopCoreLocked()
		return Response{OK: false, Running: false, Error: "core start timed out"}
	}
}

func (s *HelperServer) stopCoreLocked() {
	s.stateMu.Lock()
	c := s.cmd
	s.stateMu.Unlock()

	if c == nil || c.Process == nil {
		s.stateMu.Lock()
		s.running = false
		s.cmd = nil
		s.stateMu.Unlock()
		return
	}

	proc := c.Process
	_ = proc.Signal(syscall.SIGTERM)
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		if err := syscall.Kill(proc.Pid, 0); err != nil {
			break
		}
		time.Sleep(50 * time.Millisecond)
	}
	_ = proc.Kill()

	s.stateMu.Lock()
	if s.cmd == c {
		s.running = false
		s.cmd = nil
	}
	s.stateMu.Unlock()
}

type limitedBuffer struct {
	mu  sync.Mutex
	buf []byte
	max int
}

func (b *limitedBuffer) Write(p []byte) (int, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	remain := b.max - len(b.buf)
	if remain > 0 {
		if len(p) > remain {
			b.buf = append(b.buf, p[:remain]...)
		} else {
			b.buf = append(b.buf, p...)
		}
	}
	return len(p), nil
}

func (b *limitedBuffer) String() string {
	b.mu.Lock()
	defer b.mu.Unlock()
	return string(b.buf)
}

func writeResp(conn net.Conn, r Response) {
	data, _ := json.Marshal(r)
	data = append(data, '\n')
	_, _ = conn.Write(data)
}
