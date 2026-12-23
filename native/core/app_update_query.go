package core

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"runtime"
	"strings"
	"time"
)

// nativeGitHubAPIBase 供测试覆写，正式环境用 GitHub 公开 API。
var nativeGitHubAPIBase = "https://api.github.com"

// nativeGitHubWebBase 供测试覆写。网页端点不受 api.github.com 的 60 次/小时配额限制，
// 未配置更新服务器时优先走这里，避免普通用户一检查更新就撞 403。
var nativeGitHubWebBase = "https://github.com"

// releaseQueryMirrorPrefixes 是检查更新查询版本时使用的 GitHub 加速前缀。
// 实测镜像支持 releases.atom 与 api.github.com；releases 网页路径会跳回首页
// 或返回 404（expanded_assets），所以版本查询只走 atom 与 API 两条通道。
var releaseQueryMirrorPrefixes = []string{
	"https://gh-proxy.org/",
	"https://gh-proxy.com/",
	"https://edgeone.gh-proxy.org/",
	"https://ghfast.top/",
}

const (
	// releaseQueryMirrorTimeout 限制一轮镜像查询的总等待时间，超时后回退直连。
	releaseQueryMirrorTimeout = 8 * time.Second
	nativePrereleaseTag       = "app-pre-release"
)

var (
	errNativePrereleaseNotFound = errors.New("项目尚未发布开发版")
	// nativeReleaseTagPattern 匹配 CI 打出的发布标签，例如 app-v2.0.7-120。
	nativeReleaseTagPattern = regexp.MustCompile(`^app-v(\d+\.\d+\.\d+)-(\d+)$`)
	// nativeReleaseAtomIDPattern 从 releases.atom 的条目 id 里取标签名。
	nativeReleaseAtomIDPattern   = regexp.MustCompile(`<id>tag:github\.com,2008:Repository/\d+/([^<]+)</id>`)
	nativePrereleaseAssetPattern = regexp.MustCompile(`^buliao-(\d+\.\d+\.\d+\+\d+(?:-pre\.\d{8}\.[0-9a-f]{7,40}))-(.+)$`)
	nativeHrefPattern            = regexp.MustCompile(`href="([^"]+)"`)
)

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
// 顺序：镜像（atom 与 API 并发竞速）→ 直连网页 302 → 直连 releases.atom → 直连 GitHub API。
func (engine *nativeEngine) fetchGitHubLatest(ctx context.Context) (nativeUpdate, error) {
	slug := nativeProjectSlug()
	if slug == "" {
		return nativeUpdate{}, errors.New("这个安装包没有配置更新服务器，无法检查更新")
	}
	failures := make([]string, 0, 4)
	if len(releaseQueryMirrorPrefixes) > 0 {
		if latest, err := engine.fetchLatestViaMirrors(ctx, slug); err == nil {
			return latest, nil
		} else {
			failures = append(failures, err.Error())
		}
	}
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

// fetchLatestViaMirrors 通过镜像并发查询 releases.atom 与 GitHub API，取最先成功的结果。
func (engine *nativeEngine) fetchLatestViaMirrors(ctx context.Context, slug string) (nativeUpdate, error) {
	prefixes := releaseQueryMirrorPrefixes
	if len(prefixes) == 0 {
		return nativeUpdate{}, errors.New("未配置查询镜像")
	}
	web := strings.TrimRight(nativeGitHubWebBase, "/")
	api := strings.TrimRight(nativeGitHubAPIBase, "/")
	raceCtx, cancel := context.WithTimeout(ctx, releaseQueryMirrorTimeout)
	defer cancel()

	type outcome struct {
		update nativeUpdate
		err    error
	}
	count := len(prefixes) * 2
	results := make(chan outcome, count)
	for _, prefix := range prefixes {
		base := strings.TrimRight(prefix, "/") + "/"
		atomURL := base + web + "/" + slug + "/releases.atom"
		apiURL := base + api + "/repos/" + slug + "/releases/latest"
		go func(address string) {
			update, err := engine.fetchLatestFromAtomAddress(raceCtx, address)
			results <- outcome{update: update, err: err}
		}(atomURL)
		go func(address string) {
			update, err := engine.fetchLatestFromAPIAddress(raceCtx, address)
			results <- outcome{update: update, err: err}
		}(apiURL)
	}

	failures := make([]string, 0, count)
	for range count {
		select {
		case out := <-results:
			if out.err == nil {
				cancel()
				return out.update, nil
			}
			failures = append(failures, out.err.Error())
		case <-raceCtx.Done():
			return nativeUpdate{}, errors.New("镜像查询访问超时")
		case <-ctx.Done():
			return nativeUpdate{}, ctx.Err()
		}
	}
	return nativeUpdate{}, errors.New("镜像检查更新失败：" + strings.Join(failures, "；"))
}

// fetchGitHubPrerelease 读取滚动开发版发布 app-pre-release 的安装包列表。
// 顺序：镜像 API → 直连资产页 → 直连 GitHub API。
func (engine *nativeEngine) fetchGitHubPrerelease(ctx context.Context) (nativeUpdate, error) {
	slug := nativeProjectSlug()
	if slug == "" {
		return nativeUpdate{}, errors.New("这个安装包没有配置 GitHub 项目地址，无法检查开发版")
	}
	failures := make([]string, 0, 3)
	notFound := true
	if len(releaseQueryMirrorPrefixes) > 0 {
		if latest, err := engine.fetchPrereleaseViaMirrors(ctx, slug); err == nil {
			return latest, nil
		} else {
			notFound = notFound && errors.Is(err, errNativePrereleaseNotFound)
			failures = append(failures, err.Error())
		}
	}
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

// fetchPrereleaseViaMirrors 通过镜像 API 并发读取滚动开发版发布。
func (engine *nativeEngine) fetchPrereleaseViaMirrors(ctx context.Context, slug string) (nativeUpdate, error) {
	prefixes := releaseQueryMirrorPrefixes
	if len(prefixes) == 0 {
		return nativeUpdate{}, errors.New("未配置查询镜像")
	}
	api := strings.TrimRight(nativeGitHubAPIBase, "/")
	raceCtx, cancel := context.WithTimeout(ctx, releaseQueryMirrorTimeout)
	defer cancel()

	type outcome struct {
		update nativeUpdate
		err    error
	}
	results := make(chan outcome, len(prefixes))
	for _, prefix := range prefixes {
		base := strings.TrimRight(prefix, "/") + "/"
		address := base + api + "/repos/" + slug + "/releases/tags/" + nativePrereleaseTag
		go func(address string) {
			update, err := engine.fetchPrereleaseFromAPIAddress(raceCtx, address)
			results <- outcome{update: update, err: err}
		}(address)
	}

	notFound := true
	failures := make([]string, 0, len(prefixes))
	for range prefixes {
		select {
		case out := <-results:
			if out.err == nil {
				cancel()
				return out.update, nil
			}
			notFound = notFound && errors.Is(out.err, errNativePrereleaseNotFound)
			failures = append(failures, out.err.Error())
		case <-raceCtx.Done():
			return nativeUpdate{}, errors.New("镜像查询访问超时")
		case <-ctx.Done():
			return nativeUpdate{}, ctx.Err()
		}
	}
	joined := "镜像检查开发版失败：" + strings.Join(failures, "；")
	if notFound {
		return nativeUpdate{}, fmt.Errorf("%w（%s）", errNativePrereleaseNotFound, joined)
	}
	return nativeUpdate{}, errors.New(joined)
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
	return engine.fetchPrereleaseFromAPIAddress(ctx, base+"/repos/"+slug+"/releases/tags/"+nativePrereleaseTag)
}

func (engine *nativeEngine) fetchPrereleaseFromAPIAddress(ctx context.Context, address string) (nativeUpdate, error) {
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, address, nil)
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
	return engine.fetchLatestFromAtomAddress(ctx, base+"/"+slug+"/releases.atom")
}

func (engine *nativeEngine) fetchLatestFromAtomAddress(ctx context.Context, address string) (nativeUpdate, error) {
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, address, nil)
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
	return parseLatestFromAtom(raw)
}

// parseLatestFromAtom 从 releases.atom 里挑构建号最大的正式版本，跳过测试版。
func parseLatestFromAtom(raw []byte) (nativeUpdate, error) {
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
	return engine.fetchLatestFromAPIAddress(ctx, base+"/repos/"+slug+"/releases/latest")
}

func (engine *nativeEngine) fetchLatestFromAPIAddress(ctx context.Context, address string) (nativeUpdate, error) {
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, address, nil)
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
