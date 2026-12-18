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
	contentKindMixed = "mixed"

	readingImageDirectory   = "comic-images"
	readingImageCacheBytes  = 256 << 20
	readingImageCacheFiles  = 2000
	readingImageTimeout     = 30 * time.Second
	readingLibraryPageLimit = 500
)

func normalizeContentKind(kind string) string {
	switch strings.ToLower(strings.TrimSpace(kind)) {
	case contentKindVideo:
		return contentKindVideo
	case contentKindComic:
		return contentKindComic
	case contentKindNovel:
		return contentKindNovel
	}
	return ""
}

func fallbackContentKind(descriptorKind string) string {
	switch descriptorKind {
	case contentKindComic:
		return contentKindComic
	case contentKindNovel:
		return contentKindNovel
	default:
		return contentKindVideo
	}
}

func contentKindForDrama(drama Drama, sourceKind string) string {
	if kind := normalizeContentKind(drama.Kind); kind != "" {
		return kind
	}
	switch {
	case drama.Comic:
		return contentKindComic
	case drama.Novel:
		return contentKindNovel
	}
	switch sourceKind {
	case contentKindComic, contentKindNovel, contentKindVideo:
		return sourceKind
	}
	return ""
}

func (engine *nativeEngine) itemContentKind(source, kind string) string {
	if normalized := normalizeContentKind(kind); normalized != "" {
		return normalized
	}
	return fallbackContentKind(engine.providerKind(source))
}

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

func descriptorContentKind(descriptor SourceDescriptor) string {
	switch descriptor.Kind {
	case contentKindComic, contentKindNovel, contentKindMixed, contentKindVideo:
		return descriptor.Kind
	default:
		return contentKindVideo
	}
}

func readingTask(source string, input readingContentRequest) Task {
	task := Task{DramaID: strings.TrimSpace(input.Drama.ID), DramaTitle: input.Drama.Title, Chapter: input.Chapter, Index: input.Index}
	if task.DramaID == "" && strings.TrimSpace(input.Drama.SourceID) != "" {
		task.DramaID = ProviderDramaID(canonicalProviderSource(source), strings.TrimSpace(input.Drama.SourceID))
	}
	return task
}

func (engine *nativeEngine) readingComicPages(ctx context.Context, input readingContentRequest) (ComicPages, error) {
	provider, _, err := engine.readingProvider(input.Source)
	if err != nil {
		return ComicPages{}, err
	}
	comic, ok := providerAs[ComicProvider](provider)
	if !ok {
		return ComicPages{}, errors.New("该站源不支持漫画阅读")
	}
	pages, err := comic.ComicPages(ctx, readingTask(input.Source, input))
	if err != nil {
		return ComicPages{}, readingVerifyError(err)
	}
	filtered := make([]ComicPage, 0, len(pages.Pages))
	for _, page := range pages.Pages {
		page.URL = strings.TrimSpace(page.URL)
		page.Referer = strings.TrimSpace(page.Referer)
		page.Text = strings.TrimSpace(page.Text)
		if page.URL == "" && page.Text == "" {
			continue
		}
		filtered = append(filtered, page)
	}
	if len(filtered) == 0 {
		return ComicPages{}, errors.New("本章没有可阅读的内容")
	}
	return ComicPages{Pages: filtered}, nil
}

func (engine *nativeEngine) readingNovelText(ctx context.Context, input readingContentRequest) (NovelChapter, error) {
	provider, _, err := engine.readingProvider(input.Source)
	if err != nil {
		return NovelChapter{}, err
	}
	novel, ok := providerAs[NovelProvider](provider)
	if !ok {
		return NovelChapter{}, errors.New("该站源不支持小说阅读")
	}
	chapter, err := novel.NovelText(ctx, readingTask(input.Source, input))
	if err != nil {
		return NovelChapter{}, readingVerifyError(err)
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

func (engine *nativeEngine) readingLibraryItems(ctx context.Context, input libraryItemsRequest) (map[string]any, error) {
	provider, _, err := engine.readingProvider(input.Source)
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
		return nil, readingVerifyError(err)
	}
	items := make([]LibraryDrama, 0, len(result.Items))
	for _, drama := range result.Items {
		item := NativeNormalize(drama)
		item.Kind = engine.itemContentKind(input.Source, item.Kind)
		items = append(items, item)
	}
	response := map[string]any{"items": items, "hasMore": result.HasMore, "page": page}
	if coverPaths := engine.covers.cachedPaths(items); len(coverPaths) > 0 {
		response["coverPaths"] = coverPaths
	}
	return response, nil
}

func (engine *nativeEngine) readingLibraryWrite(ctx context.Context, input libraryWriteRequest) (map[string]any, error) {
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
		Kind:     normalizeContentKind(input.Drama.Kind),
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

func readingVerifyError(err error) error {
	if err == nil {
		return nil
	}
	message := err.Error()
	if strings.Contains(message, "1020") || strings.Contains(message, "拒绝访问") ||
		strings.Contains(message, "拒绝当前网络") || strings.Contains(message, "拒绝了当前请求") {
		return errors.New("站点直接拒绝当前网络的访问（1020），请更换网络或代理后重试")
	}
	if strings.Contains(message, "浏览器验证") || strings.Contains(message, "Cloudflare") || strings.Contains(message, "人机验证") {
		return errors.New("站源需要人机验证，请先完成人机验证后再试")
	}
	return err
}

func (engine *nativeEngine) readingComicImage(ctx context.Context, input comicImageRequest) (map[string]any, error) {
	address := strings.TrimSpace(input.URL)
	provider, descriptor, err := engine.readingProvider(input.Source)
	if err != nil {
		return nil, err
	}
	allowlist, ok := provider.(AddressAllowlist)
	if !ok {
		return nil, errors.New("该站源不支持图片代理")
	}
	if _, err := allowlist.AllowedAddress(address); err != nil {
		return nil, err
	}
	path := engine.readingImagePath(descriptor.ID, address)
	if cached, readErr := os.ReadFile(path); readErr == nil && isImagePayload(cached) {
		return map[string]any{"path": path}, nil
	}
	referer := strings.TrimSpace(input.Referer)
	var body []byte
	if fetcher, ok := provider.(ComicImageFetcher); ok {
		body, err = fetcher.ComicImage(ctx, address, referer)
	} else {
		body, err = engine.readingImageRequest(ctx, address, referer)
	}
	if err != nil {
		return nil, err
	}
	if !isImagePayload(body) {
		return nil, errors.New("图片内容无法识别，可能被站点拦截")
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return nil, err
	}
	if err := os.WriteFile(path, body, 0o644); err != nil {
		return nil, err
	}
	engine.trimReadingImages(filepath.Dir(path))
	return map[string]any{"path": path}, nil
}

func (engine *nativeEngine) readingImageRequest(ctx context.Context, address, referer string) ([]byte, error) {
	header := map[string]string{
		"Accept":          "image/avif,image/webp,image/*,*/*;q=0.8",
		"Accept-Language": "zh-CN,zh;q=0.9",
		"User-Agent":      UserAgent,
	}
	if referer != "" {
		header["Referer"] = referer
	}
	response, err := engine.downloader.Fetch(ctx, HTTPRequest{
		Label:     "图片",
		Method:    http.MethodGet,
		URL:       address,
		Header:    header,
		Limit:     ProviderMaxBodyBytes,
		Timeout:   readingImageTimeout,
		AnyStatus: true,
	})
	if err != nil {
		return nil, err
	}
	if response.Status < 200 || response.Status >= 300 {
		return nil, fmt.Errorf("图片请求失败（HTTP %d）", response.Status)
	}
	return response.Body, nil
}

func looksLikeHTML(body []byte) bool {
	trimmed := strings.TrimSpace(strings.TrimPrefix(string(body), "\ufeff"))
	return strings.HasPrefix(trimmed, "<")
}

func isImagePayload(body []byte) bool {
	if len(body) < 12 || looksLikeHTML(body) {
		return false
	}
	switch {
	case body[0] == 0xFF && body[1] == 0xD8 && body[2] == 0xFF:
		return true
	case body[0] == 0x89 && body[1] == 'P' && body[2] == 'N' && body[3] == 'G':
		return true
	case body[0] == 'G' && body[1] == 'I' && body[2] == 'F' && body[3] == '8':
		return true
	case body[0] == 'B' && body[1] == 'M':
		return true
	case body[0] == 'R' && body[1] == 'I' && body[2] == 'F' && body[3] == 'F' &&
		body[8] == 'W' && body[9] == 'E' && body[10] == 'B' && body[11] == 'P':
		return true
	case body[4] == 'f' && body[5] == 't' && body[6] == 'y' && body[7] == 'p':
		return true
	}
	return false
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
