package core

import (
	"bytes"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"strconv"
	"strings"
	"time"
)

var nativeUpdateServer = ""

// nativeUpdateKey is injected at build time via -ldflags -X from the
// UPDATE_KEY CI secret; it never lives in the repository.
var nativeUpdateKey = ""

const nativeUpdateManifestURL = "https://raw.githubusercontent.com/xh9527x/guoapp/mod-v4/update/latest.json"

var nativeProjectURL = ""

var releaseMirrorPrefixes = []string{
	"https://gh-proxy.org/",
	"https://gh-proxy.com/",
	"https://edgeone.gh-proxy.org/",
	"https://ghfast.top/",
}

const releaseMirrorProbeTimeout = 6 * time.Second

// Version form: 2.0.7+121.20261221-1735 (build number decides new/old,
// datetime suffix identifies the build). Datetime suffix optional for old builds.
var nativeAppVersionPattern = regexp.MustCompile(`^\d+\.\d+\.\d+\+(\d+)(?:\.\d{8}-\d{4})?$`)
var nativeInstallIDPattern = regexp.MustCompile(`^[0-9a-f]{32}$`)

type nativeUpdate struct {
	Available   bool   `json:"available"`
	Version     string `json:"version,omitempty"`
	URL         string `json:"url,omitempty"`
	DownloadURL string `json:"downloadUrl,omitempty"`
	SameVersion bool   `json:"sameVersion,omitempty"`
	Size        int64  `json:"size,omitempty"`
}

type nativeUpdatePackage struct {
	Cipher    string `json:"cipher"`
	Size      int64  `json:"size"`
	MD5       string `json:"md5"`
	ExpiresAt string `json:"expiresAt"`
}

type nativeUpdateManifest struct {
	Version  string                         `json:"version"`
	Notes    string                         `json:"notes,omitempty"`
	Packages map[string]nativeUpdatePackage `json:"packages"`
}

func nativeUpdatePackageKey(goos, goarch string, portable bool) string {
	switch goos {
	case "android":
		if goarch == "arm64" {
			return "android-arm64"
		}
	case "windows":
		if portable {
			return "windows-zip"
		}
		return "windows-setup"
	}
	return ""
}

func decryptUpdateURL(cipherText string) (string, error) {
	key, err := base64.StdEncoding.DecodeString(strings.TrimSpace(nativeUpdateKey))
	if err != nil || len(key) != 32 {
		return "", errors.New("这个安装包没有配置更新密钥，无法检查更新")
	}
	raw, err := base64.StdEncoding.DecodeString(cipherText)
	if err != nil {
		return "", errors.New("更新链接密文无效")
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return "", err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return "", err
	}
	if len(raw) <= gcm.NonceSize() {
		return "", errors.New("更新链接密文无效")
	}
	plain, err := gcm.Open(nil, raw[:gcm.NonceSize()], raw[gcm.NonceSize():], nil)
	if err != nil {
		return "", errors.New("更新链接解密失败")
	}
	return string(plain), nil
}

func nativeUpdateServers() []string {
	servers := []string{}
	for _, server := range strings.Split(nativeUpdateServer, ",") {
		if server = strings.TrimRight(strings.TrimSpace(server), "/"); server != "" {
			servers = append(servers, server)
		}
	}
	return servers
}

func nativeReleasePrefix() string {
	project := strings.TrimRight(strings.TrimSpace(nativeProjectURL), "/")
	if project == "" {
		return ""
	}
	return project + "/releases/"
}

func nativeAppBuildSlug() string { return "guoapp" }

func nativeAppBuildNumber(version string) (int, bool) {
	match := nativeAppVersionPattern.FindStringSubmatch(version)
	if match == nil {
		return 0, false
	}
	number, err := strconv.Atoi(match[1])
	return number, err == nil
}

func (engine *nativeEngine) installID() (string, error) {
	engine.installIDMu.Lock()
	defer engine.installIDMu.Unlock()
	path := filepath.Join(engine.directory, "install-id")
	if data, err := os.ReadFile(path); err == nil && nativeInstallIDPattern.Match(data) {
		return string(data), nil
	}
	buffer := make([]byte, 16)
	if _, err := rand.Read(buffer); err != nil {
		return "", err
	}
	id := hex.EncodeToString(buffer)
	if err := writeNativeCacheFile(path, []byte(id)); err != nil {
		return "", err
	}
	return id, nil
}

func (engine *nativeEngine) reportUsage(ctx context.Context, version string) error {
	// Custom builds do not ping the upstream usage server.
	return nil
}

func (engine *nativeEngine) postUsage(ctx context.Context, server string, payload []byte) error {
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, server+"/v1/ping", bytes.NewReader(payload))
	if err != nil {
		return err
	}
	request.Header.Set("Content-Type", "application/json")
	response, err := engine.downloader.client.Do(request)
	if err != nil {
		return err
	}
	response.Body.Close()
	if response.StatusCode/100 != 2 {
		return fmt.Errorf("使用统计失败：HTTP %d", response.StatusCode)
	}
	return nil
}

func (engine *nativeEngine) checkUpdate(ctx context.Context, version string) (nativeUpdate, error) {
	current, valid := nativeAppBuildNumber(version)
	if !valid {
		return nativeUpdate{}, errors.New("应用版本号无效")
	}
	manifest, err := engine.fetchUpdateManifest(ctx)
	if err != nil {
		return nativeUpdate{}, err
	}
	number, valid := nativeAppBuildNumber(manifest.Version)
	if !valid {
		return nativeUpdate{}, errors.New("更新清单没有有效的版本号")
	}
	if number < current {
		return nativeUpdate{}, nil
	}
	key := nativeUpdatePackageKey(runtime.GOOS, runtime.GOARCH, isPortableWindows())
	pkg, ok := manifest.Packages[key]
	if !ok || pkg.Cipher == "" {
		return nativeUpdate{}, nil
	}
	if expires, err := time.Parse(time.RFC3339, pkg.ExpiresAt); err == nil && time.Now().After(expires) {
		return nativeUpdate{}, errors.New("更新链接已过期，请联系刷新")
	}
	downloadURL, err := decryptUpdateURL(pkg.Cipher)
	if err != nil {
		return nativeUpdate{}, err
	}
	if !strings.HasPrefix(downloadURL, "https://muse.ai/files/") {
		return nativeUpdate{}, errors.New("更新链接不属于预期来源，已忽略")
	}
	return nativeUpdate{
		Available:   true,
		Version:     manifest.Version,
		URL:         downloadURL,
		DownloadURL: downloadURL,
		SameVersion: number == current,
		Size:        pkg.Size,
	}, nil
}

func (engine *nativeEngine) fetchUpdateManifest(ctx context.Context) (nativeUpdateManifest, error) {
	urls := []string{nativeUpdateManifestURL}
	for _, mirror := range releaseMirrorPrefixes {
		urls = append(urls, strings.TrimRight(mirror, "/")+"/"+nativeUpdateManifestURL)
	}
	var lastErr error
	for _, target := range urls {
		request, err := http.NewRequestWithContext(ctx, http.MethodGet, target, nil)
		if err != nil {
			return nativeUpdateManifest{}, err
		}
		response, err := engine.downloader.client.Do(request)
		if err != nil {
			lastErr = err
			continue
		}
		if response.StatusCode != http.StatusOK {
			response.Body.Close()
			lastErr = fmt.Errorf("检查更新失败：HTTP %d", response.StatusCode)
			continue
		}
		var manifest nativeUpdateManifest
		err = json.NewDecoder(io.LimitReader(response.Body, 65536)).Decode(&manifest)
		response.Body.Close()
		if err != nil {
			lastErr = err
			continue
		}
		return manifest, nil
	}
	if lastErr != nil {
		return nativeUpdateManifest{}, fmt.Errorf("更新清单请求失败：%w", lastErr)
	}
	return nativeUpdateManifest{}, errors.New("更新清单请求失败")
}

func isPortableWindows() bool {
	if runtime.GOOS != "windows" {
		return false
	}
	executable, err := os.Executable()
	if err != nil {
		return false
	}
	info, err := os.Stat(filepath.Join(filepath.Dir(executable), "userdata"))
	return err == nil && info.IsDir()
}

func nativeReleaseAssetName(version, goos, goarch string, portable bool) string {
	slug := nativeAppBuildSlug()
	switch goos {
	case "android":
		switch goarch {
		case "arm64":
			return fmt.Sprintf("%s-%s-arm64-v8a.apk", slug, version)
		case "arm":
			return fmt.Sprintf("%s-%s-armeabi-v7a.apk", slug, version)
		case "amd64":
			return fmt.Sprintf("%s-%s-x86_64.apk", slug, version)
		}
	case "windows":
		if goarch == "amd64" {
			if portable {
				return fmt.Sprintf("%s-%s-windows-x64.zip", slug, version)
			}
			return fmt.Sprintf("%s-%s-windows-x64-setup.exe", slug, version)
		}
	case "darwin":
		return fmt.Sprintf("%s-%s-macos-universal.dmg", slug, version)
	case "ios":
		return fmt.Sprintf("%s-%s-ios-unsigned.ipa", slug, version)
	case "linux":
		if goarch == "amd64" {
			return fmt.Sprintf("%s-%s-linux-x86_64.AppImage", slug, version)
		}
	}
	return ""
}

func nativeReleaseTag(version, releaseURL string) string {
	prefix := nativeReleasePrefix() + "tag/"
	if strings.HasPrefix(releaseURL, prefix) {
		tag := strings.Trim(strings.TrimPrefix(releaseURL, prefix), "/")
		if tag != "" && !strings.Contains(tag, "/") {
			return tag
		}
	}
	return "app-v" + strings.ReplaceAll(version, "+", "-")
}

func nativeReleaseDownloadURL(version, releaseURL, goos, goarch string, portable bool) string {
	prefix := nativeReleasePrefix()
	if prefix == "" {
		return ""
	}
	asset := nativeReleaseAssetName(version, goos, goarch, portable)
	if asset == "" {
		return ""
	}
	tag := nativeReleaseTag(version, releaseURL)
	escapedAsset := strings.ReplaceAll(url.PathEscape(asset), "+", "%2B")
	return fmt.Sprintf("%sdownload/%s/%s", prefix, url.PathEscape(tag), escapedAsset)
}

func (engine *nativeEngine) resolveUpdateDownload(ctx context.Context, directURL string) (string, error) {
	if !strings.HasPrefix(directURL, "https://muse.ai/files/") {
		return "", errors.New("下载链接不属于预期来源，已忽略")
	}
	return directURL, nil
}

func (engine *nativeEngine) probeReleaseMirror(ctx context.Context, target string) error {
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, target, nil)
	if err != nil {
		return err
	}
	request.Header.Set("Range", "bytes=0-0")
	response, err := engine.downloader.client.Do(request)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusPartialContent && response.StatusCode != http.StatusOK {
		return fmt.Errorf("HTTP %d", response.StatusCode)
	}
	contentType := strings.ToLower(strings.TrimSpace(response.Header.Get("Content-Type")))
	if strings.HasPrefix(contentType, "text/html") {
		return errors.New("返回了网页而非安装包")
	}
	return nil
}

func (engine *nativeEngine) fetchLatest(ctx context.Context, server string) (nativeUpdate, error) {
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, server+"/v1/latest", nil)
	if err != nil {
		return nativeUpdate{}, err
	}
	response, err := engine.downloader.client.Do(request)
	if err != nil {
		return nativeUpdate{}, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return nativeUpdate{}, fmt.Errorf("检查更新失败：HTTP %d", response.StatusCode)
	}
	var latest nativeUpdate
	return latest, json.NewDecoder(io.LimitReader(response.Body, 4096)).Decode(&latest)
}
