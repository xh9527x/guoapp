package core

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestCaptureSessionRoundTrip(t *testing.T) {
	ctx := context.Background()
	if _, ok := captureSessionFrom(ctx); ok {
		t.Fatal("empty context should have no capture session")
	}
	ctx = withCaptureSession(ctx, captureSession{ID: "cap-abc123", Source: "sextb", Action: "detail", Module: true})
	session, ok := captureSessionFrom(ctx)
	if !ok || session.ID != "cap-abc123" || session.Action != "detail" || !session.Module {
		t.Fatalf("capture session round trip failed, got %+v ok=%v", session, ok)
	}
	// 空 id 自动生成，动作切换时沿用同一会话 id 串联。
	ctx = withCaptureSession(ctx, captureSession{ID: session.ID, Source: "sextb", Action: "resolve", Module: true})
	if got := captureSessionIDOf(ctx); got != "cap-abc123" {
		t.Fatalf("session id must survive action switch, got %q", got)
	}
	if got := captureSessionIDOf(withCaptureSession(context.Background(), captureSession{})); got == "" {
		t.Fatal("empty session id must be generated")
	}
}

func TestDiagnosticEventSessionID(t *testing.T) {
	directory := t.TempDir()
	log := newDiagnosticLog(directory)
	event := diagnosticEvent{
		Event: "module.fetch", Level: "info", Source: "sextb", SessionID: "cap-abc123",
		Host: "sextb.net", Message: "fetchText https://sextb.net/ajax/player?token=secret ok 123ms",
	}
	if err := log.write(event); err != nil {
		t.Fatal(err)
	}
	raw, err := os.ReadFile(log.path)
	if err != nil {
		t.Fatal(err)
	}
	// sessionId 必须落盘；query 脱敏由 TestRecordDiagnosticRedactsQuery 覆盖。
	if !strings.Contains(string(raw), `"sessionId":"cap-abc123"`) {
		t.Fatalf("sessionId missing in log line: %s", raw)
	}
}

func TestRecordDiagnosticRedactsQuery(t *testing.T) {
	directory := t.TempDir()
	downloader := &Downloader{diagnostics: newDiagnosticLog(directory)}
	downloader.recordDiagnostic(diagnosticEvent{
		Event: "module.fetch", Level: "info", Source: "sextb", SessionID: "cap-abc123",
		Message: "fetch https://sextb.net/ajax/player?episode=1&pt=secret-token ok 123ms",
	})
	raw, err := os.ReadFile(filepath.Join(directory, "logs", "app.log"))
	if err != nil {
		t.Fatal(err)
	}
	line := string(raw)
	if strings.Contains(line, "secret-token") {
		t.Fatalf("query token leaked into diagnostic log: %s", line)
	}
	if !strings.Contains(line, "sextb.net/ajax/player") {
		t.Fatalf("host+path must stay for debugging: %s", line)
	}
}

func TestDiagnosticLogKeepsTwoFiles(t *testing.T) {
	directory := t.TempDir()
	logDir := filepath.Join(directory, "logs")
	if err := os.Mkdir(logDir, 0700); err != nil {
		t.Fatal(err)
	}
	legacy := filepath.Join(logDir, "app.log.2")
	if err := os.WriteFile(legacy, []byte("legacy"), 0600); err != nil {
		t.Fatal(err)
	}

	log := newDiagnosticLog(directory)
	if _, err := os.Stat(legacy); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("legacy backup still exists or could not be checked: %v", err)
	}
	event := diagnosticEvent{Event: "video.decoder", Message: "hwdec=videotoolbox"}
	if err := log.write(event); err != nil {
		t.Fatal(err)
	}
	for range 2 {
		if err := os.Truncate(log.path, 10*1024*1024); err != nil {
			t.Fatal(err)
		}
		if err := log.write(event); err != nil {
			t.Fatal(err)
		}
	}
	files, err := os.ReadDir(logDir)
	if err != nil {
		t.Fatal(err)
	}
	if len(files) != 2 || files[0].Name() != "app.log" || files[1].Name() != "app.log.1" {
		t.Fatalf("unexpected diagnostic files: %v", files)
	}
	for _, file := range files {
		info, err := file.Info()
		if err != nil {
			t.Fatal(err)
		}
		if info.Size() > 10*1024*1024 {
			t.Errorf("%s exceeds 10 MiB: %d bytes", file.Name(), info.Size())
		}
	}
}
