package core

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"net/url"
	"os"
	"sort"
	"time"
)

func (cache *nativeCoverCache) collectPruneLocked(keep string) []string {
	if cache.size <= cache.limit && len(cache.entries) <= nativeCoverCacheEntries {
		return nil
	}
	targetBytes := cache.limit * 9 / 10
	targetEntries := nativeCoverCacheEntries * 9 / 10
	keys := make([]string, 0, len(cache.entries))
	for key := range cache.entries {
		if key != keep {
			keys = append(keys, key)
		}
	}
	sort.Slice(keys, func(i, j int) bool { return cache.entries[keys[i]].usedAt.Before(cache.entries[keys[j]].usedAt) })
	var evicted []string
	for _, key := range keys {
		if cache.size <= targetBytes && len(cache.entries) <= targetEntries {
			break
		}
		entry := cache.entries[key]
		cache.size -= entry.size
		delete(cache.entries, key)
		evicted = append(evicted, cache.coverPath(key, entry.heic))
	}
	return evicted
}

func (cache *nativeCoverCache) removeFiles(paths []string) {
	for _, filePath := range paths {
		_ = os.Remove(filePath)
	}
}

func (cache *nativeCoverCache) clearMemory() {
	cache.mu.Lock()
	defer cache.mu.Unlock()
	cache.memory = map[string]nativeMemoryCover{}
	cache.memorySize = 0
}

func (cache *nativeCoverCache) loadAddressMemory(ctx context.Context, drama LibraryDrama, force bool) ([]byte, error) {
	drama.Cover = cache.downloader.repairCover(drama)
	address, err := url.Parse(drama.Cover)
	if err != nil || !ValidNativeCoverURL(address) {
		return nil, errors.New("海报地址无效")
	}
	source := canonicalProviderSource(drama.Source)
	if source == "" {
		source = SourceFromDramaID(drama.ID)
	}
	referer := nativeCoverReferer(cache.downloader, source, drama.Cover)
	digest := sha256.Sum256([]byte(source + "\x00" + drama.Cover + "\x00" + referer))
	key := hex.EncodeToString(digest[:])
	cache.mu.Lock()
	if !force {
		if entry, found := cache.memory[key]; found {
			entry.usedAt = time.Now()
			cache.memory[key] = entry
			cache.mu.Unlock()
			return entry.data, nil
		}
	}
	call := cache.memoryPending[key]
	if call == nil {
		if len(cache.memoryPending) >= 256 {
			cache.mu.Unlock()
			return nil, errors.New("海报正在加载，请稍后重试")
		}
		call = &nativeMemoryCoverCall{done: make(chan struct{})}
		cache.memoryPending[key] = call
		go cache.fetchMemory(key, source, drama, referer, call)
	}
	cache.mu.Unlock()
	select {
	case <-ctx.Done():
		return nil, ctx.Err()
	case <-call.done:
		return call.data, call.err
	}
}

func (cache *nativeCoverCache) fetchMemory(key, source string, drama LibraryDrama, referer string, call *nativeMemoryCoverCall) {
	ctx, cancel := context.WithTimeout(withProxySource(context.Background(), source), 25*time.Second)
	defer cancel()
	var data []byte
	var err error
	select {
	case cache.slots <- struct{}{}:
		data, err = cache.download(ctx, source, drama.Cover, referer)
		<-cache.slots
	case <-ctx.Done():
		err = ctx.Err()
	}
	cache.mu.Lock()
	defer cache.mu.Unlock()
	if err == nil && int64(len(data)) <= nativeCoverMemoryBytes {
		cache.memorySize -= int64(len(cache.memory[key].data))
		cache.memory[key] = nativeMemoryCover{data: data, usedAt: time.Now()}
		cache.memorySize += int64(len(data))
		cache.pruneMemory(key)
	}
	call.data, call.err = data, err
	delete(cache.memoryPending, key)
	close(call.done)
}

func (cache *nativeCoverCache) pruneMemory(keep string) {
	if cache.memorySize <= nativeCoverMemoryBytes && len(cache.memory) <= nativeCoverMemoryEntries {
		return
	}
	targetBytes := int64(nativeCoverMemoryBytes) * 9 / 10
	targetEntries := nativeCoverMemoryEntries * 9 / 10
	keys := make([]string, 0, len(cache.memory))
	for key := range cache.memory {
		if key != keep {
			keys = append(keys, key)
		}
	}
	sort.Slice(keys, func(i, j int) bool { return cache.memory[keys[i]].usedAt.Before(cache.memory[keys[j]].usedAt) })
	for _, key := range keys {
		if cache.memorySize <= targetBytes && len(cache.memory) <= targetEntries {
			break
		}
		cache.memorySize -= int64(len(cache.memory[key].data))
		delete(cache.memory, key)
	}
}
