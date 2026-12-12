package main

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"net"
	"os"
	"os/signal"
	"strings"
	"syscall"

	"github.com/interset-wq/soundisle/backend/internal/api"
	"github.com/interset-wq/soundisle/backend/internal/corepath"
)

func main() {
	log.SetOutput(os.Stderr)
	var (
		addr    = flag.String("addr", "127.0.0.1:0", "listen address")
		dataDir = flag.String("data-dir", "", "application data directory")
		token   = flag.String("token", "", "API token (generated when empty)")
		tokenF  = flag.String("token-file", "", "read the API token from this file (preferred over --token)")
		asJSON  = flag.Bool("json", true, "print a single JSON line with the listening port")
		managed = flag.String("managed-by", "core", "who started this process (app, cli, core)")
		parent  = flag.Int("parent-pid", 0, "exit when this process is gone (desktop app)")
	)
	flag.Parse()

	dir := *dataDir
	if dir == "" {
		dir = corepath.DataDir()
	}
	if *tokenF != "" {
		raw, err := os.ReadFile(*tokenF)
		if err != nil {
			log.Fatalf("read token file: %v", err)
		}
		*token = strings.TrimSpace(string(raw))
		if *token == "" {
			log.Fatalf("token file %s is empty", *tokenF)
		}
	} else if *token == "" {
		*token = os.Getenv("SOUNDISLE_TOKEN")
	}
	if *token == "" {
		*token = randomToken()
	}
	service, err := api.NewService(dir, *token)
	if err != nil {
		log.Fatalf("start service: %v", err)
	}
	listener, err := service.Start(*addr)
	if err != nil {
		log.Fatalf("listen: %v", err)
	}
	port := service.Port(listener)
	baseURL := "http://" + hostForURL(listener.Addr()) + fmt.Sprintf(":%d", port)

	_, discoveryErr := corepath.WriteDiscovery(corepath.Discovery{
		Port:      port,
		Token:     *token,
		PID:       os.Getpid(),
		BaseURL:   baseURL,
		DataDir:   dir,
		Version:   api.Version,
		ManagedBy: *managed,
	})
	if discoveryErr != nil {
		log.Printf("write discovery file: %v", discoveryErr)
	} else {
		defer corepath.RemoveDiscovery(os.Getpid())
	}

	if *asJSON {
		payload, _ := json.Marshal(map[string]any{
			"port": port, "token": *token, "baseUrl": baseURL, "dataDir": dir,
		})
		fmt.Println(string(payload))
	} else {
		log.Printf("music core listening on %s", baseURL)
	}

	sig := make(chan os.Signal, 1)
	signal.Notify(sig, syscall.SIGINT, syscall.SIGTERM)
	// The desktop app starts the core with --parent-pid. Windows terminates
	// the Flutter process without running Dart cleanup, so the core has to
	// notice its parent is gone and shut down on its own.
	if *parent > 0 {
		go watchParent(*parent, sig)
	}
	<-sig
	_ = listener.Close()
}

func hostForURL(addr net.Addr) string {
	if tcp, ok := addr.(*net.TCPAddr); ok {
		if tcp.IP.IsUnspecified() {
			return "127.0.0.1"
		}
		return tcp.IP.String()
	}
	return "127.0.0.1"
}

func randomToken() string {
	buf := make([]byte, 24)
	_, _ = rand.Read(buf)
	return hex.EncodeToString(buf)
}
