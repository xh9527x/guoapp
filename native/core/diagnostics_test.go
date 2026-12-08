package core

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestTraceIDRoundTrip(t *testing.T) {
	ctx := context.Background()
	if got := traceIDFrom(ctx); got != "" {
		t.Fatalf("empty context should have no trace id, got %q", got)
	}
	ctx = withTraceID(ctx, "tr-abc123")
	if got := traceIDFrom(ctx); got != "tr-abc123" {
		t.Fatalf("trace id round trip failed, got %q", got)
	}
	if got := traceIDFrom(withTraceID(ctx, "")); got != "tr-abc123" {
		t.Fatalf("empty trace id must not overwrite, got %q", got)
	}
}

func TestDiagnosticEventTraceID(t *testing.T) {
	directory := t.TempDir()
	log := newDiagnosticLog(directory)
	event := diagnosticEvent{
		Event: "module.fetch", Level: "info", Source: "sextb", TraceID: "tr-abc123",
		Host: "sextb.net", Message: "fetchText https://sextb.net/ajax/player?token=secret ok 123ms",
	}
	if err := log.write(event); err != nil {
		t.Fatal(err)
	}
	raw, err := os.ReadFile(log.path)
	if err != nil {
		t.Fatal(err)
	}
	// traceId 必须落盘；query 里的 token 必须被脱敏（recordDiagnostic 不脱敏，
	// 脱敏发生在 recordDiagnostic 调用处——这里直接验 write 不脱敏不保证，
	// 所以只验 traceId；脱敏由 TestRecordDiagnosticRedactsQuery 覆盖）。
	if !strings.Contains(string(raw), `"traceId":"tr-abc123"`) {
		t.Fatalf("traceId missing in log line: %s", raw)
	}
}

func TestRecordDiagnosticRedactsQuery(t *testing.T) {
	directory := t.TempDir()
	downloader := &Downloader{diagnostics: newDiagnosticLog(directory)}
	downloader.recordDiagnostic(diagnosticEvent{
		Event: "module.fetch", Level: "info", Source: "sextb", TraceID: "tr-abc123",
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
