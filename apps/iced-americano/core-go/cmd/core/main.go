package main

import (
	"flag"
	"fmt"
	"os"
	"os/signal"
	"path/filepath"
	"runtime/debug"
	"syscall"
	"time"

	"github.com/metacubex/mihomo/component/iface"
	"github.com/metacubex/mihomo/component/resolver"
	constant "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/hub"
	"github.com/metacubex/mihomo/hub/executor"
	"github.com/metacubex/mihomo/hub/route"
	"github.com/metacubex/mihomo/log"
)

func raiseNoFileLimit() {
	var rl syscall.Rlimit
	if err := syscall.Getrlimit(syscall.RLIMIT_NOFILE, &rl); err != nil {
		return
	}
	const desired uint64 = 65536
	target := desired
	if rl.Max != syscall.RLIM_INFINITY && rl.Max < target {
		target = rl.Max
	}
	origCur := rl.Cur
	if origCur < target {
		rl.Cur = target
		if err := syscall.Setrlimit(syscall.RLIMIT_NOFILE, &rl); err != nil {
			// Fallback for macOS kernels capping soft limit at kern.maxfilesperproc (commonly 10240-24576)
			for _, fb := range []uint64{24576, 10240, 4096} {
				if origCur < fb {
					rl.Cur = fb
					if syscall.Setrlimit(syscall.RLIMIT_NOFILE, &rl) == nil {
						break
					}
				}
			}
		}
	}
}

func main() {
	// Keep RSS tight on Apple Silicon even under heavy multi-Gbps bursts,
	// and raise RLIMIT_NOFILE so 24/7 multi-app usage never hits macOS's 256-FD soft cap.
	raiseNoFileLimit()
	debug.SetMemoryLimit(160 << 20)

	homeDir := flag.String("d", "", "home directory for geoip & cache")
	configPath := flag.String("f", "", "config yaml file path")
	extCtl := flag.String("ext-ctl", "", "external controller host:port")
	secret := flag.String("secret", "", "external controller bearer secret")
	parentPID := flag.Int("parent-pid", 0, "optional parent PID watchdog")
	showVersion := flag.Bool("version", false, "print core version and exit")
	flag.Parse()

	if *showVersion {
		fmt.Println(constant.Version)
		return
	}

	if *homeDir != "" {
		if err := os.MkdirAll(*homeDir, 0o755); err != nil {
			fmt.Fprintf(os.Stderr, "mkdir home failed: %v\n", err)
			os.Exit(1)
		}
		constant.SetHomeDir(*homeDir)
	}

	if *configPath == "" {
		fmt.Fprintln(os.Stderr, "missing -f config path")
		os.Exit(1)
	}

	raw, err := os.ReadFile(*configPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "read config failed: %v\n", err)
		os.Exit(1)
	}

	route.SetEmbedMode(false)

	opts := []hub.Option{}
	if *extCtl != "" {
		opts = append(opts, hub.WithExternalController(*extCtl))
	}
	if *secret != "" {
		opts = append(opts, hub.WithSecret(*secret))
	}

	if err := hub.Parse(raw, opts...); err != nil {
		// Self-heal corrupted bbolt cache.db if needed and retry once.
		if *homeDir != "" {
			cachePath := filepath.Join(*homeDir, "cache.db")
			if _, statErr := os.Stat(cachePath); statErr == nil {
				_ = os.Remove(cachePath)
				if retryErr := hub.Parse(raw, opts...); retryErr == nil {
					err = nil
				} else {
					err = retryErr
				}
			}
		}
		if err != nil {
			fmt.Fprintf(os.Stderr, "parse config failed: %v\n", err)
			os.Exit(1)
		}
	}

	log.Infoln("[IcedAmericano] core %s ready on %s", constant.Version, *extCtl)
	fmt.Fprintf(os.Stdout, "READY %s\n", constant.Version)
	_ = os.Stdout.Sync()

	// Parent PID watchdog: ensures zero orphan processes if UI terminates unexpectedly.
	stopCh := make(chan struct{})
	if *parentPID > 1 {
		go func(ppid int) {
			ticker := time.NewTicker(1500 * time.Millisecond)
			defer ticker.Stop()
			for {
				select {
				case <-stopCh:
					return
				case <-ticker.C:
					if err := syscall.Kill(ppid, 0); err != nil {
						log.Warnln("[IcedAmericano] parent pid %d exited, shutting down cleanly", ppid)
						shutdownGracefully()
						os.Exit(0)
					}
				}
			}
		}(*parentPID)
	}

	sigCh := make(chan os.Signal, 2)
	signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM, syscall.SIGHUP)
	for sig := range sigCh {
		if sig == syscall.SIGHUP {
			// Triggered on network change or macOS wake-from-sleep.
			iface.FlushCache()
			resolver.ClearCache()
			debug.FreeOSMemory()
			log.Infoln("[IcedAmericano] flushed interface, DNS caches & reclaimed idle heap")
			continue
		}
		break
	}

	close(stopCh)
	shutdownGracefully()
}

func shutdownGracefully() {
	route.ReCreateServer(&route.Config{})
	executor.Shutdown()
}
