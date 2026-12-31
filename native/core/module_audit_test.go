package core

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

type auditHost struct {
	Host
	mu    sync.Mutex
	state map[string][]byte
}

func (h *auditHost) Reserve(context.Context, string, string) (uint64, error) { return 0, nil }
func (h *auditHost) Retries() int                                            { return 2 }
func (h *auditHost) MaxPages() int                                           { return 100 }
func (h *auditHost) ResolveRedirect(_ context.Context, raw string) (string, error) {
	return raw, nil
}
func (h *auditHost) BaseURL(string) string       { return "" }
func (h *auditHost) PreferredSite(string) string { return "" }
func (h *auditHost) RememberSite(string, string) {}
func (h *auditHost) LoadState(name string) ([]byte, error) {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.state[name], nil
}
func (h *auditHost) SaveState(name string, data []byte) error {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.state[name] = data
	return nil
}
func (h *auditHost) PrepareWebMedia(_ context.Context, media ProviderMedia, _ string) (ProviderMedia, error) {
	return media, nil
}
func (h *auditHost) FinishMedia(_ context.Context, media ProviderMedia, _ string) (ProviderMedia, error) {
	return media, nil
}
func (h *auditHost) FetchPlaylist(_ context.Context, address, referer string, _ *MediaCredentials, _ MediaTransform) (string, string, error) {
	body, final, err := auditGet(address, referer, "", "")
	return string(body), final, err
}
func (h *auditHost) FetchText(ctx context.Context, request TextRequest) (TextResponse, error) {
	body, final, err := auditGet(request.URL, request.Referer, request.Cookie, request.UserAgent)
	return TextResponse{Body: string(body), URL: final}, err
}
func (h *auditHost) Fetch(ctx context.Context, request HTTPRequest) (HTTPResponse, error) {
	method := request.Method
	if method == "" {
		method = http.MethodGet
	}
	client := &http.Client{Timeout: 20 * time.Second}
	if request.NoRedirect || !request.FollowRedirects {
		client.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
	}
	var reader io.Reader
	if len(request.Body) > 0 {
		reader = strings.NewReader(string(request.Body))
	}
	req, err := http.NewRequestWithContext(ctx, method, request.URL, reader)
	if err != nil {
		return HTTPResponse{}, err
	}
	for key, value := range request.Header {
		req.Header.Set(key, value)
	}
	if req.Header.Get("User-Agent") == "" {
		req.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36")
	}
	resp, err := client.Do(req)
	if err != nil {
		return HTTPResponse{}, err
	}
	defer resp.Body.Close()
	limit := request.Limit
	if limit <= 0 {
		limit = 8 << 20
	}
	body, readErr := io.ReadAll(io.LimitReader(resp.Body, limit))
	if readErr != nil {
		return HTTPResponse{}, readErr
	}
	result := HTTPResponse{Status: resp.StatusCode, Header: resp.Header.Clone(), Body: body, URL: request.URL}
	if resp.Request != nil && resp.Request.URL != nil {
		result.URL = resp.Request.URL.String()
	}
	accepted := false
	for _, status := range request.AcceptJSONStatus {
		if status == resp.StatusCode {
			accepted = true
			break
		}
	}
	if !request.AnyStatus && !accepted && (resp.StatusCode < 200 || resp.StatusCode >= 300) {
		return result, fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	return result, nil
}

func auditGet(address, referer, cookie, userAgent string) ([]byte, string, error) {
	client := &http.Client{Timeout: 20 * time.Second}
	req, err := http.NewRequest(http.MethodGet, address, nil)
	if err != nil {
		return nil, address, err
	}
	if referer != "" {
		req.Header.Set("Referer", referer)
	}
	if cookie != "" {
		req.Header.Set("Cookie", cookie)
	}
	if userAgent != "" {
		req.Header.Set("User-Agent", userAgent)
	} else {
		req.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36")
	}
	resp, err := client.Do(req)
	if err != nil {
		return nil, address, err
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, 8<<20))
	if err != nil {
		return nil, address, err
	}
	final := address
	if resp.Request != nil && resp.Request.URL != nil {
		final = resp.Request.URL.String()
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 400 {
		return body, final, fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	return body, final, nil
}

func TestModuleAudit(t *testing.T) {
	root := os.Getenv("MODULE_AUDIT_DIR")
	if root == "" {
		t.Skip("MODULE_AUDIT_DIR not set")
	}
	output := os.Getenv("MODULE_AUDIT_OUT")
	if output == "" {
		output = filepath.Join(os.TempDir(), "buliao-module-audit.jsonl")
	}
	entries, err := os.ReadDir(root)
	if err != nil {
		t.Fatal(err)
	}
	var dirs []string
	only := os.Getenv("MODULE_AUDIT_ONLY")
	for _, entry := range entries {
		if !entry.IsDir() {
			continue
		}
		if only != "" && !strings.Contains(only, entry.Name()) {
			continue
		}
		dirs = append(dirs, filepath.Join(root, entry.Name()))
	}

	file, err := os.Create(output)
	if err != nil {
		t.Fatal(err)
	}
	defer file.Close()
	var writeMu sync.Mutex
	workers := 8
	queue := make(chan string)
	var wait sync.WaitGroup
	for index := 0; index < workers; index++ {
		wait.Add(1)
		go func() {
			defer wait.Done()
			for directory := range queue {
				result := auditModule(directory)
				encoded, _ := json.Marshal(result)
				writeMu.Lock()
				fmt.Fprintln(file, string(encoded))
				writeMu.Unlock()
			}
		}()
	}
	for _, directory := range dirs {
		queue <- directory
	}
	close(queue)
	wait.Wait()
	fmt.Printf("audited %d modules -> %s\n", len(dirs), output)
}

func auditModule(directory string) map[string]any {
	id := filepath.Base(directory)
	result := map[string]any{"id": id}
	started := time.Now()
	defer func() { result["elapsedMs"] = time.Since(started).Milliseconds() }()
	module, err := readModule(directory)
	if err != nil {
		result["readError"] = err.Error()
		return result
	}
	provider := module.provider(&auditHost{state: map[string][]byte{}})
	ctx, cancel := context.WithTimeout(context.Background(), 45*time.Second)
	defer cancel()

	note := func(name string, err error) {
		if err != nil {
			message := err.Error()
			if len(message) > 500 {
				message = message[:500]
			}
			result[name+"Error"] = message
		}
	}

	cats, err := provider.Categories(ctx, true)
	note("categories", err)
	result["categories"] = len(cats)
	category := ""
	if len(cats) > 0 {
		category = cats[0].ID
		result["category"] = category
	}
	items, more, err := provider.CatalogPage(ctx, 1, category)
	note("catalog", err)
	result["catalogItems"] = len(items)
	result["catalogMore"] = more
	if len(items) > 0 {
		result["firstItem"] = items[0].Title
		result["firstSourceId"] = items[0].SourceID
	}
	if searcher, ok := providerAs[Searcher](provider); ok {
		found, _, err := searcher.Search(ctx, 1, "爱情")
		note("search", err)
		result["searchItems"] = len(found)
	}
	if len(items) > 0 {
		detailCtx, detailCancel := context.WithTimeout(context.Background(), 45*time.Second)
		drama, chapters, detailErr := provider.Detail(detailCtx, items[0].SourceID)
		detailCancel()
		note("detail", detailErr)
		result["detailChapters"] = len(chapters)
		result["detailTitle"] = drama.Title
	}
	return result
}
