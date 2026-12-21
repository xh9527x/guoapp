package core

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"unicode/utf8"
)

// 抓包（2026-12-21 替换播放链追踪）：开关打开后，模块站源的每个请求与响应
// 全文留档（完整 URL/头/体/状态/耗时），按会话 id 串联一次动作的全部请求，
// 供真机直接抓内容页数据写/修模块。数据只存 app 私有目录 logs/capture/，
// 不进备份、不上报；默认只抓模块站源、默认关（关时零记录）。抓包是用户
// 显式开启的调试功能，开启时无痕站源也记录（抓包页明示）；无痕本身行为不变。
// 脱敏在查看/导出时做（Dart 侧），落盘是原文——导出文件含 token，导出前提醒。

const (
	captureBodyLimit     = 512 * 1024 // 单条响应体上限，超了截断并标记
	captureDefaultMB     = 100
	captureMinMB         = 20
	captureMaxMB         = 500
	captureScopeModule   = "module"
	captureScopeAll      = "all"
	captureSettingsFile  = "settings.json"
	captureRecordsSubdir = "records"
)

type captureSettings struct {
	Enabled    bool   `json:"enabled"`
	CapacityMB int    `json:"capacityMb"`
	Scope      string `json:"scope"` // module=只模块站源（默认） all=含内置站源
	Mask       bool   `json:"mask"`  // 查看/导出时脱敏
}

func defaultCaptureSettings() captureSettings {
	return captureSettings{Enabled: false, CapacityMB: captureDefaultMB, Scope: captureScopeModule, Mask: true}
}

func (settings captureSettings) normalized() captureSettings {
	if settings.CapacityMB < captureMinMB {
		settings.CapacityMB = captureMinMB
	}
	if settings.CapacityMB > captureMaxMB {
		settings.CapacityMB = captureMaxMB
	}
	if settings.Scope != captureScopeAll {
		settings.Scope = captureScopeModule
	}
	return settings
}

func (settings captureSettings) capacityBytes() int64 {
	return int64(settings.normalized().CapacityMB) << 20
}

// captureSession 串联一次动作（categories/catalog/search/detail/resolve/stream）
// 内的全部请求。详情页生成的会话 id 随 detail/resolve 透传，同一组能整组导出；
// 其余动作由核心生成。
type captureSession struct {
	ID     string
	Source string
	Action string
	Module bool
}

type captureSessionKey struct{}

func withCaptureSession(ctx context.Context, session captureSession) context.Context {
	if session.ID == "" {
		session.ID = newCaptureSessionID()
	}
	return context.WithValue(ctx, captureSessionKey{}, session)
}

func captureSessionFrom(ctx context.Context) (captureSession, bool) {
	if ctx == nil {
		return captureSession{}, false
	}
	session, ok := ctx.Value(captureSessionKey{}).(captureSession)
	return session, ok && session.ID != ""
}

var captureSequence atomic.Uint64

func newCaptureSessionID() string {
	var raw [6]byte
	if _, err := rand.Read(raw[:]); err == nil {
		return "cap-" + hex.EncodeToString(raw[:])
	}
	return fmt.Sprintf("cap-%d-%d", time.Now().UnixNano(), captureSequence.Add(1))
}

// captureActionName 把模块函数名映射成列表里看得懂的动作名。
func captureActionName(function string) string {
	switch function {
	case "catalogPage":
		return "catalog"
	case "resolveMedia":
		return "resolve"
	default:
		return function
	}
}

type captureRecord struct {
	ID              string              `json:"id"`
	Time            time.Time           `json:"time"`
	SessionID       string              `json:"sessionId"`
	Source          string              `json:"source"`
	Action          string              `json:"action"`
	Kind            string              `json:"kind"` // fetch/fetchText/fetchPlaylist/resolve/stream/playlist/player
	Method          string              `json:"method,omitempty"`
	URL             string              `json:"url,omitempty"`
	FinalURL        string              `json:"finalUrl,omitempty"`
	RequestHeaders  map[string][]string `json:"requestHeaders,omitempty"`
	RequestBody     string              `json:"requestBody,omitempty"`
	RequestSize     int64               `json:"requestSize,omitempty"`
	Status          int                 `json:"status,omitempty"`
	ResponseHeaders map[string][]string `json:"responseHeaders,omitempty"`
	ResponseBody    string              `json:"responseBody,omitempty"`
	ResponseSize    int64               `json:"responseSize,omitempty"`
	ContentType     string              `json:"contentType,omitempty"`
	Truncated       bool                `json:"truncated,omitempty"`
	Binary          bool                `json:"binary,omitempty"`
	RewrittenBody   string              `json:"rewrittenBody,omitempty"` // 清单重写后（与 ResponseBody 对照）
	Detail          string              `json:"detail,omitempty"`        // resolve 的 media 全文等
	Note            string              `json:"note,omitempty"`
	Error           string              `json:"error,omitempty"`
	DurationMS      int64               `json:"durationMs"`
}

// meta 是列表用的瘦身版：不带体，列表/搜索走它；搜索命中响应体在核心侧做。
func (record captureRecord) meta() captureRecord {
	record.RequestBody = ""
	record.ResponseBody = ""
	record.RewrittenBody = ""
	record.Detail = ""
	return record
}

type captureStats struct {
	Count      int   `json:"count"`
	TotalBytes int64 `json:"totalBytes"`
}

type captureRecorder struct {
	dir      string
	settings atomic.Value // captureSettings
	mu       sync.Mutex
	scanned  bool
	total    int64
	count    int
	// capacityOverride 仅测试用：绕过 20MB 下限测滚动淘汰。
	capacityOverride int64
}

func newCaptureRecorder(dataDir string) *captureRecorder {
	recorder := &captureRecorder{dir: filepath.Join(dataDir, "logs", "capture")}
	settings := defaultCaptureSettings()
	if raw, err := os.ReadFile(filepath.Join(recorder.dir, captureSettingsFile)); err == nil {
		var loaded captureSettings
		if json.Unmarshal(raw, &loaded) == nil {
			settings = loaded.normalized()
		}
	}
	recorder.settings.Store(settings)
	return recorder
}

func (recorder *captureRecorder) currentSettings() captureSettings {
	if recorder == nil {
		return defaultCaptureSettings()
	}
	if settings, ok := recorder.settings.Load().(captureSettings); ok {
		return settings
	}
	return defaultCaptureSettings()
}

func (recorder *captureRecorder) saveSettings(settings captureSettings) (captureSettings, error) {
	settings = settings.normalized()
	if err := os.MkdirAll(recorder.dir, 0700); err != nil {
		return settings, err
	}
	raw, err := json.Marshal(settings)
	if err != nil {
		return settings, err
	}
	path := filepath.Join(recorder.dir, captureSettingsFile)
	if err := os.WriteFile(path+".tmp", raw, 0600); err != nil {
		return settings, err
	}
	if err := os.Rename(path+".tmp", path); err != nil {
		return settings, err
	}
	recorder.settings.Store(settings)
	recorder.mu.Lock()
	defer recorder.mu.Unlock()
	recorder.evictLocked()
	return settings, nil
}

func (recorder *captureRecorder) recordsDir() string {
	return filepath.Join(recorder.dir, captureRecordsSubdir)
}

// scanLocked 首次用时扫一遍已有记录算占用，之后增量维护。
func (recorder *captureRecorder) scanLocked() {
	if recorder.scanned {
		return
	}
	recorder.scanned = true
	entries, err := os.ReadDir(recorder.recordsDir())
	if err != nil {
		return
	}
	for _, entry := range entries {
		if entry.IsDir() || !strings.HasSuffix(entry.Name(), ".json") {
			continue
		}
		if info, err := entry.Info(); err == nil {
			recorder.total += info.Size()
			recorder.count++
		}
	}
}

func (recorder *captureRecorder) stats() captureStats {
	recorder.mu.Lock()
	defer recorder.mu.Unlock()
	recorder.scanLocked()
	return captureStats{Count: recorder.count, TotalBytes: recorder.total}
}

// record 落盘一条并滚动淘汰最旧的，直到总占用不超过容量上限。
// 保留方式：容量滚动淘汰 + 手动清空（Wu 2026-12-21 拍）。
func (recorder *captureRecorder) record(record captureRecord) {
	if recorder == nil {
		return
	}
	now := time.Now()
	record.Time = now
	record.ID = fmt.Sprintf("%020d-%06d", now.UnixNano(), captureSequence.Add(1)%1000000)
	prepareCaptureBody(&record)
	raw, err := json.Marshal(record)
	if err != nil {
		return
	}
	recorder.mu.Lock()
	defer recorder.mu.Unlock()
	if err := os.MkdirAll(recorder.recordsDir(), 0700); err != nil {
		return
	}
	recorder.scanLocked()
	path := filepath.Join(recorder.recordsDir(), record.ID+".json")
	if err := os.WriteFile(path, raw, 0600); err != nil {
		return
	}
	recorder.total += int64(len(raw))
	recorder.count++
	recorder.evictLocked()
}

func (recorder *captureRecorder) evictLocked() {
	capacity := recorder.currentSettings().capacityBytes()
	if recorder.capacityOverride > 0 {
		capacity = recorder.capacityOverride
	}
	recorder.scanLocked()
	if recorder.total <= capacity {
		return
	}
	entries, err := os.ReadDir(recorder.recordsDir())
	if err != nil {
		return
	}
	names := make([]string, 0, len(entries))
	sizes := map[string]int64{}
	for _, entry := range entries {
		if entry.IsDir() || !strings.HasSuffix(entry.Name(), ".json") {
			continue
		}
		if info, err := entry.Info(); err == nil {
			names = append(names, entry.Name())
			sizes[entry.Name()] = info.Size()
		}
	}
	sort.Strings(names) // 文件名以时间戳开头，字典序即时间序
	for _, name := range names {
		if recorder.total <= capacity || recorder.count <= 1 {
			break
		}
		if err := os.Remove(filepath.Join(recorder.recordsDir(), name)); err == nil {
			recorder.total -= sizes[name]
			recorder.count--
		}
	}
}

func (recorder *captureRecorder) clear() error {
	recorder.mu.Lock()
	defer recorder.mu.Unlock()
	entries, err := os.ReadDir(recorder.recordsDir())
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	for _, entry := range entries {
		if !entry.IsDir() {
			_ = os.Remove(filepath.Join(recorder.recordsDir(), entry.Name()))
		}
	}
	recorder.scanned = true
	recorder.total = 0
	recorder.count = 0
	return nil
}

func (recorder *captureRecorder) readRecord(name string) (captureRecord, error) {
	var record captureRecord
	raw, err := os.ReadFile(filepath.Join(recorder.recordsDir(), name))
	if err != nil {
		return record, err
	}
	err = json.Unmarshal(raw, &record)
	return record, err
}

func (recorder *captureRecorder) get(id string) (captureRecord, error) {
	if id == "" || id != filepath.Base(id) || strings.Contains(id, "..") {
		return captureRecord{}, errors.New("抓包记录无效")
	}
	return recorder.readRecord(id + ".json")
}

// list 返回记录元数据（新→旧）。query 非空时在 URL/站源/动作/错误/响应体里搜，
// 响应体搜索在核心侧做，列表不下发体。
func (recorder *captureRecorder) list(query string) ([]captureRecord, captureStats, error) {
	entries, err := os.ReadDir(recorder.recordsDir())
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return nil, captureStats{}, err
	}
	names := make([]string, 0, len(entries))
	for _, entry := range entries {
		if !entry.IsDir() && strings.HasSuffix(entry.Name(), ".json") {
			names = append(names, entry.Name())
		}
	}
	sort.Sort(sort.Reverse(sort.StringSlice(names)))
	query = strings.ToLower(strings.TrimSpace(query))
	records := make([]captureRecord, 0, len(names))
	for _, name := range names {
		record, err := recorder.readRecord(name)
		if err != nil {
			continue
		}
		if query != "" && !captureMatches(record, query) {
			continue
		}
		records = append(records, record.meta())
	}
	return records, recorder.stats(), nil
}

func captureMatches(record captureRecord, query string) bool {
	for _, field := range []string{record.URL, record.FinalURL, record.Source, record.Action,
		record.Kind, record.Error, record.ResponseBody, record.Detail} {
		if strings.Contains(strings.ToLower(field), query) {
			return true
		}
	}
	return false
}

// prepareCaptureBody：文本体截断到 512KB 并标记；二进制只记元数据不存体。
func prepareCaptureBody(record *captureRecord) {
	if record.RequestSize == 0 {
		record.RequestSize = int64(len(record.RequestBody))
	}
	if len(record.RequestBody) > captureBodyLimit {
		record.RequestBody = truncateCaptureText(record.RequestBody)
		record.Truncated = true
	}
	if record.ResponseSize == 0 {
		record.ResponseSize = int64(len(record.ResponseBody))
	}
	if record.ResponseBody != "" && (captureBinaryType(record.ContentType) || !captureTextBody(record.ResponseBody)) {
		record.Binary = true
		record.ResponseBody = ""
	} else if len(record.ResponseBody) > captureBodyLimit {
		record.ResponseBody = truncateCaptureText(record.ResponseBody)
		record.Truncated = true
	}
	if len(record.RewrittenBody) > captureBodyLimit {
		record.RewrittenBody = truncateCaptureText(record.RewrittenBody)
		record.Truncated = true
	}
	if len(record.Detail) > captureBodyLimit {
		record.Detail = truncateCaptureText(record.Detail)
		record.Truncated = true
	}
}

func truncateCaptureText(text string) string {
	if len(text) <= captureBodyLimit {
		return text
	}
	cut := text[:captureBodyLimit]
	for len(cut) > 0 && !utf8.ValidString(cut) {
		cut = cut[:len(cut)-1]
	}
	return cut
}

func captureBinaryType(contentType string) bool {
	contentType = strings.ToLower(contentType)
	// m3u8 清单（application/vnd.apple.mpegurl）是文本，不在此列，要全文。
	for _, prefix := range []string{"image/", "video/", "audio/", "font/",
		"application/octet-stream", "application/zip", "application/pdf",
		"application/x-protobuf"} {
		if strings.HasPrefix(contentType, prefix) {
			return true
		}
	}
	return false
}

func captureTextBody(body string) bool {
	if !utf8.ValidString(body) {
		return false
	}
	return !strings.ContainsRune(body, '\x00')
}

func captureHeaders(header http.Header) map[string][]string {
	if len(header) == 0 {
		return nil
	}
	return header.Clone()
}

func captureHeaderMap(header map[string]string) map[string][]string {
	if len(header) == 0 {
		return nil
	}
	converted := make(map[string][]string, len(header))
	for name, value := range header {
		converted[http.CanonicalHeaderKey(name)] = []string{value}
	}
	return converted
}

// captureEnabledFor 是所有挂点的总闸：开关、范围（默认只模块）。
// 不查无痕：抓包开关是用户显式开启的调试功能，开启即记录（含无痕站源，
// 抓包页明示）；旧追踪/日志被无痕闸静默吞掉正是这次要修的。无痕本身
// 的隐藏/不留痕行为不变，只是不再挡抓包。
func (d *Downloader) captureEnabledFor(session captureSession) bool {
	if d == nil || d.capture == nil {
		return false
	}
	settings := d.capture.currentSettings()
	if !settings.Enabled {
		return false
	}
	if settings.Scope != captureScopeAll && !session.Module {
		return false
	}
	return true
}

func (d *Downloader) captureRecord(session captureSession, record captureRecord) {
	if !d.captureEnabledFor(session) {
		return
	}
	record.SessionID = session.ID
	record.Source = session.Source
	if record.Action == "" {
		record.Action = session.Action
	}
	d.capture.record(record)
}

func (d *Downloader) captureFromContext(ctx context.Context, record captureRecord) {
	session, ok := captureSessionFrom(ctx)
	if !ok {
		return
	}
	d.captureRecord(session, record)
}

// isModuleSource 判断站源是不是 JS 模块（抓包默认范围只含模块）。
func (d *Downloader) isModuleSource(source string) bool {
	if d == nil || source == "" {
		return false
	}
	provider, ok := d.provider(source)
	if !ok {
		return false
	}
	_, module := provider.(*jsProvider)
	return module
}

// captureContext 给一次桥调用挂抓包会话：全部动作都带（categories/catalog/
// search/detail/resolve…），模块调用时 jsProvider.call 会把站源/动作/模块标记
// 换成模块自己的，会话 id 不变。封面不挂（量大无用，默认不抓）。
func (engine *nativeEngine) captureContext(ctx context.Context, input nativeInput) context.Context {
	var action, source string
	switch input.Action {
	case "catalog":
		action, source = "catalog", canonicalProviderSource(input.Source)
		if strings.TrimSpace(input.Query) != "" {
			action = "search"
		}
	case "categories", "suggestions", "recommendations", "rankings":
		action, source = input.Action, canonicalProviderSource(input.Source)
	case "detail", "seasons", "metadata", "followCheck", "followSeasons":
		action, source = input.Action, SourceFromDramaID(input.Drama.ID)
	case "resolve", "fallback", "preload", "cast":
		action, source = "resolve", SourceFromDramaID(input.Drama.ID)
	default:
		return ctx
	}
	if source == "" {
		source = canonicalProviderSource(input.Source)
	}
	return withCaptureSession(ctx, captureSession{
		ID: input.CaptureSessionID, Source: source, Action: action,
		Module: engine.downloader.isModuleSource(source),
	})
}

func (engine *nativeEngine) captureSettings() map[string]any {
	recorder := engine.downloader.capture
	return map[string]any{"settings": recorder.currentSettings(), "stats": recorder.stats()}
}

func (engine *nativeEngine) saveCaptureSettings(settings *captureSettings) (map[string]any, error) {
	if settings == nil {
		return nil, errors.New("抓包设置无效")
	}
	saved, err := engine.downloader.capture.saveSettings(*settings)
	if err != nil {
		return nil, err
	}
	return map[string]any{"settings": saved, "stats": engine.downloader.capture.stats()}, nil
}

func (engine *nativeEngine) captureList(query string) (map[string]any, error) {
	records, stats, err := engine.downloader.capture.list(query)
	if err != nil {
		return nil, err
	}
	if records == nil {
		records = []captureRecord{}
	}
	return map[string]any{
		"settings": engine.downloader.capture.currentSettings(),
		"stats":    stats,
		"records":  records,
	}, nil
}

func (engine *nativeEngine) captureRecordByID(id string) (captureRecord, error) {
	return engine.downloader.capture.get(id)
}

func (engine *nativeEngine) captureClear() error {
	return engine.downloader.capture.clear()
}

func captureSessionIDOf(ctx context.Context) string {
	session, _ := captureSessionFrom(ctx)
	return session.ID
}

// reset 在删除全部数据后调用：目录已被清掉，内存里的占用与设置一并归零，
// 免得统计虚高、淘汰误伤新记录。
func (recorder *captureRecorder) reset() {
	if recorder == nil {
		return
	}
	recorder.mu.Lock()
	recorder.scanned = true
	recorder.total = 0
	recorder.count = 0
	recorder.mu.Unlock()
	recorder.settings.Store(defaultCaptureSettings())
}
