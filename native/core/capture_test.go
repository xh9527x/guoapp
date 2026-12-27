package core

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func captureTestDownloader(t *testing.T, settings captureSettings) (*Downloader, string) {
	t.Helper()
	directory := t.TempDir()
	recorder := newCaptureRecorder(directory)
	if _, err := recorder.saveSettings(settings); err != nil {
		t.Fatal(err)
	}
	downloader := &Downloader{
		cfg:     Config{dataDir: directory, Retries: 1},
		client:  http.DefaultClient,
		limiter: newRequestLimiter(3, 0),
		capture: recorder,
	}
	return downloader, directory
}

func TestCaptureSettingsPersistAndNormalize(t *testing.T) {
	directory := t.TempDir()
	recorder := newCaptureRecorder(directory)
	if got := recorder.currentSettings(); got.Enabled || got.CapacityMB != 100 || got.Scope != captureScopeModule || !got.Mask {
		t.Fatalf("defaults = %+v, want disabled/100MB/module/mask", got)
	}
	saved, err := recorder.saveSettings(captureSettings{Enabled: true, CapacityMB: 9999, Scope: "bogus", Mask: false})
	if err != nil {
		t.Fatal(err)
	}
	if saved.CapacityMB != captureMaxMB || saved.Scope != captureScopeModule {
		t.Fatalf("normalized = %+v", saved)
	}
	reloaded := newCaptureRecorder(directory)
	if got := reloaded.currentSettings(); !got.Enabled || got.CapacityMB != captureMaxMB || got.Mask {
		t.Fatalf("persisted settings = %+v", got)
	}
}

func TestCaptureRecordTruncateBinarySearchClear(t *testing.T) {
	downloader, _ := captureTestDownloader(t, captureSettings{Enabled: true, CapacityMB: 100, Scope: captureScopeModule, Mask: true})
	session := captureSession{ID: "cap-test", Source: "sextb", Action: "detail", Module: true}

	big := strings.Repeat("x", captureBodyLimit+1000)
	downloader.captureRecord(session, captureRecord{
		Kind: "fetchText", Method: "GET", URL: "https://sextb.net/e/1?token=secret",
		Status: 200, ContentType: "text/html", ResponseBody: big,
	})
	downloader.captureRecord(session, captureRecord{
		Kind: "fetch", Method: "GET", URL: "https://cdn.example/cover.jpg",
		Status: 200, ContentType: "image/jpeg", ResponseBody: "\xff\xd8\xff\x00binary",
	})

	records, stats, err := downloader.capture.list("")
	if err != nil || len(records) != 2 || stats.Count != 2 || stats.TotalBytes == 0 {
		t.Fatalf("list = %d records stats %+v err %v", len(records), stats, err)
	}
	// 列表不带体；详情带截断后的体与原始大小。
	if records[1].ResponseBody != "" {
		t.Fatal("list must not carry bodies")
	}
	full, err := downloader.capture.get(records[1].ID)
	if err != nil {
		t.Fatal(err)
	}
	if !full.Truncated || len(full.ResponseBody) != captureBodyLimit || full.ResponseSize != int64(len(big)) {
		t.Fatalf("truncation = truncated %v len %d size %d", full.Truncated, len(full.ResponseBody), full.ResponseSize)
	}
	if !strings.Contains(full.URL, "token=secret") {
		t.Fatalf("capture must keep full URL with query, got %s", full.URL)
	}
	binary, err := downloader.capture.get(records[0].ID)
	if err != nil {
		t.Fatal(err)
	}
	if !binary.Binary || binary.ResponseBody != "" || binary.ResponseSize == 0 {
		t.Fatalf("binary record = %+v", binary)
	}
	// 响应体参与搜索。
	found, _, err := downloader.capture.list(strings.Repeat("x", 64))
	if err != nil || len(found) != 1 {
		t.Fatalf("body search = %d err %v", len(found), err)
	}
	if err := downloader.capture.clear(); err != nil {
		t.Fatal(err)
	}
	if stats := downloader.capture.stats(); stats.Count != 0 || stats.TotalBytes != 0 {
		t.Fatalf("after clear stats = %+v", stats)
	}
}

func TestCaptureRollingEviction(t *testing.T) {
	downloader, _ := captureTestDownloader(t, captureSettings{Enabled: true, CapacityMB: captureMinMB, Scope: captureScopeModule, Mask: true})
	downloader.capture.capacityOverride = 16 << 10 // 16KB，测淘汰
	session := captureSession{ID: "cap-evict", Source: "sextb", Action: "catalog", Module: true}
	for i := 0; i < 10; i++ {
		downloader.captureRecord(session, captureRecord{
			Kind: "fetchText", URL: "https://sextb.net/list", Status: 200,
			ContentType: "text/html", ResponseBody: strings.Repeat("y", 4096),
		})
	}
	stats := downloader.capture.stats()
	if stats.Count >= 10 || stats.TotalBytes > 16<<10 {
		t.Fatalf("after eviction stats = %+v, want count<10 and bytes<=16KB", stats)
	}
	records, _, err := downloader.capture.list("")
	if err != nil || len(records) != stats.Count {
		t.Fatalf("list after eviction = %d want %d err %v", len(records), stats.Count, err)
	}
}

func TestCaptureGates(t *testing.T) {
	// 关：零记录。
	downloader, _ := captureTestDownloader(t, captureSettings{Enabled: false, CapacityMB: 100, Scope: captureScopeModule, Mask: true})
	downloader.captureRecord(captureSession{ID: "cap-1", Source: "sextb", Action: "detail", Module: true},
		captureRecord{Kind: "fetchText", URL: "https://sextb.net/"})
	if stats := downloader.capture.stats(); stats.Count != 0 {
		t.Fatalf("disabled capture recorded %d", stats.Count)
	}
	// 默认只模块：内置站源不记；scope=all 才记。
	downloader, _ = captureTestDownloader(t, captureSettings{Enabled: true, CapacityMB: 100, Scope: captureScopeModule, Mask: true})
	downloader.captureRecord(captureSession{ID: "cap-2", Source: "hongguo", Action: "catalog", Module: false},
		captureRecord{Kind: "fetchText", URL: "https://example.com/"})
	if stats := downloader.capture.stats(); stats.Count != 0 {
		t.Fatalf("module-only scope recorded builtin %d", stats.Count)
	}
	if _, err := downloader.capture.saveSettings(captureSettings{Enabled: true, CapacityMB: 100, Scope: captureScopeAll, Mask: true}); err != nil {
		t.Fatal(err)
	}
	downloader.captureRecord(captureSession{ID: "cap-2", Source: "hongguo", Action: "catalog", Module: false},
		captureRecord{Kind: "fetchText", URL: "https://example.com/"})
	if stats := downloader.capture.stats(); stats.Count != 1 {
		t.Fatalf("scope=all recorded %d, want 1", stats.Count)
	}
	// 无痕：抓包显式开启时也记（all 与 adult 两档都不挡）。
	downloader.setIncognitoMode("all")
	downloader.captureRecord(captureSession{ID: "cap-3", Source: "sextb", Action: "detail", Module: true},
		captureRecord{Kind: "fetchText", URL: "https://sextb.net/"})
	if stats := downloader.capture.stats(); stats.Count != 2 {
		t.Fatalf("incognito all not recorded, count %d want 2", stats.Count)
	}
	downloader.setIncognitoMode("adult")
	downloader.captureRecord(captureSession{ID: "cap-4", Source: "sextb", Action: "detail", Module: true},
		captureRecord{Kind: "fetchText", URL: "https://sextb.net/"})
	if stats := downloader.capture.stats(); stats.Count != 3 {
		t.Fatalf("incognito adult not recorded, count %d want 3", stats.Count)
	}
}

func TestCaptureHostFetchTextPlaylist(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(writer http.ResponseWriter, request *http.Request) {
		switch request.URL.Path {
		case "/api":
			writer.Header().Set("Content-Type", "application/json")
			writer.Header().Set("X-Upstream", "yes")
			_, _ = writer.Write([]byte(`{"ok":true,"token":"abc"}`))
		case "/page":
			writer.Header().Set("Content-Type", "text/html")
			_, _ = writer.Write([]byte("<html>detail page</html>"))
		case "/list.m3u8":
			writer.Header().Set("Content-Type", "application/vnd.apple.mpegurl")
			_, _ = writer.Write([]byte("#EXTM3U\n#EXTINF:4,\nseg1.ts\n#EXT-X-ENDLIST\n"))
		default:
			http.NotFound(writer, request)
		}
	}))
	defer server.Close()

	downloader, _ := captureTestDownloader(t, captureSettings{Enabled: true, CapacityMB: 100, Scope: captureScopeModule, Mask: true})
	ctx := withCaptureSession(context.Background(), captureSession{ID: "cap-host", Source: "sextb", Action: "detail", Module: true})

	if _, err := downloader.Fetch(ctx, HTTPRequest{
		Label: "test", Method: "POST", URL: server.URL + "/api?sign=xyz",
		Header: map[string]string{"Cookie": "session=1"}, Body: []byte(`{"q":1}`),
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := downloader.FetchText(ctx, TextRequest{URL: server.URL + "/page", Referer: server.URL + "/", Cookie: "a=b"}); err != nil {
		t.Fatal(err)
	}
	if _, _, err := downloader.FetchPlaylist(ctx, server.URL+"/list.m3u8", server.URL+"/page", nil, MediaTransform{}); err != nil {
		t.Fatal(err)
	}

	records, _, err := downloader.capture.list("")
	if err != nil || len(records) != 3 {
		t.Fatalf("records = %d err %v", len(records), err)
	}
	kinds := map[string]captureRecord{}
	for _, record := range records {
		if record.SessionID != "cap-host" || record.Source != "sextb" || record.Action != "detail" {
			t.Fatalf("session fields = %+v", record)
		}
		full, err := downloader.capture.get(record.ID)
		if err != nil {
			t.Fatal(err)
		}
		kinds[record.Kind] = full
	}
	fetch := kinds["fetch"]
	if fetch.Method != "POST" || fetch.Status != 200 || !strings.Contains(fetch.URL, "sign=xyz") ||
		fetch.RequestHeaders["Cookie"][0] != "session=1" || fetch.RequestBody != `{"q":1}` ||
		!strings.Contains(fetch.ResponseBody, `"token":"abc"`) || fetch.ResponseHeaders["X-Upstream"][0] != "yes" {
		t.Fatalf("fetch record = %+v", fetch)
	}
	text := kinds["fetchText"]
	if text.Status != 200 || !strings.Contains(text.ResponseBody, "detail page") ||
		text.RequestHeaders["Cookie"][0] != "a=b" {
		t.Fatalf("fetchText record = %+v", text)
	}
	playlist := kinds["fetchPlaylist"]
	if playlist.Status != 200 || !strings.Contains(playlist.ResponseBody, "#EXTM3U") {
		t.Fatalf("fetchPlaylist record = %+v", playlist)
	}
}

func TestCaptureStreamUpstreamPlaylistPlayer(t *testing.T) {
	upstream := httptest.NewServer(http.HandlerFunc(func(writer http.ResponseWriter, request *http.Request) {
		switch request.URL.Path {
		case "/index.m3u8":
			writer.Header().Set("Content-Type", "application/vnd.apple.mpegurl")
			_, _ = writer.Write([]byte("#EXTM3U\n#EXTINF:4,\nseg1.ts?sign=1\n#EXT-X-ENDLIST\n"))
		case "/seg1.ts":
			writer.Header().Set("Content-Type", "video/mp2t")
			_, _ = writer.Write([]byte("segment-bytes"))
		default:
			http.NotFound(writer, request)
		}
	}))
	defer upstream.Close()

	downloader, _ := captureTestDownloader(t, captureSettings{Enabled: true, CapacityMB: 100, Scope: captureScopeAll, Mask: true})
	stream, err := newNativeStreamServer(downloader)
	if err != nil {
		t.Fatal(err)
	}
	entry, token := stream.nativeOpen("sextb", ProviderMedia{URL: upstream.URL + "/index.m3u8", Referer: upstream.URL + "/"}, "cap-stream")
	defer stream.nativeRelease(token)

	response, err := http.Get(entry)
	if err != nil {
		t.Fatal(err)
	}
	body := make([]byte, 4096)
	n, _ := response.Body.Read(body)
	response.Body.Close()
	rewritten := string(body[:n])
	if response.StatusCode != 200 || !strings.Contains(rewritten, token) {
		t.Fatalf("playlist via proxy = %d %q", response.StatusCode, rewritten)
	}
	// 播放器拉分片。
	segmentURL := ""
	for _, line := range strings.Split(rewritten, "\n") {
		if strings.HasPrefix(line, "http") {
			segmentURL = line
		}
	}
	if segmentURL == "" {
		t.Fatalf("no segment URL in rewritten playlist %q", rewritten)
	}
	segmentResponse, err := http.Get(segmentURL)
	if err != nil {
		t.Fatal(err)
	}
	segmentResponse.Body.Close()
	if segmentResponse.StatusCode != 200 {
		t.Fatalf("segment status %d", segmentResponse.StatusCode)
	}

	records, _, err := downloader.capture.list("")
	if err != nil {
		t.Fatal(err)
	}
	byKind := map[string][]captureRecord{}
	for _, record := range records {
		if record.SessionID != "cap-stream" {
			t.Fatalf("stream record session = %q, want cap-stream (%+v)", record.SessionID, record)
		}
		full, err := downloader.capture.get(record.ID)
		if err != nil {
			t.Fatal(err)
		}
		byKind[record.Kind] = append(byKind[record.Kind], full)
	}
	if len(byKind["stream"]) < 2 {
		t.Fatalf("upstream records = %d, want playlist+segment", len(byKind["stream"]))
	}
	playlist := byKind["playlist"]
	if len(playlist) != 1 || !strings.Contains(playlist[0].ResponseBody, "seg1.ts?sign=1") ||
		!strings.Contains(playlist[0].RewrittenBody, token) {
		t.Fatalf("playlist record = %+v", playlist)
	}
	if len(byKind["player"]) != 2 {
		t.Fatalf("player records = %d, want 2", len(byKind["player"]))
	}
	for _, player := range byKind["player"] {
		if player.Status != 200 {
			t.Fatalf("player record = %+v", player)
		}
	}
	// 分片 upstream 只记元数据不存体。
	for _, upstreamRecord := range byKind["stream"] {
		if strings.Contains(upstreamRecord.URL, "seg1.ts") && upstreamRecord.ResponseBody != "" {
			t.Fatalf("segment upstream must not store body: %+v", upstreamRecord)
		}
	}
}
