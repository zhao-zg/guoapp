package core

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

const nativeCoverMaxBytes = 20 << 20
const nativeCoverCacheBytes = 256 << 20
const nativeCoverCacheEntries = 2000
const nativeCoverMemoryBytes = 32 << 20
const nativeCoverMemoryEntries = 128
const nativeCoverTTL = 30 * 24 * time.Hour

type nativeCoverEntry struct {
	size      int64
	updatedAt time.Time
	usedAt    time.Time
	heic      bool
	heicKnown bool
}

type nativeCoverCall struct {
	done chan struct{}
	path string
	err  error
}

type nativeMemoryCover struct {
	data   []byte
	usedAt time.Time
}

type nativeMemoryCoverCall struct {
	done chan struct{}
	data []byte
	err  error
}

type nativeCoverCache struct {
	directory     string
	downloader    *Downloader
	mu            sync.RWMutex
	scanMu        sync.Mutex
	scanned       bool
	dirReady      bool
	entries       map[string]nativeCoverEntry
	pending       map[string]*nativeCoverCall
	memory        map[string]nativeMemoryCover
	memoryPending map[string]*nativeMemoryCoverCall
	memorySize    int64
	slots         chan struct{}
	repairSlots   chan struct{}
	repairs       map[string]*nativeCoverRepair
	size          int64
	limit         int64
}

func (cache *nativeCoverCache) coverPath(key string, heic bool) string {
	if heic {
		return filepath.Join(cache.directory, key+".heic")
	}
	return filepath.Join(cache.directory, key+".img")
}

func newNativeCoverCache(directory string, downloader *Downloader) *nativeCoverCache {
	return &nativeCoverCache{
		directory: filepath.Join(directory, "covers-v1"), downloader: downloader,
		entries: map[string]nativeCoverEntry{}, pending: map[string]*nativeCoverCall{},
		memory: map[string]nativeMemoryCover{}, memoryPending: map[string]*nativeMemoryCoverCall{},
		slots: make(chan struct{}, 8), limit: nativeCoverCacheBytes,
		repairSlots: make(chan struct{}, 2), repairs: map[string]*nativeCoverRepair{},
	}
}

func (cache *nativeCoverCache) scan() {
	cache.scanMu.Lock()
	defer cache.scanMu.Unlock()
	cache.mu.RLock()
	if cache.scanned {
		cache.mu.RUnlock()
		return
	}
	cache.mu.RUnlock()
	files, err := os.ReadDir(cache.directory)
	if err != nil {
		cache.mu.Lock()
		cache.scanned = true
		cache.mu.Unlock()
		return
	}
	hasV2 := false
	for _, file := range files {
		if file.Name() == ".v2" && !file.IsDir() {
			hasV2 = true
			break
		}
	}
	scanned := make(map[string]nativeCoverEntry, len(files))
	var legacyImgKeys []string
	for _, file := range files {
		name := file.Name()
		if name == ".v2" {
			continue
		}
		if strings.HasPrefix(name, ".decode-") && !file.IsDir() {
			if info, err := file.Info(); err == nil && time.Since(info.ModTime()) > time.Hour {
				_ = os.Remove(filepath.Join(cache.directory, name))
			}
			continue
		}
		if file.IsDir() {
			continue
		}
		heic := false
		key, valid := strings.CutSuffix(name, ".img")
		if !valid {
			key, valid = strings.CutSuffix(name, ".heic")
			heic = valid
		}
		if !valid || len(key) != 64 {
			continue
		}
		if _, err := hex.DecodeString(key); err != nil {
			continue
		}
		info, err := file.Info()
		if err != nil || !info.Mode().IsRegular() || info.Size() <= 0 || info.Size() > nativeCoverMaxBytes {
			continue
		}
		entry := nativeCoverEntry{
			size:      info.Size(),
			updatedAt: info.ModTime(),
			usedAt:    info.ModTime(),
			heic:      heic,
			heicKnown: heic || hasV2,
		}
		scanned[key] = entry
		if !entry.heicKnown {
			legacyImgKeys = append(legacyImgKeys, key)
		}
	}
	cache.mu.Lock()
	if !cache.scanned {
		cache.dirReady = true
		for key, entry := range scanned {
			if _, exists := cache.entries[key]; !exists {
				cache.entries[key] = entry
				cache.size += entry.size
			}
		}
		cache.scanned = true
	}
	evicted := cache.collectPruneLocked("")
	cache.mu.Unlock()
	cache.removeFiles(evicted)
	if !hasV2 {
		cache.migrateLegacyHEIC(legacyImgKeys)
	}
}

func (cache *nativeCoverCache) promoteLegacyHEIC(key, imgPath string) bool {
	heicPath := cache.coverPath(key, true)
	if os.Rename(imgPath, heicPath) == nil {
		return true
	}
	_, err := os.Stat(heicPath)
	return err == nil
}

func (cache *nativeCoverCache) migrateLegacyHEIC(keys []string) {
	for _, key := range keys {
		imgPath := cache.coverPath(key, false)
		heic, err := probeHEICFile(imgPath)
		if err != nil {
			continue
		}
		if heic && !cache.promoteLegacyHEIC(key, imgPath) {
			continue
		}
		cache.mu.Lock()
		if entry, exists := cache.entries[key]; exists && !entry.heicKnown {
			entry.heic = heic
			entry.heicKnown = true
			cache.entries[key] = entry
		}
		cache.mu.Unlock()
	}
	if file, err := os.OpenFile(filepath.Join(cache.directory, ".v2"), os.O_CREATE|os.O_WRONLY, 0600); err == nil {
		_ = file.Close()
	}
}

func probeHEICFile(filePath string) (bool, error) {
	file, err := os.Open(filePath)
	if err != nil {
		return false, err
	}
	var header [256]byte
	count, err := file.Read(header[:])
	_ = file.Close()
	if err != nil && !errors.Is(err, io.EOF) {
		return false, err
	}
	return isHEICImage(header[:count]), nil
}

func (cache *nativeCoverCache) isHEIC(key, filePath string) (bool, error) {
	cache.mu.RLock()
	if entry, found := cache.entries[key]; found && entry.heicKnown {
		heic := entry.heic
		cache.mu.RUnlock()
		return heic, nil
	}
	cache.mu.RUnlock()
	heic, err := probeHEICFile(filePath)
	if err != nil {
		return false, err
	}
	cache.mu.Lock()
	if entry, found := cache.entries[key]; found && (!heic || entry.heic) {
		entry.heic = heic
		entry.heicKnown = true
		cache.entries[key] = entry
	}
	cache.mu.Unlock()
	return heic, nil
}

func coverKeyDigest(source, cover, referer string) string {
	hasher := sha256.New()
	_, _ = io.WriteString(hasher, source)
	var sep [1]byte
	_, _ = hasher.Write(sep[:])
	_, _ = io.WriteString(hasher, cover)
	_, _ = hasher.Write(sep[:])
	_, _ = io.WriteString(hasher, referer)
	var sum [sha256.Size]byte
	hasher.Sum(sum[:0])
	return hex.EncodeToString(sum[:])
}

func (cache *nativeCoverCache) coverKey(drama LibraryDrama) (string, string, string, bool) {
	if drama.Cover == "" {
		return "", "", "", false
	}
	cover := cache.downloader.repairCover(drama)
	address, err := url.Parse(cover)
	if err != nil || !ValidNativeCoverURL(address) {
		return "", "", "", false
	}
	source := canonicalProviderSource(drama.Source)
	if source == "" {
		source = SourceFromDramaID(drama.ID)
	}
	referer := nativeCoverReferer(cache.downloader, source, cover)
	return coverKeyDigest(source, cover, referer), cover, referer, true
}

func (cache *nativeCoverCache) cachedPaths(dramas []LibraryDrama) map[string]string {
	if cache == nil || cache.downloader == nil || len(dramas) == 0 {
		return nil
	}
	now := time.Now()
	type coverCandidate struct {
		resultKey string
		cacheKey  string
	}
	cache.mu.RLock()
	scanned := cache.scanned
	if scanned && len(cache.entries) == 0 {
		cache.mu.RUnlock()
		return nil
	}
	var repairOverrides map[string]string
	if len(cache.repairs) > 0 {
		for _, drama := range dramas {
			if drama.ID == "" {
				continue
			}
			if repair := cache.repairs[drama.ID]; repair != nil && repair.address != "" {
				if repairOverrides == nil {
					repairOverrides = make(map[string]string, 4)
				}
				repairOverrides[drama.ID] = repair.address
			}
		}
	}
	cache.mu.RUnlock()

	type sourceMeta struct {
		incognito bool
		refererFn CoverRefererProvider
		baseRef   string
	}
	var lastSource string
	var lastMeta sourceMeta
	var sourceCache map[string]sourceMeta
	lookupSource := func(source string) sourceMeta {
		if source == lastSource && lastSource != "" {
			return lastMeta
		}
		if sourceCache != nil {
			if meta, ok := sourceCache[source]; ok {
				lastSource, lastMeta = source, meta
				return meta
			}
		}
		meta := sourceMeta{incognito: cache.downloader.isIncognito(source)}
		if !meta.incognito {
			if p, ok := cache.downloader.provider(source); ok {
				if rp, ok := providerAs[CoverRefererProvider](p); ok {
					meta.refererFn = rp
				}
			}
			if meta.refererFn == nil {
				meta.baseRef = cache.downloader.providerBaseURL(source) + "/"
			}
		}
		if lastSource != "" {
			if sourceCache == nil {
				sourceCache = make(map[string]sourceMeta, 4)
				sourceCache[lastSource] = lastMeta
			}
			sourceCache[source] = meta
		}
		lastSource, lastMeta = source, meta
		return meta
	}

	candidates := make([]coverCandidate, 0, len(dramas))
	hasher := sha256.New()
	var sep [1]byte
	var sum [sha256.Size]byte
	for _, drama := range dramas {
		if drama.ID == "" || drama.Cover == "" {
			continue
		}
		source := canonicalProviderSource(drama.Source)
		if source == "" {
			source = SourceFromDramaID(drama.ID)
		}
		meta := lookupSource(source)
		if meta.incognito {
			continue
		}
		originalCover := drama.Cover
		if repairOverrides != nil {
			if repaired, ok := repairOverrides[drama.ID]; ok {
				drama.Cover = repaired
			}
		}
		cover := cache.downloader.repairCover(drama)
		address, err := url.Parse(cover)
		if err != nil || !ValidNativeCoverURL(address) {
			continue
		}
		referer := meta.baseRef
		if meta.refererFn != nil {
			referer = meta.refererFn.CoverReferer(cover)
		}
		hasher.Reset()
		_, _ = io.WriteString(hasher, source)
		_, _ = hasher.Write(sep[:])
		_, _ = io.WriteString(hasher, cover)
		_, _ = hasher.Write(sep[:])
		_, _ = io.WriteString(hasher, referer)
		hasher.Sum(sum[:0])
		candidates = append(candidates, coverCandidate{
			resultKey: drama.ID + "\x00" + originalCover,
			cacheKey:  hex.EncodeToString(sum[:]),
		})
	}
	if len(candidates) == 0 {
		return nil
	}

	var result map[string]string
	var needProbe []coverCandidate
	var needStat []coverCandidate
	dirPrefix := cache.directory + string(os.PathSeparator)

	cache.mu.RLock()
	scanned = cache.scanned
	for _, cand := range candidates {
		entry, found := cache.entries[cand.cacheKey]
		if !found {
			if !scanned {
				needStat = append(needStat, cand)
			}
			continue
		}
		age := now.Sub(entry.updatedAt)
		if age < 0 || age >= nativeCoverTTL {
			continue
		}
		if !entry.heicKnown {
			needProbe = append(needProbe, cand)
			continue
		}
		if entry.heic {
			continue
		}
		if result == nil {
			result = make(map[string]string, min(len(candidates), 64))
		}
		result[cand.resultKey] = dirPrefix + cand.cacheKey + ".img"
	}
	cache.mu.RUnlock()

	if len(needProbe) > 0 || len(needStat) > 0 {
		type probedUpdate struct {
			key   string
			entry nativeCoverEntry
			drop  bool
		}
		updates := make([]probedUpdate, 0, len(needProbe)+len(needStat))
		for _, cand := range needProbe {
			filePath := dirPrefix + cand.cacheKey + ".img"
			heic, err := probeHEICFile(filePath)
			if err != nil {
				if _, heicErr := os.Stat(cache.coverPath(cand.cacheKey, true)); heicErr == nil {
					updates = append(updates, probedUpdate{
						key:   cand.cacheKey,
						entry: nativeCoverEntry{heic: true, heicKnown: true, usedAt: now},
					})
				} else {
					updates = append(updates, probedUpdate{key: cand.cacheKey, drop: true})
				}
				continue
			}
			if heic && !cache.promoteLegacyHEIC(cand.cacheKey, filePath) {
				continue
			}
			updates = append(updates, probedUpdate{
				key:   cand.cacheKey,
				entry: nativeCoverEntry{heic: heic, heicKnown: true, usedAt: now},
			})
			if !heic {
				if result == nil {
					result = make(map[string]string, 16)
				}
				result[cand.resultKey] = filePath
			}
		}
		for _, cand := range needStat {
			filePath := dirPrefix + cand.cacheKey + ".img"
			info, err := os.Stat(filePath)
			if err != nil || !info.Mode().IsRegular() || info.Size() <= 0 || info.Size() > nativeCoverMaxBytes {
				continue
			}
			age := now.Sub(info.ModTime())
			if age < 0 || age >= nativeCoverTTL {
				continue
			}
			heic, err := probeHEICFile(filePath)
			if err != nil {
				continue
			}
			if heic && !cache.promoteLegacyHEIC(cand.cacheKey, filePath) {
				continue
			}
			updates = append(updates, probedUpdate{
				key: cand.cacheKey,
				entry: nativeCoverEntry{
					size:      info.Size(),
					updatedAt: info.ModTime(),
					usedAt:    now,
					heic:      heic,
					heicKnown: true,
				},
			})
			if !heic {
				if result == nil {
					result = make(map[string]string, 16)
				}
				result[cand.resultKey] = filePath
			}
		}
		if len(updates) > 0 {
			cache.mu.Lock()
			for _, u := range updates {
				if u.drop {
					if current, still := cache.entries[u.key]; still && !current.heicKnown {
						delete(cache.entries, u.key)
						cache.size -= current.size
					}
					continue
				}
				if existing, exists := cache.entries[u.key]; exists {
					if !existing.heicKnown {
						existing.heic = u.entry.heic
						existing.heicKnown = true
						existing.usedAt = u.entry.usedAt
						cache.entries[u.key] = existing
					}
				} else if u.entry.size > 0 {
					cache.entries[u.key] = u.entry
					cache.size += u.entry.size
				}
			}
			cache.mu.Unlock()
		}
	}
	return result
}

func nativeCoverReferer(downloader *Downloader, source, address string) string {
	if p, ok := downloader.provider(source); ok {
		if referer, ok := providerAs[CoverRefererProvider](p); ok {
			return referer.CoverReferer(address)
		}
	}
	return downloader.providerBaseURL(source) + "/"
}

func ValidNativeCoverURL(address *url.URL) bool {
	return address != nil && (address.Scheme == "https" || address.Scheme == "http") && address.Hostname() != "" && address.User == nil
}

func (cache *nativeCoverCache) loadAddress(ctx context.Context, drama LibraryDrama, force bool) (string, string, error) {
	drama.Cover = cache.downloader.repairCover(drama)
	address, err := url.Parse(drama.Cover)
	if err != nil || !ValidNativeCoverURL(address) {
		return "", "", errors.New("海报地址无效")
	}
	source := canonicalProviderSource(drama.Source)
	if source == "" {
		source = SourceFromDramaID(drama.ID)
	}
	referer := nativeCoverReferer(cache.downloader, source, drama.Cover)
	key := coverKeyDigest(source, drama.Cover, referer)
	cache.mu.RLock()
	entry, found := cache.entries[key]
	scanned := cache.scanned
	cache.mu.RUnlock()
	fallback := ""
	if found {
		filePath := cache.coverPath(key, entry.heic)
		if info, err := os.Stat(filePath); err == nil && info.Mode().IsRegular() && info.Size() == entry.size {
			now := time.Now()
			age := now.Sub(entry.updatedAt)
			cache.mu.Lock()
			if current, still := cache.entries[key]; still {
				current.usedAt = now
				cache.entries[key] = current
			}
			cache.mu.Unlock()
			if !force && age >= 0 && age < nativeCoverTTL {
				return filePath, key, nil
			}
			if !force {
				fallback = filePath
			}
		} else {
			cache.mu.Lock()
			if current, still := cache.entries[key]; still {
				delete(cache.entries, key)
				cache.size -= current.size
			}
			cache.mu.Unlock()
		}
	} else if !scanned {
		for _, candidateHEIC := range [2]bool{false, true} {
			filePath := cache.coverPath(key, candidateHEIC)
			info, err := os.Stat(filePath)
			if err != nil || !info.Mode().IsRegular() || info.Size() <= 0 || info.Size() > nativeCoverMaxBytes {
				continue
			}
			now := time.Now()
			age := now.Sub(info.ModTime())
			cache.mu.Lock()
			if _, exists := cache.entries[key]; !exists {
				cache.entries[key] = nativeCoverEntry{
					size:      info.Size(),
					updatedAt: info.ModTime(),
					usedAt:    now,
					heic:      candidateHEIC,
					heicKnown: candidateHEIC,
				}
				cache.size += info.Size()
			}
			cache.mu.Unlock()
			if !force && age >= 0 && age < nativeCoverTTL {
				return filePath, key, nil
			}
			if !force {
				fallback = filePath
			}
			break
		}
	}
	cache.mu.Lock()
	call := cache.pending[key]
	if call == nil {
		if len(cache.pending) >= 256 {
			cache.mu.Unlock()
			return "", "", errors.New("海报正在加载，请稍后重试")
		}
		call = &nativeCoverCall{done: make(chan struct{})}
		cache.pending[key] = call
		go cache.fetch(key, source, drama, referer, fallback, call)
	}
	cache.mu.Unlock()
	select {
	case <-ctx.Done():
		return "", "", ctx.Err()
	case <-call.done:
		return call.path, key, call.err
	}
}

func (cache *nativeCoverCache) writeCoverFile(filePath string, data []byte) error {
	cache.mu.Lock()
	ready := cache.dirReady
	cache.mu.Unlock()
	if !ready {
		if err := os.MkdirAll(cache.directory, 0700); err != nil {
			return err
		}
		cache.mu.Lock()
		cache.dirReady = true
		cache.mu.Unlock()
	}
	temporary, err := os.CreateTemp(cache.directory, ".cover-write-*")
	if err != nil {
		if mkErr := os.MkdirAll(cache.directory, 0700); mkErr != nil {
			return mkErr
		}
		temporary, err = os.CreateTemp(cache.directory, ".cover-write-*")
		if err != nil {
			return err
		}
	}
	tempName := temporary.Name()
	_, writeErr := temporary.Write(data)
	closeErr := temporary.Close()
	if writeErr != nil {
		_ = os.Remove(tempName)
		return writeErr
	}
	if closeErr != nil {
		_ = os.Remove(tempName)
		return closeErr
	}
	if err := os.Rename(tempName, filePath); err != nil {
		_ = os.Remove(tempName)
		return err
	}
	return nil
}

func (cache *nativeCoverCache) fetch(key, source string, drama LibraryDrama, referer, fallback string, call *nativeCoverCall) {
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
	var filePath string
	heic := false
	if err == nil {
		heic = isHEICImage(data)
		filePath = cache.coverPath(key, heic)
		err = cache.writeCoverFile(filePath, data)
	}
	if err != nil && fallback != "" {
		if _, statErr := os.Stat(fallback); statErr == nil {
			call.path, err = fallback, nil
		}
	}
	var evicted []string
	var oldAltPath string
	cache.mu.Lock()
	if err == nil && call.path == "" {
		if prev, exists := cache.entries[key]; exists {
			cache.size -= prev.size
			if prev.heic != heic {
				oldAltPath = cache.coverPath(key, prev.heic)
			}
		}
		now := time.Now()
		cache.entries[key] = nativeCoverEntry{
			size:      int64(len(data)),
			updatedAt: now,
			usedAt:    now,
			heic:      heic,
			heicKnown: true,
		}
		cache.size += int64(len(data))
		evicted = cache.collectPruneLocked(key)
		call.path = filePath
	}
	call.err = err
	delete(cache.pending, key)
	close(call.done)
	cache.mu.Unlock()
	if oldAltPath != "" {
		_ = os.Remove(oldAltPath)
	}
	cache.removeFiles(evicted)
	if err != nil {
		cache.downloader.recordDiagnostic(diagnosticEvent{Event: "cover_failed", Source: source, DramaID: drama.ID, Message: err.Error()})
	}
}

func (cache *nativeCoverCache) download(ctx context.Context, source, address, referer string) ([]byte, error) {
	request, err := http.NewRequestWithContext(context.WithValue(ctx, nativeCoverNetworkKey{}, true), http.MethodGet, address, nil)
	if err != nil {
		return nil, err
	}
	request.Header.Set("User-Agent", UserAgent)
	request.Header.Set("Referer", referer)
	request.Header.Set("Accept", "image/webp,image/jpeg,image/png,image/gif,*/*;q=0.5")
	request.Header.Set("Sec-Fetch-Mode", "no-cors")
	request.Header.Set("Sec-Fetch-Dest", "image")
	client := *cache.downloader.client
	client.CheckRedirect = func(request *http.Request, via []*http.Request) error {
		if len(via) >= 5 || !ValidNativeCoverURL(request.URL) {
			return errors.New("海报重定向地址无效")
		}
		request.Header.Set("Referer", referer)
		return nil
	}
	response, err := client.Do(request)
	if err != nil {
		if shouldResetOnTransportError(ctx, err) {
			cache.downloader.resetClientConnections(cache.downloader.client)
		}
		return nil, err
	}
	if response.StatusCode != http.StatusOK {
		response.Body.Close()
		return nil, fmt.Errorf("海报请求失败：HTTP %d", response.StatusCode)
	}
	if response.ContentLength > nativeCoverMaxBytes {
		response.Body.Close()
		return nil, errors.New("海报文件过大")
	}
	data, err := io.ReadAll(io.LimitReader(response.Body, nativeCoverMaxBytes+1))
	response.Body.Close()
	if err != nil {
		return nil, err
	}
	if len(data) > nativeCoverMaxBytes {
		return nil, errors.New("海报文件过大")
	}
	if nativeIsCoverImage(data) {
		return data, nil
	}
	decrypts, decryptErr := cache.coverDecryptRules(ctx, source, address)
	data = nativeDecodeCoverWith(data, decrypts)
	if !nativeIsCoverImage(data) {
		if decryptErr != nil {
			return nil, decryptErr
		}
		return nil, errors.New("站源未返回有效海报")
	}
	return data, nil
}

func (cache *nativeCoverCache) coverDecryptRules(ctx context.Context, source, address string) ([]CoverDecrypt, error) {
	if cache.downloader == nil || source == "" {
		return nil, nil
	}
	provider, ok := cache.downloader.provider(source)
	if !ok {
		return nil, nil
	}
	decryptor, ok := providerAs[CoverDecryptProvider](provider)
	if !ok {
		return nil, nil
	}
	return decryptor.CoverDecrypt(ctx, address)
}
