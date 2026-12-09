package core

import (
	"bytes"
	"context"
	"crypto/rand"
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

var nativeProjectURL = ""

var releaseMirrorPrefixes = []string{
	"https://gh-proxy.org/",
	"https://gh-proxy.com/",
	"https://edgeone.gh-proxy.org/",
	"https://ghfast.top/",
}

const releaseMirrorProbeTimeout = 6 * time.Second

var nativeAppVersionPattern = regexp.MustCompile(`^\d+\.\d+\.\d+\+(\d+)$`)
var nativeInstallIDPattern = regexp.MustCompile(`^[0-9a-f]{32}$`)

type nativeUpdate struct {
	Available   bool   `json:"available"`
	Version     string `json:"version,omitempty"`
	URL         string `json:"url,omitempty"`
	DownloadURL string `json:"downloadUrl,omitempty"`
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
	if _, valid := nativeAppBuildNumber(version); !valid {
		return errors.New("应用版本号无效")
	}
	servers := nativeUpdateServers()
	if len(servers) == 0 {
		return nil
	}
	id, err := engine.installID()
	if err != nil {
		return err
	}
	payload, err := json.Marshal(map[string]string{"id": id, "version": version, "platform": runtime.GOOS, "build": nativeAppBuildSlug()})
	if err != nil {
		return err
	}
	for _, server := range servers {
		if err = engine.postUsage(ctx, server, payload); err == nil || ctx.Err() != nil {
			return err
		}
	}
	return err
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
	servers := nativeUpdateServers()
	var latest nativeUpdate
	var err error
	if len(servers) == 0 {
		// 没有自建更新服务器时直接读 GitHub 发布信息，自己 fork 的项目也能检查更新。
		latest, err = engine.fetchGitHubLatest(ctx)
	} else {
		for _, server := range servers {
			if latest, err = engine.fetchLatest(ctx, server); err == nil || ctx.Err() != nil {
				break
			}
		}
	}
	if err != nil {
		return nativeUpdate{}, fmt.Errorf("更新服务器请求失败：%w", err)
	}
	number, valid := nativeAppBuildNumber(latest.Version)
	if !valid {
		return nativeUpdate{}, errors.New("更新服务器没有返回有效的版本号")
	}
	if number <= current {
		return nativeUpdate{}, nil
	}
	prefix := nativeReleasePrefix()
	if prefix == "" {
		return nativeUpdate{}, errors.New("这个安装包没有配置项目地址，无法确认新版本的发布页")
	}
	if !strings.HasPrefix(latest.URL, prefix) {
		return nativeUpdate{}, errors.New("更新服务器返回的发布页不属于本项目，已忽略")
	}
	downloadURL := nativeReleaseDownloadURL(
		latest.Version,
		latest.URL,
		runtime.GOOS,
		runtime.GOARCH,
		isPortableWindows(),
	)
	return nativeUpdate{
		Available:   true,
		Version:     latest.Version,
		URL:         latest.URL,
		DownloadURL: downloadURL,
	}, nil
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
	prefix := nativeReleasePrefix()
	if prefix == "" {
		return "", errors.New("这个安装包没有配置项目地址，无法生成镜像下载链接")
	}
	if !strings.HasPrefix(directURL, prefix+"download/") {
		return "", errors.New("下载链接不属于本项目，已忽略")
	}
	if len(releaseMirrorPrefixes) == 0 {
		return "", errors.New("未配置可用镜像源")
	}
	probeCtx, cancel := context.WithTimeout(ctx, releaseMirrorProbeTimeout)
	defer cancel()

	type probeResult struct {
		url string
		err error
	}
	results := make(chan probeResult, len(releaseMirrorPrefixes))
	for _, mirror := range releaseMirrorPrefixes {
		candidate := strings.TrimRight(mirror, "/") + "/" + directURL
		go func(target string) {
			err := engine.probeReleaseMirror(probeCtx, target)
			results <- probeResult{url: target, err: err}
		}(candidate)
	}

	var lastErr error
	for range releaseMirrorPrefixes {
		result := <-results
		if result.err == nil {
			cancel()
			return result.url, nil
		}
		lastErr = result.err
	}
	if lastErr != nil {
		return "", fmt.Errorf("镜像测速失败：%w", lastErr)
	}
	return "", errors.New("所有镜像源均不可用")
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

// nativeGitHubAPIBase 供测试覆写，正式环境用 GitHub 公开 API。
var nativeGitHubAPIBase = "https://api.github.com"

// nativeReleaseTagPattern 匹配 CI 打出的发布标签，例如 app-v2.0.7-120。
var nativeReleaseTagPattern = regexp.MustCompile(`^app-v(\d+\.\d+\.\d+)-(\d+)$`)

// nativeProjectSlug 从项目地址里取出 owner/repo，非 GitHub 地址返回空。
func nativeProjectSlug() string {
	project := strings.TrimRight(strings.TrimSpace(nativeProjectURL), "/")
	const prefix = "https://github.com/"
	if !strings.HasPrefix(project, prefix) {
		return ""
	}
	slug := strings.TrimPrefix(project, prefix)
	if strings.Count(slug, "/") != 1 || strings.ContainsAny(slug, "?#") {
		return ""
	}
	return slug
}

// fetchGitHubLatest 在未配置更新服务器时直接读项目的最新正式发布。
func (engine *nativeEngine) fetchGitHubLatest(ctx context.Context) (nativeUpdate, error) {
	slug := nativeProjectSlug()
	if slug == "" {
		return nativeUpdate{}, errors.New("这个安装包没有配置更新服务器，无法检查更新")
	}
	base := strings.TrimRight(nativeGitHubAPIBase, "/")
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, base+"/repos/"+slug+"/releases/latest", nil)
	if err != nil {
		return nativeUpdate{}, err
	}
	request.Header.Set("Accept", "application/vnd.github+json")
	request.Header.Set("User-Agent", "guoapp-update")
	response, err := engine.downloader.client.Do(request)
	if err != nil {
		return nativeUpdate{}, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return nativeUpdate{}, fmt.Errorf("检查更新失败：HTTP %d", response.StatusCode)
	}
	var release struct {
		TagName string `json:"tag_name"`
		HTMLURL string `json:"html_url"`
	}
	if err := json.NewDecoder(io.LimitReader(response.Body, 1<<20)).Decode(&release); err != nil {
		return nativeUpdate{}, err
	}
	match := nativeReleaseTagPattern.FindStringSubmatch(strings.TrimSpace(release.TagName))
	if match == nil {
		return nativeUpdate{}, fmt.Errorf("发布版本号无法识别：%s", release.TagName)
	}
	releaseURL := strings.TrimSpace(release.HTMLURL)
	if releaseURL == "" {
		releaseURL = strings.TrimSuffix(strings.TrimRight(strings.TrimSpace(nativeProjectURL), "/"), "/") +
			"/releases/tag/" + url.PathEscape(release.TagName)
	}
	return nativeUpdate{Available: true, Version: match[1] + "+" + match[2], URL: releaseURL}, nil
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
