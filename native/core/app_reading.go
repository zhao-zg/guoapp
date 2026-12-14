package core

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

const (
	contentKindVideo = "video"
	contentKindComic = "comic"
	contentKindNovel = "novel"

	readingImageDirectory   = "comic-images"
	readingImageCacheBytes  = 256 << 20
	readingImageCacheFiles  = 2000
	readingImageTimeout     = 30 * time.Second
	readingLibraryPageLimit = 500
)

func (engine *nativeEngine) readingProvider(source string) (Provider, SourceDescriptor, error) {
	source = canonicalProviderSource(source)
	if !registeredProviderSource(source) {
		return nil, SourceDescriptor{}, errors.New("请选择有效站源")
	}
	provider, ok := engine.downloader.provider(source)
	if !ok {
		return nil, SourceDescriptor{}, errors.New("请选择有效站源")
	}
	return provider, provider.Descriptor(), nil
}

func readingTask(source string, input nativeInput) Task {
	task := Task{DramaID: strings.TrimSpace(input.Drama.ID), DramaTitle: input.Drama.Title, Chapter: input.Chapter, Index: input.Index}
	if task.DramaID == "" && strings.TrimSpace(input.Drama.SourceID) != "" {
		task.DramaID = ProviderDramaID(canonicalProviderSource(source), strings.TrimSpace(input.Drama.SourceID))
	}
	return task
}

func (engine *nativeEngine) readingComicPages(ctx context.Context, input nativeInput) (ComicPages, error) {
	provider, descriptor, err := engine.readingProvider(input.Source)
	if err != nil {
		return ComicPages{}, err
	}
	if descriptor.Kind != contentKindComic {
		return ComicPages{}, errors.New("该站源不是漫画站源")
	}
	comic, ok := providerAs[ComicProvider](provider)
	if !ok {
		return ComicPages{}, errors.New("该站源不支持漫画阅读")
	}
	pages, err := comic.ComicPages(ctx, readingTask(input.Source, input))
	if err != nil {
		return ComicPages{}, err
	}
	filtered := make([]ComicPage, 0, len(pages.Pages))
	for _, page := range pages.Pages {
		page.URL = strings.TrimSpace(page.URL)
		page.Referer = strings.TrimSpace(page.Referer)
		if page.URL == "" {
			continue
		}
		filtered = append(filtered, page)
	}
	if len(filtered) == 0 {
		return ComicPages{}, errors.New("本章没有可阅读的图片")
	}
	return ComicPages{Pages: filtered}, nil
}

func (engine *nativeEngine) readingNovelText(ctx context.Context, input nativeInput) (NovelChapter, error) {
	provider, descriptor, err := engine.readingProvider(input.Source)
	if err != nil {
		return NovelChapter{}, err
	}
	if descriptor.Kind != contentKindNovel {
		return NovelChapter{}, errors.New("该站源不是小说站源")
	}
	novel, ok := providerAs[NovelProvider](provider)
	if !ok {
		return NovelChapter{}, errors.New("该站源不支持小说阅读")
	}
	chapter, err := novel.NovelText(ctx, readingTask(input.Source, input))
	if err != nil {
		return NovelChapter{}, err
	}
	paragraphs := make([]string, 0, len(chapter.Paragraphs))
	for _, paragraph := range chapter.Paragraphs {
		if text := strings.TrimSpace(paragraph); text != "" {
			paragraphs = append(paragraphs, text)
		}
	}
	if len(paragraphs) == 0 {
		return NovelChapter{}, errors.New("本章没有正文")
	}
	chapter.Paragraphs = paragraphs
	return chapter, nil
}

func (engine *nativeEngine) readingLibraryKinds(source string) (map[string]any, error) {
	provider, _, err := engine.readingProvider(source)
	if err != nil {
		return nil, err
	}
	library, ok := providerAs[LibraryProvider](provider)
	if !ok {
		return map[string]any{"kinds": []LibraryKind{}}, nil
	}
	return map[string]any{"kinds": library.LibraryKinds()}, nil
}

func (engine *nativeEngine) readingLibraryItems(ctx context.Context, input nativeInput) (map[string]any, error) {
	provider, descriptor, err := engine.readingProvider(input.Source)
	if err != nil {
		return nil, err
	}
	library, ok := providerAs[LibraryProvider](provider)
	if !ok {
		return nil, errors.New("该站源不支持书架")
	}
	kind := strings.TrimSpace(input.Kind)
	page := max(1, input.Page)
	if page > readingLibraryPageLimit {
		return nil, errors.New("书架页码超出范围")
	}
	result, err := library.LibraryItems(ctx, kind, page)
	if err != nil {
		return nil, err
	}
	items := make([]LibraryDrama, 0, len(result.Items))
	for _, drama := range result.Items {
		item := NativeNormalize(drama)
		item.Kind = descriptor.Kind
		items = append(items, item)
	}
	response := map[string]any{"items": items, "hasMore": result.HasMore, "page": page}
	if coverPaths := engine.covers.cachedPaths(items); len(coverPaths) > 0 {
		response["coverPaths"] = coverPaths
	}
	return response, nil
}

func (engine *nativeEngine) readingLibraryWrite(ctx context.Context, input nativeInput) (map[string]any, error) {
	provider, _, err := engine.readingProvider(input.Source)
	if err != nil {
		return nil, err
	}
	library, ok := providerAs[LibraryProvider](provider)
	if !ok {
		return nil, errors.New("该站源不支持书架")
	}
	drama := Drama{
		ID:       strings.TrimSpace(input.Drama.ID),
		Title:    input.Drama.Title,
		Name:     input.Drama.Title,
		Source:   canonicalProviderSource(input.Source),
		SourceID: strings.TrimSpace(input.Drama.SourceID),
		Cover:    input.Drama.Cover,
		Desc:     input.Drama.Description,
	}
	if drama.ID == "" && drama.SourceID != "" {
		drama.ID = ProviderDramaID(drama.Source, drama.SourceID)
	}
	if err := library.LibraryWrite(ctx, strings.TrimSpace(input.Kind), drama, input.Add); err != nil {
		if errors.Is(err, ErrLibraryWriteUnsupported) {
			return map[string]any{"ok": false, "unsupported": true, "message": err.Error()}, nil
		}
		return nil, err
	}
	return map[string]any{"ok": true}, nil
}

func (engine *nativeEngine) readingComicImage(ctx context.Context, input nativeInput) (map[string]any, error) {
	address := strings.TrimSpace(input.URL)
	provider, descriptor, err := engine.readingProvider(input.Source)
	if err != nil {
		return nil, err
	}
	allowlist, ok := providerAs[AddressAllowlist](provider)
	if !ok {
		return nil, errors.New("该站源不支持图片代理")
	}
	if _, err := allowlist.AllowedAddress(address); err != nil {
		return nil, err
	}
	path := engine.readingImagePath(descriptor.ID, address)
	if info, statErr := os.Stat(path); statErr == nil && info.Size() > 0 {
		return map[string]any{"path": path}, nil
	}
	request := HTTPRequest{
		Label:     "图片",
		Method:    http.MethodGet,
		URL:       address,
		Header:    map[string]string{"Accept": "image/avif,image/webp,image/*,*/*;q=0.8"},
		Limit:     ProviderMaxBodyBytes,
		Timeout:   readingImageTimeout,
		AnyStatus: false,
	}
	if referer := strings.TrimSpace(input.Referer); referer != "" {
		request.Header["Referer"] = referer
	}
	response, err := engine.downloader.Fetch(ctx, request)
	if err != nil {
		return nil, err
	}
	if response.Status < 200 || response.Status >= 300 {
		return nil, fmt.Errorf("图片加载失败（HTTP %d）", response.Status)
	}
	if len(response.Body) == 0 {
		return nil, errors.New("图片内容为空")
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return nil, err
	}
	if err := os.WriteFile(path, response.Body, 0o644); err != nil {
		return nil, err
	}
	engine.trimReadingImages(filepath.Dir(path))
	return map[string]any{"path": path}, nil
}

func (engine *nativeEngine) readingImagePath(source, address string) string {
	sum := sha256.Sum256([]byte(address))
	name := hex.EncodeToString(sum[:])[:32] + ".img"
	return filepath.Join(engine.cacheDirectory, readingImageDirectory, source, name)
}

func (engine *nativeEngine) trimReadingImages(directory string) {
	entries, err := os.ReadDir(directory)
	if err != nil {
		return
	}
	type imageFile struct {
		path      string
		size      int64
		updatedAt time.Time
	}
	files := make([]imageFile, 0, len(entries))
	var total int64
	for _, entry := range entries {
		if entry.IsDir() || !strings.HasSuffix(entry.Name(), ".img") {
			continue
		}
		info, err := entry.Info()
		if err != nil {
			continue
		}
		files = append(files, imageFile{path: filepath.Join(directory, entry.Name()), size: info.Size(), updatedAt: info.ModTime()})
		total += info.Size()
	}
	if len(files) <= readingImageCacheFiles && total <= readingImageCacheBytes {
		return
	}
	sort.Slice(files, func(i, j int) bool { return files[i].updatedAt.Before(files[j].updatedAt) })
	remaining := len(files)
	for _, file := range files {
		if remaining <= readingImageCacheFiles && total <= readingImageCacheBytes {
			break
		}
		if err := os.Remove(file.path); err != nil {
			continue
		}
		total -= file.size
		remaining--
	}
}
