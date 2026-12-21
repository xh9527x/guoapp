package core

import (
	"context"
	"crypto/aes"
	"crypto/cipher"
	"encoding/base64"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

func TestInstallIDConcurrentInitialization(t *testing.T) {
	dir := t.TempDir()
	engine := &nativeEngine{directory: dir}

	const workers = 16
	ids := make([]string, workers)
	errs := make([]error, workers)
	start := make(chan struct{})
	var wg sync.WaitGroup
	for i := 0; i < workers; i++ {
		wg.Add(1)
		go func(index int) {
			defer wg.Done()
			<-start
			ids[index], errs[index] = engine.installID()
		}(i)
	}
	close(start)
	wg.Wait()

	for i, err := range errs {
		if err != nil {
			t.Fatalf("worker %d returned error: %v", i, err)
		}
		if !nativeInstallIDPattern.MatchString(ids[i]) {
			t.Fatalf("worker %d returned invalid id %q", i, ids[i])
		}
		if ids[i] != ids[0] {
			t.Fatalf("worker %d returned id %q, want %q", i, ids[i], ids[0])
		}
	}

	raw, err := os.ReadFile(filepath.Join(dir, "install-id"))
	if err != nil {
		t.Fatalf("read install-id: %v", err)
	}
	if string(raw) != ids[0] {
		t.Fatalf("disk install-id = %q, want %q", string(raw), ids[0])
	}
}

func TestNativeReleaseDownloadURL(t *testing.T) {
	originalProject := nativeProjectURL
	t.Cleanup(func() { nativeProjectURL = originalProject })
	nativeProjectURL = "https://github.com/Xanerix/guoapp"

	cases := []struct {
		goos, goarch string
		portable     bool
		want         string
	}{
		{"android", "arm64", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/guoapp-2.0.7%2B120-arm64-v8a.apk"},
		{"android", "arm", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/guoapp-2.0.7%2B120-armeabi-v7a.apk"},
		{"android", "amd64", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/guoapp-2.0.7%2B120-x86_64.apk"},
		{"windows", "amd64", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/guoapp-2.0.7%2B120-windows-x64-setup.exe"},
		{"windows", "amd64", true, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/guoapp-2.0.7%2B120-windows-x64.zip"},
		{"darwin", "arm64", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/guoapp-2.0.7%2B120-macos-universal.dmg"},
		{"ios", "arm64", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/guoapp-2.0.7%2B120-ios-unsigned.ipa"},
		{"linux", "amd64", false, "https://github.com/Xanerix/guoapp/releases/download/app-v2.0.7-120/guoapp-2.0.7%2B120-linux-x86_64.AppImage"},
		{"linux", "arm64", false, ""},
	}
	releaseURL := "https://github.com/Xanerix/guoapp/releases/tag/app-v2.0.7-120"
	for _, tc := range cases {
		got := nativeReleaseDownloadURL("2.0.7+120", releaseURL, tc.goos, tc.goarch, tc.portable)
		if got != tc.want {
			t.Fatalf("nativeReleaseDownloadURL(%s/%s, portable=%v) = %q, want %q", tc.goos, tc.goarch, tc.portable, got, tc.want)
		}
	}
}

func TestResolveUpdateDownloadPassesMuseLink(t *testing.T) {
	engine := &nativeEngine{}
	direct := "https://muse.ai/files/1/2/abc/pkg.zip"
	resolved, err := engine.resolveUpdateDownload(context.Background(), direct)
	if err != nil || resolved != direct {
		t.Fatalf("resolved = %q, %v", resolved, err)
	}
}

func TestResolveUpdateDownloadRejectsForeignURL(t *testing.T) {
	engine := &nativeEngine{}
	_, err := engine.resolveUpdateDownload(context.Background(), "https://evil.example/pkg.apk")
	if err == nil || !strings.Contains(err.Error(), "不属于预期来源") {
		t.Fatalf("expected foreign URL rejection, got: %v", err)
	}
}

func TestDecryptUpdateURLRoundTrip(t *testing.T) {
	original := nativeUpdateKey
	t.Cleanup(func() { nativeUpdateKey = original })
	key := make([]byte, 32)
	for i := range key {
		key[i] = byte(i)
	}
	nativeUpdateKey = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8="
	// cipher produced by encrypt-update tool format: base64(nonce||ct)
	plain := "https://muse.ai/files/1/2/abc/pkg.zip"
	block, _ := aes.NewCipher(key)
	gcm, _ := cipher.NewGCM(block)
	nonce := make([]byte, gcm.NonceSize())
	sealed := gcm.Seal(nonce, nonce, []byte(plain), nil)
	got, err := decryptUpdateURL(base64.StdEncoding.EncodeToString(sealed))
	if err != nil || got != plain {
		t.Fatalf("decrypt = %q, %v", got, err)
	}
	sealed[len(sealed)-1] ^= 1
	if _, err := decryptUpdateURL(base64.StdEncoding.EncodeToString(sealed)); err == nil {
		t.Fatal("tampered cipher decrypted")
	}
}

func TestNativeUpdatePackageKey(t *testing.T) {
	if nativeUpdatePackageKey("android", "arm64", false) != "android-arm64" ||
		nativeUpdatePackageKey("windows", "amd64", true) != "windows-zip" ||
		nativeUpdatePackageKey("windows", "amd64", false) != "windows-setup" ||
		nativeUpdatePackageKey("linux", "amd64", false) != "" {
		t.Fatal("package key mismatch")
	}
}
