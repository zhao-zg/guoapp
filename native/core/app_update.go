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

var nativeAppVersionPattern = regexp.MustCompile(`^\d+\.\d+\.\d+\+(\d+)(?:-pre\.(\d{8})\.([0-9a-f]{7,40}))?$`)
var nativeInstallIDPattern = regexp.MustCompile(`^[0-9a-f]{32}$`)
var nativePrereleaseAssetPattern = regexp.MustCompile(`^buliao-(\d+\.\d+\.\d+\+\d+(?:-pre\.\d{8}\.[0-9a-f]{7,40}))-(.+)$`)
var nativeHrefPattern = regexp.MustCompile(`href="([^"]+)"`)

const nativePrereleaseTag = "app-pre-release"

var errNativePrereleaseNotFound = errors.New("项目尚未发布开发版")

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

func nativeAppBuildSlug() string { return "buliao" }

type nativeAppVersion struct {
	build int
	pre   string
}

func parseNativeAppVersion(version string) (nativeAppVersion, bool) {
	match := nativeAppVersionPattern.FindStringSubmatch(version)
	if match == nil {
		return nativeAppVersion{}, false
	}
	number, err := strconv.Atoi(match[1])
	if err != nil {
		return nativeAppVersion{}, false
	}
	pre := ""
	if match[2] != "" {
		pre = match[2] + "." + match[3]
	}
	return nativeAppVersion{build: number, pre: pre}, true
}

func compareNativeAppVersion(a, b nativeAppVersion) int {
	if a.build != b.build {
		if a.build < b.build {
			return -1
		}
		return 1
	}
	if a.pre == b.pre {
		return 0
	}
	if a.pre == "" {
		return 1
	}
	if b.pre == "" {
		return -1
	}
	return strings.Compare(a.pre, b.pre)
}

func nativeAppBuildNumber(version string) (int, bool) {
	parsed, valid := parseNativeAppVersion(version)
	return parsed.build, valid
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

func (engine *nativeEngine) checkUpdate(ctx context.Context, version string, includePrerelease bool) (nativeUpdate, error) {
	current, valid := parseNativeAppVersion(version)
	if !valid {
		return nativeUpdate{}, errors.New("应用版本号无效")
	}
	var candidates []nativeUpdate
	var failures []error
	stable, err := engine.fetchLatestStable(ctx)
	if err != nil {
		failures = append(failures, fmt.Errorf("更新服务器请求失败：%w", err))
	} else if candidate, ok := parseNativeAppVersion(stable.Version); !ok {
		failures = append(failures, errors.New("更新服务器没有返回有效的版本号"))
	} else if compareNativeAppVersion(candidate, current) > 0 {
		candidates = append(candidates, stable)
	}
	if includePrerelease && ctx.Err() == nil {
		prerelease, err := engine.fetchGitHubPrerelease(ctx)
		if err != nil {
			if !errors.Is(err, errNativePrereleaseNotFound) {
				failures = append(failures, fmt.Errorf("开发版更新请求失败：%w", err))
			}
		} else if candidate, ok := parseNativeAppVersion(prerelease.Version); !ok {
			failures = append(failures, errors.New("开发版没有返回有效的版本号"))
		} else if compareNativeAppVersion(candidate, current) > 0 {
			candidates = append(candidates, prerelease)
		}
	}
	if ctx.Err() != nil {
		return nativeUpdate{}, ctx.Err()
	}
	if len(candidates) == 0 {
		if len(failures) > 0 {
			return nativeUpdate{}, failures[0]
		}
		return nativeUpdate{}, nil
	}
	latest := candidates[0]
	for _, candidate := range candidates[1:] {
		candidateVersion, _ := parseNativeAppVersion(candidate.Version)
		latestVersion, _ := parseNativeAppVersion(latest.Version)
		if compareNativeAppVersion(candidateVersion, latestVersion) > 0 {
			latest = candidate
		}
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

func (engine *nativeEngine) fetchLatestStable(ctx context.Context) (nativeUpdate, error) {
	servers := nativeUpdateServers()
	if len(servers) == 0 {
		// 没有自建更新服务器时直接读 GitHub 发布信息，自己 fork 的项目也能检查更新。
		return engine.fetchGitHubLatest(ctx)
	}
	var latest nativeUpdate
	var err error
	for _, server := range servers {
		if latest, err = engine.fetchLatest(ctx, server); err == nil || ctx.Err() != nil {
			break
		}
	}
	return latest, err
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

func nativeReleaseAssetSuffix(goos, goarch string, portable bool) string {
	switch goos {
	case "android":
		switch goarch {
		case "arm64":
			return "arm64-v8a.apk"
		case "arm":
			return "armeabi-v7a.apk"
		case "amd64":
			return "x86_64.apk"
		}
	case "windows":
		if goarch == "amd64" {
			if portable {
				return "windows-x64.zip"
			}
			return "windows-x64-setup.exe"
		}
	case "darwin":
		return "macos-universal.dmg"
	case "ios":
		return "ios-unsigned.ipa"
	case "linux":
		if goarch == "amd64" {
			return "linux-x86_64.AppImage"
		}
	}
	return ""
}

func nativeReleaseAssetName(version, goos, goarch string, portable bool) string {
	suffix := nativeReleaseAssetSuffix(goos, goarch, portable)
	if suffix == "" {
		return ""
	}
	return fmt.Sprintf("%s-%s-%s", nativeAppBuildSlug(), version, suffix)
}

func nativeReleaseTag(version, releaseURL string) string {
	prefix := nativeReleasePrefix() + "tag/"
	if strings.HasPrefix(releaseURL, prefix) {
		tag := strings.Trim(strings.TrimPrefix(releaseURL, prefix), "/")
		if tag != "" && !strings.Contains(tag, "/") {
			return tag
		}
	}
	if strings.Contains(version, "-pre.") {
		return nativePrereleaseTag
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

// nativeGitHubWebBase 供测试覆写。网页端点不受 api.github.com 的 60 次/小时配额限制，
// 未配置更新服务器时优先走这里，避免普通用户一检查更新就撞 403。
var nativeGitHubWebBase = "https://github.com"

// nativeReleaseTagPattern 匹配 CI 打出的发布标签，例如 app-v2.0.7-120。
var nativeReleaseTagPattern = regexp.MustCompile(`^app-v(\d+\.\d+\.\d+)-(\d+)$`)

// nativeReleaseAtomIDPattern 从 releases.atom 的条目 id 里取标签名。
var nativeReleaseAtomIDPattern = regexp.MustCompile(`<id>tag:github\.com,2008:Repository/\d+/([^<]+)</id>`)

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

// updateHTTPClient 复用下载器的连接池与超时，同时允许按需替换重定向策略。
func (engine *nativeEngine) updateHTTPClient(checkRedirect func(*http.Request, []*http.Request) error) *http.Client {
	shared := http.DefaultClient
	if engine.downloader != nil && engine.downloader.client != nil {
		shared = engine.downloader.client
	}
	return &http.Client{
		Transport:     shared.Transport,
		Timeout:       shared.Timeout,
		CheckRedirect: checkRedirect,
	}
}

// fetchGitHubLatest 在未配置更新服务器时读项目的最新正式发布。
// 顺序：网页 302 → releases.atom → GitHub API，前两个都不消耗 API 配额。
func (engine *nativeEngine) fetchGitHubLatest(ctx context.Context) (nativeUpdate, error) {
	slug := nativeProjectSlug()
	if slug == "" {
		return nativeUpdate{}, errors.New("这个安装包没有配置更新服务器，无法检查更新")
	}
	failures := make([]string, 0, 3)
	if latest, err := engine.fetchLatestFromRedirect(ctx, slug); err == nil {
		return latest, nil
	} else {
		failures = append(failures, err.Error())
	}
	if latest, err := engine.fetchLatestFromAtom(ctx, slug); err == nil {
		return latest, nil
	} else {
		failures = append(failures, err.Error())
	}
	if latest, err := engine.fetchLatestFromAPI(ctx, slug); err == nil {
		return latest, nil
	} else {
		failures = append(failures, err.Error())
	}
	return nativeUpdate{}, errors.New(strings.Join(failures, "；"))
}

// fetchGitHubPrerelease 读取滚动开发版发布 app-pre-release 的安装包列表。
func (engine *nativeEngine) fetchGitHubPrerelease(ctx context.Context) (nativeUpdate, error) {
	slug := nativeProjectSlug()
	if slug == "" {
		return nativeUpdate{}, errors.New("这个安装包没有配置 GitHub 项目地址，无法检查开发版")
	}
	failures := make([]string, 0, 2)
	notFound := true
	if latest, err := engine.fetchPrereleaseFromAssetsPage(ctx, slug); err == nil {
		return latest, nil
	} else {
		notFound = notFound && errors.Is(err, errNativePrereleaseNotFound)
		failures = append(failures, err.Error())
	}
	if latest, err := engine.fetchPrereleaseFromAPI(ctx, slug); err == nil {
		return latest, nil
	} else {
		notFound = notFound && errors.Is(err, errNativePrereleaseNotFound)
		failures = append(failures, err.Error())
	}
	if notFound {
		return nativeUpdate{}, errNativePrereleaseNotFound
	}
	return nativeUpdate{}, errors.New(strings.Join(failures, "；"))
}

func (engine *nativeEngine) fetchPrereleaseFromAssetsPage(ctx context.Context, slug string) (nativeUpdate, error) {
	base := strings.TrimRight(nativeGitHubWebBase, "/")
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, base+"/"+slug+"/releases/expanded_assets/"+nativePrereleaseTag, nil)
	if err != nil {
		return nativeUpdate{}, err
	}
	request.Header.Set("User-Agent", "buliao-update")
	response, err := engine.updateHTTPClient(nil).Do(request)
	if err != nil {
		return nativeUpdate{}, err
	}
	defer response.Body.Close()
	if response.StatusCode == http.StatusNotFound {
		return nativeUpdate{}, fmt.Errorf("%w（HTTP %d）", errNativePrereleaseNotFound, response.StatusCode)
	}
	if response.StatusCode != http.StatusOK {
		return nativeUpdate{}, fmt.Errorf("开发版发布页请求失败（HTTP %d）", response.StatusCode)
	}
	raw, err := io.ReadAll(io.LimitReader(response.Body, 4<<20))
	if err != nil {
		return nativeUpdate{}, err
	}
	marker := "/releases/download/" + nativePrereleaseTag + "/"
	assets := []string{}
	for _, match := range nativeHrefPattern.FindAllStringSubmatch(string(raw), -1) {
		parsed, err := url.Parse(strings.TrimSpace(match[1]))
		if err != nil {
			continue
		}
		index := strings.Index(parsed.Path, marker)
		if index < 0 {
			continue
		}
		name, err := url.PathUnescape(parsed.Path[index+len(marker):])
		if err != nil {
			continue
		}
		assets = append(assets, name)
	}
	return nativePrereleaseUpdateFromAssets(assets)
}

func (engine *nativeEngine) fetchPrereleaseFromAPI(ctx context.Context, slug string) (nativeUpdate, error) {
	base := strings.TrimRight(nativeGitHubAPIBase, "/")
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, base+"/repos/"+slug+"/releases/tags/"+nativePrereleaseTag, nil)
	if err != nil {
		return nativeUpdate{}, err
	}
	request.Header.Set("Accept", "application/vnd.github+json")
	request.Header.Set("User-Agent", "buliao-update")
	response, err := engine.updateHTTPClient(nil).Do(request)
	if err != nil {
		return nativeUpdate{}, err
	}
	defer response.Body.Close()
	if response.StatusCode == http.StatusNotFound {
		return nativeUpdate{}, fmt.Errorf("%w（HTTP %d）", errNativePrereleaseNotFound, response.StatusCode)
	}
	if response.StatusCode == http.StatusForbidden || response.StatusCode == http.StatusTooManyRequests {
		return nativeUpdate{}, fmt.Errorf("GitHub 接口请求过于频繁（HTTP %d）", response.StatusCode)
	}
	if response.StatusCode != http.StatusOK {
		return nativeUpdate{}, fmt.Errorf("GitHub 接口请求失败（HTTP %d）", response.StatusCode)
	}
	var release struct {
		TagName string `json:"tag_name"`
		Assets  []struct {
			Name string `json:"name"`
		} `json:"assets"`
	}
	if err := json.NewDecoder(io.LimitReader(response.Body, 1<<20)).Decode(&release); err != nil {
		return nativeUpdate{}, err
	}
	if release.TagName != nativePrereleaseTag {
		return nativeUpdate{}, fmt.Errorf("开发版发布标签无法识别：%s", release.TagName)
	}
	names := make([]string, 0, len(release.Assets))
	for _, asset := range release.Assets {
		names = append(names, asset.Name)
	}
	return nativePrereleaseUpdateFromAssets(names)
}

func nativePrereleaseUpdateFromAssets(assets []string) (nativeUpdate, error) {
	preferred := nativeReleaseAssetSuffix(runtime.GOOS, runtime.GOARCH, isPortableWindows())
	version := ""
	for _, asset := range assets {
		match := nativePrereleaseAssetPattern.FindStringSubmatch(asset)
		if match == nil {
			continue
		}
		if preferred != "" && strings.HasSuffix(asset, "-"+preferred) {
			version = match[1]
			break
		}
		if version == "" {
			version = match[1]
		}
	}
	if version == "" {
		return nativeUpdate{}, errors.New("开发版发布里没有可识别的安装包")
	}
	if _, valid := parseNativeAppVersion(version); !valid {
		return nativeUpdate{}, errors.New("开发版没有返回有效的版本号")
	}
	project := strings.TrimRight(strings.TrimSpace(nativeProjectURL), "/")
	return nativeUpdate{
		Available: true,
		Version:   version,
		URL:       project + "/releases/tag/" + nativePrereleaseTag,
	}, nil
}

// fetchLatestFromRedirect 请求 /releases/latest 但不跟随跳转，直接从 Location 里取标签。
func (engine *nativeEngine) fetchLatestFromRedirect(ctx context.Context, slug string) (nativeUpdate, error) {
	base := strings.TrimRight(nativeGitHubWebBase, "/")
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, base+"/"+slug+"/releases/latest", nil)
	if err != nil {
		return nativeUpdate{}, err
	}
	request.Header.Set("User-Agent", "buliao-update")
	client := engine.updateHTTPClient(func(*http.Request, []*http.Request) error {
		return http.ErrUseLastResponse
	})
	response, err := client.Do(request)
	if err != nil {
		return nativeUpdate{}, err
	}
	defer response.Body.Close()
	if response.StatusCode < 300 || response.StatusCode >= 400 {
		return nativeUpdate{}, fmt.Errorf("发布页没有跳转到某个版本（HTTP %d）", response.StatusCode)
	}
	location := strings.TrimSpace(response.Header.Get("Location"))
	if location == "" {
		return nativeUpdate{}, errors.New("发布页缺少跳转地址")
	}
	target, err := url.Parse(location)
	if err != nil {
		return nativeUpdate{}, err
	}
	const marker = "/releases/tag/"
	index := strings.LastIndex(target.Path, marker)
	if index < 0 {
		return nativeUpdate{}, errors.New("发布页没有指向具体版本")
	}
	tag, err := url.PathUnescape(strings.TrimSuffix(target.Path[index+len(marker):], "/"))
	if err != nil {
		return nativeUpdate{}, err
	}
	return nativeUpdateFromTag(tag)
}

// fetchLatestFromAtom 读 releases.atom，挑构建号最大的正式版本（自动跳过测试版）。
func (engine *nativeEngine) fetchLatestFromAtom(ctx context.Context, slug string) (nativeUpdate, error) {
	base := strings.TrimRight(nativeGitHubWebBase, "/")
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, base+"/"+slug+"/releases.atom", nil)
	if err != nil {
		return nativeUpdate{}, err
	}
	request.Header.Set("User-Agent", "buliao-update")
	response, err := engine.updateHTTPClient(nil).Do(request)
	if err != nil {
		return nativeUpdate{}, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return nativeUpdate{}, fmt.Errorf("发布订阅源请求失败（HTTP %d）", response.StatusCode)
	}
	raw, err := io.ReadAll(io.LimitReader(response.Body, 1<<20))
	if err != nil {
		return nativeUpdate{}, err
	}
	best := nativeUpdate{}
	bestBuild := -1
	for _, match := range nativeReleaseAtomIDPattern.FindAllStringSubmatch(string(raw), -1) {
		tag, err := url.PathUnescape(strings.TrimSpace(match[1]))
		if err != nil {
			continue
		}
		update, err := nativeUpdateFromTag(tag)
		if err != nil {
			continue
		}
		build, valid := nativeAppBuildNumber(update.Version)
		if !valid || build <= bestBuild {
			continue
		}
		best, bestBuild = update, build
	}
	if bestBuild < 0 {
		return nativeUpdate{}, errors.New("发布订阅源里没有正式版本")
	}
	return best, nil
}

func nativeUpdateFromTag(tag string) (nativeUpdate, error) {
	match := nativeReleaseTagPattern.FindStringSubmatch(strings.TrimSpace(tag))
	if match == nil {
		return nativeUpdate{}, fmt.Errorf("发布版本号无法识别：%s", tag)
	}
	project := strings.TrimRight(strings.TrimSpace(nativeProjectURL), "/")
	return nativeUpdate{
		Available: true,
		Version:   match[1] + "+" + match[2],
		URL:       project + "/releases/tag/" + url.PathEscape(tag),
	}, nil
}

// fetchLatestFromAPI 调 GitHub 公开 API，未认证每小时只有 60 次，仅作最后兜底。
func (engine *nativeEngine) fetchLatestFromAPI(ctx context.Context, slug string) (nativeUpdate, error) {
	base := strings.TrimRight(nativeGitHubAPIBase, "/")
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, base+"/repos/"+slug+"/releases/latest", nil)
	if err != nil {
		return nativeUpdate{}, err
	}
	request.Header.Set("Accept", "application/vnd.github+json")
	request.Header.Set("User-Agent", "buliao-update")
	response, err := engine.updateHTTPClient(nil).Do(request)
	if err != nil {
		return nativeUpdate{}, err
	}
	defer response.Body.Close()
	if response.StatusCode == http.StatusForbidden || response.StatusCode == http.StatusTooManyRequests {
		return nativeUpdate{}, fmt.Errorf("GitHub 接口请求过于频繁（HTTP %d）", response.StatusCode)
	}
	if response.StatusCode != http.StatusOK {
		return nativeUpdate{}, fmt.Errorf("GitHub 接口请求失败（HTTP %d）", response.StatusCode)
	}
	var release struct {
		TagName string `json:"tag_name"`
		HTMLURL string `json:"html_url"`
	}
	if err := json.NewDecoder(io.LimitReader(response.Body, 1<<20)).Decode(&release); err != nil {
		return nativeUpdate{}, err
	}
	return nativeUpdateFromTag(release.TagName)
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
