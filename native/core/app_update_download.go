package core

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"time"
)

const (
	updateDownloadTimeout   = 20 * time.Minute
	updateDownloadBuffer    = 64 << 10
	updateDownloadNameLimit = 120
)

type updateDownloadRequest struct {
	URL         string `json:"url"`
	FallbackURL string `json:"fallbackUrl"`
	Version     string `json:"version"`
}

type nativeUpdateDownloadStatus struct {
	Status   string `json:"status"`
	Received int64  `json:"received"`
	Total    int64  `json:"total"`
	Path     string `json:"path,omitempty"`
	Error    string `json:"error,omitempty"`
}

type nativeUpdateDownload struct {
	mu       sync.Mutex
	status   string
	received int64
	total    int64
	path     string
	message  string
}

func updateDownloadCandidates(request updateDownloadRequest) []string {
	urls := make([]string, 0, 2)
	for _, value := range []string{request.URL, request.FallbackURL} {
		value = strings.TrimSpace(value)
		if value == "" {
			continue
		}
		duplicate := false
		for _, existing := range urls {
			if existing == value {
				duplicate = true
				break
			}
		}
		if !duplicate {
			urls = append(urls, value)
		}
	}
	return urls
}

func (engine *nativeEngine) updateDownloadAllowed(address string) bool {
	address = strings.TrimSpace(address)
	project := strings.TrimRight(strings.TrimSpace(nativeProjectURL), "/")
	if address == "" || project == "" {
		return false
	}
	assetPrefix := project + "/releases/download/"
	if strings.HasPrefix(address, assetPrefix) {
		return true
	}
	for _, mirror := range releaseMirrorPrefixes {
		base := strings.TrimRight(strings.TrimSpace(mirror), "/") + "/"
		if base != "/" && strings.HasPrefix(address, base+assetPrefix) {
			return true
		}
	}
	return false
}

func updateDownloadSafeName(value string) string {
	cleaned := strings.Builder{}
	for _, char := range strings.TrimSpace(value) {
		switch {
		case char >= 'a' && char <= 'z', char >= 'A' && char <= 'Z', char >= '0' && char <= '9',
			char == '.', char == '_', char == '-', char == '+':
			cleaned.WriteRune(char)
		default:
			cleaned.WriteRune('_')
		}
	}
	result := strings.Trim(cleaned.String(), "._")
	if len(result) > updateDownloadNameLimit {
		result = result[:updateDownloadNameLimit]
	}
	if result == "" || strings.Contains(result, "..") {
		return ""
	}
	return result
}

func updateDownloadFileName(rawURL, version string) string {
	if parsed, err := url.Parse(strings.TrimSpace(rawURL)); err == nil && parsed.Host != "" {
		segment := path.Base(strings.TrimSuffix(parsed.Path, "/"))
		if decoded, unescapeErr := url.PathUnescape(segment); unescapeErr == nil {
			segment = decoded
		}
		if name := updateDownloadSafeName(segment); name != "" {
			return name
		}
	}
	label := updateDownloadSafeName(version)
	if label == "" {
		label = "latest"
	}
	return "buliao-update-" + label + ".bin"
}

func (engine *nativeEngine) updateDownloadTarget(rawURL, version string) (string, error) {
	base := strings.TrimSpace(engine.cacheDirectory)
	if base == "" {
		base = strings.TrimSpace(engine.directory)
	}
	if base == "" {
		if cached, err := os.UserCacheDir(); err == nil {
			base = filepath.Join(cached, "buliao")
		} else {
			base = os.TempDir()
		}
	}
	directory := filepath.Join(base, "updates")
	if err := os.MkdirAll(directory, 0700); err != nil {
		return "", err
	}
	return filepath.Join(directory, updateDownloadFileName(rawURL, version)), nil
}

func (engine *nativeEngine) updateDownloadClient() *http.Client {
	client := &http.Client{
		CheckRedirect: func(_ *http.Request, via []*http.Request) error {
			if len(via) >= 10 {
				return errors.New("安装包跳转次数过多")
			}
			return nil
		},
	}
	var shared *http.Client
	if engine.downloader != nil {
		shared = engine.downloader.client
	}
	if shared != nil {
		client.Transport = shared.Transport
	}
	return client
}

func (engine *nativeEngine) startUpdateDownload(request updateDownloadRequest) (nativeUpdateDownloadStatus, error) {
	urls := updateDownloadCandidates(request)
	if len(urls) == 0 {
		return nativeUpdateDownloadStatus{}, errors.New("缺少安装包下载地址")
	}
	for _, address := range urls {
		if !engine.updateDownloadAllowed(address) {
			return nativeUpdateDownloadStatus{}, errors.New("下载链接不属于本项目，已忽略")
		}
	}
	target, err := engine.updateDownloadTarget(urls[0], request.Version)
	if err != nil {
		return nativeUpdateDownloadStatus{}, err
	}
	state := &engine.updateDownload
	state.mu.Lock()
	if state.status == "downloading" {
		snapshot := state.snapshotLocked()
		state.mu.Unlock()
		return snapshot, errors.New("正在下载更新包，请稍候")
	}
	state.status = "downloading"
	state.received = 0
	state.total = 0
	state.path = ""
	state.message = ""
	snapshot := state.snapshotLocked()
	state.mu.Unlock()
	go engine.runUpdateDownload(urls, target)
	return snapshot, nil
}

func (engine *nativeEngine) runUpdateDownload(urls []string, target string) {
	ctx, cancel := context.WithTimeout(context.Background(), updateDownloadTimeout)
	defer cancel()
	client := engine.updateDownloadClient()
	failures := make([]string, 0, len(urls))
	for _, address := range urls {
		engine.setUpdateDownloadProgress(0, 0)
		err := engine.fetchUpdateFile(ctx, client, address, target)
		if err == nil {
			engine.finishUpdateDownload(target)
			return
		}
		if ctx.Err() != nil {
			failures = append(failures, "下载更新包超时")
			break
		}
		failures = append(failures, PublicError(err).Error())
	}
	engine.failUpdateDownload(strings.Join(failures, "；"))
}

func (engine *nativeEngine) fetchUpdateFile(ctx context.Context, client *http.Client, address, target string) error {
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, address, nil)
	if err != nil {
		return err
	}
	request.Header.Set("User-Agent", "buliao-updater")
	request.Header.Set("Accept", "application/octet-stream")
	response, err := client.Do(request)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return fmt.Errorf("下载安装包失败（HTTP %d）", response.StatusCode)
	}
	contentType := strings.ToLower(strings.TrimSpace(response.Header.Get("Content-Type")))
	if strings.HasPrefix(contentType, "text/") {
		return errors.New("返回了网页而非安装包")
	}
	total := response.ContentLength
	if total < 0 {
		total = 0
	}
	part := target + ".part"
	_ = os.Remove(part)
	file, err := os.OpenFile(part, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0600)
	if err != nil {
		return err
	}
	completed := false
	defer func() {
		if file != nil {
			_ = file.Close()
		}
		if !completed {
			_ = os.Remove(part)
		}
	}()
	engine.setUpdateDownloadProgress(0, total)
	buffer := make([]byte, updateDownloadBuffer)
	var received int64
	for {
		read, readErr := response.Body.Read(buffer)
		if read > 0 {
			if _, err := file.Write(buffer[:read]); err != nil {
				return err
			}
			received += int64(read)
			engine.setUpdateDownloadProgress(received, total)
		}
		if readErr == io.EOF {
			break
		}
		if readErr != nil {
			return readErr
		}
	}
	if received <= 0 {
		return errors.New("安装包内容为空")
	}
	if err := file.Close(); err != nil {
		return err
	}
	file = nil
	if runtime.GOOS != "windows" {
		_ = os.Chmod(part, 0700)
	}
	if err := os.Remove(target); err != nil && !os.IsNotExist(err) {
		return err
	}
	if err := os.Rename(part, target); err != nil {
		return err
	}
	completed = true
	return nil
}

func (engine *nativeEngine) setUpdateDownloadProgress(received, total int64) {
	state := &engine.updateDownload
	state.mu.Lock()
	state.received = received
	state.total = total
	state.mu.Unlock()
}

func (engine *nativeEngine) finishUpdateDownload(target string) {
	state := &engine.updateDownload
	state.mu.Lock()
	state.status = "done"
	state.path = target
	state.message = ""
	state.mu.Unlock()
}

func (engine *nativeEngine) failUpdateDownload(message string) {
	if strings.TrimSpace(message) == "" {
		message = "下载安装包失败，请稍后重试"
	}
	state := &engine.updateDownload
	state.mu.Lock()
	state.status = "error"
	state.message = message
	state.mu.Unlock()
}

func (engine *nativeEngine) updateDownloadSnapshot() nativeUpdateDownloadStatus {
	state := &engine.updateDownload
	state.mu.Lock()
	defer state.mu.Unlock()
	return state.snapshotLocked()
}

func (state *nativeUpdateDownload) snapshotLocked() nativeUpdateDownloadStatus {
	status := state.status
	if status == "" {
		status = "idle"
	}
	return nativeUpdateDownloadStatus{
		Status:   status,
		Received: state.received,
		Total:    state.total,
		Path:     state.path,
		Error:    state.message,
	}
}
