package core

import (
	"os"
	"path/filepath"
	"testing"
)

func TestCatalogConcurrencyStockMigrationAndCacheDefaults(t *testing.T) {
	dir := t.TempDir()
	legacy := `{"proxyMode":"auto","proxyUrl":"","catalogConcurrency":3,"downloadConcurrency":2,"downloadBySource":false}`
	if err := os.WriteFile(filepath.Join(dir, "resource-settings.json"), []byte(legacy), 0600); err != nil {
		t.Fatal(err)
	}
	engine, err := newNativeEngine(dir, filepath.Join(dir, "cache"), filepath.Join(dir, "downloads"))
	if err != nil {
		t.Fatal(err)
	}
	settings := engine.resourceSettings()
	if settings.CatalogConcurrency != 1 {
		t.Fatalf("stock concurrency 3 should migrate to 1, got %d", settings.CatalogConcurrency)
	}
	if !settings.CacheAutoClean || settings.CacheLimitMB != 320 {
		t.Fatalf("cache defaults should be on/320MB, got %v/%d", settings.CacheAutoClean, settings.CacheLimitMB)
	}
	if engine.covers.limit != (320-40)<<20 {
		t.Fatalf("cover limit should reserve catalog+rankings, got %d", engine.covers.limit)
	}
	// Manual choice of 3 after migration must stick.
	settings.CatalogConcurrency = 3
	settings.CacheAutoClean = false
	settings.CacheLimitMB = 100
	if _, err := engine.saveResourceSettings(settings); err != nil {
		t.Fatal(err)
	}
	if engine.covers.autoClean {
		t.Fatal("auto-clean off should reach cover cache")
	}
	engine2, err := newNativeEngine(dir, filepath.Join(dir, "cache"), filepath.Join(dir, "downloads"))
	if err != nil {
		t.Fatal(err)
	}
	if got := engine2.resourceSettings().CatalogConcurrency; got != 3 {
		t.Fatalf("manual concurrency 3 should not re-migrate, got %d", got)
	}
	if engine2.covers.limit != (100-40)<<20 {
		t.Fatalf("cover limit for 100MB budget wrong: %d", engine2.covers.limit)
	}
}

func TestCoverPruneSkippedWhenAutoCleanOff(t *testing.T) {
	cache := newNativeCoverCache(t.TempDir(), nil)
	cache.setCacheLimit(false, 100)
	cache.size = 1 << 30
	cache.entries["a"] = nativeCoverEntry{size: 1 << 30}
	if evicted := cache.collectPruneLocked(""); evicted != nil {
		t.Fatalf("auto-clean off should not prune, evicted %v", evicted)
	}
	cache.setCacheLimit(true, 100)
	if evicted := cache.collectPruneLocked(""); len(evicted) != 1 {
		t.Fatalf("auto-clean on should prune oversized cache, evicted %v", evicted)
	}
}
