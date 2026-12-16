package core

import (
	"archive/zip"
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"regexp"
	"strings"
	"time"
)

const (
	modulePackageBytes  = 8 << 20
	modulePackBytes     = 32 << 20
	moduleManifestBytes = 64 << 10
	modulePackageFolder = "module-packages"
	modulePackageTTL    = time.Hour
)

var modulePackageToken = regexp.MustCompile(`^[0-9a-f]{32}$`)

type nativeModuleDynamicHosts struct {
	Mode              string   `json:"mode"`
	Sources           []string `json:"sources,omitempty"`
	Max               int      `json:"max"`
	HTTPSOnly         bool     `json:"httpsOnly"`
	IncludeSubdomains bool     `json:"includeSubdomains,omitempty"`
	Active            []string `json:"active,omitempty"`
}

type nativeModuleInfo struct {
	ID           string                    `json:"id"`
	Name         string                    `json:"name"`
	Version      string                    `json:"version"`
	Description  string                    `json:"description"`
	Category     string                    `json:"category,omitempty"`
	Kind         string                    `json:"kind,omitempty"`
	API          int                       `json:"api,omitempty"`
	Hosts        []string                  `json:"hosts"`
	DynamicHosts *nativeModuleDynamicHosts `json:"dynamicHosts,omitempty"`
	Capabilities []string                  `json:"capabilities"`
	Adult        bool                      `json:"adult"`
	Installed    bool                      `json:"installed"`
	Previous     string                    `json:"previous,omitempty"`
	Token        string                    `json:"token,omitempty"`
	Error        string                    `json:"error,omitempty"`
}

func moduleInfo(manifest ModuleManifest) nativeModuleInfo {
	var dynamic *nativeModuleDynamicHosts
	if cfg := manifest.DynamicHosts; cfg != nil {
		dynamic = &nativeModuleDynamicHosts{
			Mode:              cfg.Mode,
			Sources:           cfg.Sources,
			Max:               cfg.effectiveMax(),
			HTTPSOnly:         cfg.httpsOnly(),
			IncludeSubdomains: cfg.IncludeSubdomains,
		}
	}
	return nativeModuleInfo{
		ID:           manifest.ID,
		Name:         manifest.Name,
		Version:      manifest.Version,
		Description:  manifest.Description,
		Category:     normalizeModuleCategory(manifest.Category),
		Kind:         moduleContentKind(manifest, moduleManifestCapabilities(manifest)),
		API:          manifest.API,
		Hosts:        manifest.Hosts,
		DynamicHosts: dynamic,
		Capabilities: manifest.Capabilities,
		Adult:        *manifest.Adult,
	}
}

func (engine *nativeEngine) activeModuleDynamicHosts(module *jsModule) []string {
	if module == nil || module.manifest.DynamicHosts == nil {
		return nil
	}
	if p, ok := engine.downloader.provider(module.manifest.ID); ok {
		if active, ok := p.(*jsProvider); ok {
			return active.module.dynamicHostsSnapshot()
		}
	}
	return engine.downloader.readStoredDynamicHosts(module)
}

func (engine *nativeEngine) modules() ([]nativeModuleInfo, error) {
	entries, err := os.ReadDir(engine.downloader.moduleRoot())
	if errors.Is(err, os.ErrNotExist) {
		return []nativeModuleInfo{}, nil
	}
	if err != nil {
		return nil, err
	}
	items := []nativeModuleInfo{}
	for _, entry := range entries {
		if !entry.IsDir() || strings.HasPrefix(entry.Name(), ".") {
			continue
		}
		module, err := readModuleManifest(filepath.Join(engine.downloader.moduleRoot(), entry.Name()))
		if err != nil {
			items = append(items, nativeModuleInfo{ID: entry.Name(), Name: entry.Name(), Error: err.Error()})
			continue
		}
		info := moduleInfo(module.manifest)
		info.Kind = module.contentKind()
		if info.DynamicHosts != nil {
			info.DynamicHosts.Active = engine.activeModuleDynamicHosts(module)
		}
		if !registeredProviderSource(module.manifest.ID) {
			info.Error = "模块未能加载，详见诊断日志"
		}
		items = append(items, info)
	}
	return items, nil
}

type nativeModulePackEntry struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	Version   string `json:"version"`
	Adult     bool   `json:"adult"`
	Installed bool   `json:"installed"`
	Previous  string `json:"previous,omitempty"`
	Error     string `json:"error,omitempty"`
}

type nativeModulePackFailure struct {
	ID    string `json:"id"`
	Name  string `json:"name"`
	Error string `json:"error"`
}

func (engine *nativeEngine) prepareModule(ctx context.Context, file, address, indexed string, bundled bool, category ...string) (nativeModuleInfo, error) {
	raw, err := engine.modulePackageSource(ctx, file, address, indexed, bundled)
	if err != nil {
		return nativeModuleInfo{}, err
	}
	return engine.stageModulePackage(raw, indexed, firstModuleCategory(category))
}

func (engine *nativeEngine) prepareModuleRequest(ctx context.Context, file, address, indexed string, bundled bool, category ...string) (any, error) {
	raw, err := engine.modulePackageSource(ctx, file, address, indexed, bundled)
	if err != nil {
		return nil, err
	}
	if files, units, err := modulePackageUnits(raw); err != nil {
		return nil, err
	} else if len(units) > 1 {
		return engine.prepareModulePack(raw, files, units)
	}
	return engine.stageModulePackage(raw, indexed, firstModuleCategory(category))
}

func firstModuleCategory(category []string) string {
	if len(category) == 0 {
		return ""
	}
	return category[0]
}

func (engine *nativeEngine) modulePackageSource(ctx context.Context, file, address, indexed string, bundled bool) ([]byte, error) {
	switch {
	case indexed != "":
		return engine.indexedModulePackage(ctx, indexed, bundled)
	case address != "":
		return engine.downloadModulePackage(ctx, address)
	default:
		return readModulePackage(file)
	}
}

func (engine *nativeEngine) stageModulePackage(raw []byte, indexed string, requestedCategory string) (nativeModuleInfo, error) {
	if len(raw) > modulePackageBytes {
		return nativeModuleInfo{}, fmt.Errorf("安装包超过 %d MB", modulePackageBytes>>20)
	}
	module, err := unpackModule(raw)
	if err != nil {
		return nativeModuleInfo{}, err
	}
	if indexed != "" && module.manifest.ID != indexed {
		return nativeModuleInfo{}, fmt.Errorf("索引里的 %s 实际是模块 %s", indexed, module.manifest.ID)
	}
	if err := moduleConflict(module.manifest); err != nil {
		return nativeModuleInfo{}, err
	}
	catalog := moduleCatalogForManifest(module.manifest)
	if indexed != "" {
		if category := normalizeModuleCategory(requestedCategory); category != "" {
			catalog.Category = category
		}
	}
	catalog.Kind = module.contentKind()
	token, err := engine.stagePackageFile(raw)
	if err != nil {
		return nativeModuleInfo{}, err
	}
	if err := writeModulePackageCatalog(engine.cacheDirectory, token, catalog); err != nil {
		_ = os.Remove(filepath.Join(engine.cacheDirectory, modulePackageFolder, token+".zip"))
		return nativeModuleInfo{}, err
	}
	info := moduleInfo(module.manifest)
	info.Category, info.Kind = catalog.Category, catalog.Kind
	info.Token = token
	if installed, err := readModuleManifest(filepath.Join(engine.downloader.moduleRoot(), module.manifest.ID)); err == nil {
		info.Installed, info.Previous = true, installed.manifest.Version
	}
	return info, nil
}

func (engine *nativeEngine) prepareModulePack(raw []byte, files map[string]*zip.File, units []modulePackageUnit) (map[string]any, error) {
	root := engine.downloader.moduleRoot()
	seen := map[string]bool{}
	entries := make([]nativeModulePackEntry, 0, len(units))
	for _, unit := range units {
		label := unit.label()
		entry := nativeModulePackEntry{ID: label, Name: label}
		manifest, code, err := readModuleUnit(files, unit)
		if err == nil {
			var module *jsModule
			module, err = parseModule(manifest, code)
			if err == nil {
				entry.ID, entry.Name = module.manifest.ID, module.manifest.Name
				entry.Version, entry.Adult = module.manifest.Version, *module.manifest.Adult
				if seen[entry.ID] {
					err = errors.New("安装包里重复的模块")
				}
				seen[entry.ID] = true
				if installed, installErr := readModuleManifest(filepath.Join(root, entry.ID)); installErr == nil {
					entry.Installed, entry.Previous = true, installed.manifest.Version
				}
			}
		}
		if err != nil {
			entry.Error = err.Error()
		}
		entries = append(entries, entry)
	}
	token, err := engine.stagePackageFile(raw)
	if err != nil {
		return nil, err
	}
	return map[string]any{"pack": true, "token": token, "modules": entries}, nil
}

func (engine *nativeEngine) stagePackageFile(raw []byte) (string, error) {
	folder := filepath.Join(engine.cacheDirectory, modulePackageFolder)
	if err := os.MkdirAll(folder, 0o700); err != nil {
		return "", err
	}
	if entries, err := os.ReadDir(folder); err == nil {
		cutoff := time.Now().Add(-modulePackageTTL)
		for _, entry := range entries {
			if info, err := entry.Info(); err == nil && info.ModTime().Before(cutoff) {
				_ = os.Remove(filepath.Join(folder, entry.Name()))
			}
		}
	}
	token := make([]byte, 16)
	_, _ = rand.Read(token)
	value := hex.EncodeToString(token)
	if err := os.WriteFile(filepath.Join(folder, value+".zip"), raw, 0o600); err != nil {
		return "", err
	}
	return value, nil
}

func (engine *nativeEngine) installModule(token string) (map[string]any, error) {
	if !modulePackageToken.MatchString(token) {
		return nil, errors.New("安装包已失效，请重新选择")
	}
	staged := filepath.Join(engine.cacheDirectory, modulePackageFolder, token+".zip")
	raw, err := os.ReadFile(staged)
	if err != nil {
		return nil, errors.New("安装包已失效，请重新选择")
	}
	manifest, code, err := modulePackageFiles(raw)
	if err != nil {
		return nil, err
	}
	module, err := parseModule(manifest, code)
	if err != nil {
		return nil, err
	}
	d := engine.downloader
	loadedModules.Lock()
	defer loadedModules.Unlock()
	if err := moduleConflict(module.manifest); err != nil {
		return nil, err
	}
	id := module.manifest.ID
	catalog := readModulePackageCatalog(engine.cacheDirectory, token)
	catalog.Category = resolveModuleCategory(module.manifest.Category, catalog)
	catalog.Kind = module.contentKind()
	if err := d.writeModuleCatalogLocked(id, manifest, code, catalog); err != nil {
		return nil, err
	}
	if err := d.markBundledRemoved(id, false); err != nil {
		return nil, err
	}
	_ = os.Remove(staged)
	_ = os.Remove(modulePackageCatalogPath(engine.cacheDirectory, token))
	module.manifest.Category = catalog.Category
	d.replaceModuleLocked(module)
	if !registeredProviderSource(id) {
		return nil, errors.New("模块已写入但未能加载，详见诊断日志")
	}
	return map[string]any{"source": id, "category": catalog.Category, "kind": catalog.Kind, "sources": engine.sourceList()}, nil
}

func (engine *nativeEngine) installModulePack(token string) (map[string]any, error) {
	if !modulePackageToken.MatchString(token) {
		return nil, errors.New("安装包已失效，请重新选择")
	}
	staged := filepath.Join(engine.cacheDirectory, modulePackageFolder, token+".zip")
	raw, err := os.ReadFile(staged)
	if err != nil {
		return nil, errors.New("安装包已失效，请重新选择")
	}
	files, units, err := modulePackageUnits(raw)
	if err != nil {
		return nil, err
	}
	d := engine.downloader
	installed := []string{}
	failures := []nativeModulePackFailure{}
	for _, unit := range units {
		label := unit.label()
		manifest, code, err := readModuleUnit(files, unit)
		if err != nil {
			failures = append(failures, nativeModulePackFailure{ID: label, Name: label, Error: err.Error()})
			continue
		}
		module, err := parseModule(manifest, code)
		if err != nil {
			failures = append(failures, nativeModulePackFailure{ID: label, Name: label, Error: err.Error()})
			continue
		}
		id := module.manifest.ID
		catalog := moduleCatalogForManifest(module.manifest)
		loadedModules.Lock()
		if err = moduleConflict(module.manifest); err == nil {
			err = d.writeModuleCatalogLocked(id, manifest, code, catalog)
		}
		if err == nil {
			err = d.markBundledRemoved(id, false)
		}
		if err == nil {
			module.manifest.Category = catalog.Category
			d.replaceModuleLocked(module)
		}
		loadedModules.Unlock()
		if err == nil && !registeredProviderSource(id) {
			err = errors.New("模块已写入但未能加载，详见诊断日志")
		}
		if err != nil {
			failures = append(failures, nativeModulePackFailure{ID: id, Name: module.manifest.Name, Error: err.Error()})
			continue
		}
		installed = append(installed, id)
	}
	_ = os.Remove(staged)
	_ = os.Remove(modulePackageCatalogPath(engine.cacheDirectory, token))
	return map[string]any{"installed": installed, "failures": failures, "sources": engine.sourceList()}, nil
}

func (engine *nativeEngine) uninstallModule(name string) (map[string]any, error) {
	if name == "" || !filepath.IsLocal(name) || filepath.Base(name) != name || strings.HasPrefix(name, ".") {
		return nil, errors.New("模块标识无效")
	}
	d := engine.downloader
	loadedModules.Lock()
	defer loadedModules.Unlock()
	if err := os.RemoveAll(filepath.Join(d.moduleRoot(), name)); err != nil {
		return nil, err
	}
	d.removeModuleDynamicHosts(name)
	if err := d.markBundledRemoved(name, true); err != nil {
		return nil, err
	}
	d.reloadModuleLocked(name)
	return map[string]any{"sources": engine.sourceList()}, nil
}

func (d *Downloader) writeModuleLocked(id string, manifest, code []byte) error {
	return d.writeModuleCatalogLocked(id, manifest, code, moduleCatalogForManifestBytes(manifest))
}

func (d *Downloader) writeModuleCatalogLocked(id string, manifest, code []byte, catalog moduleCatalog) error {
	root := d.moduleRoot()
	temporary := filepath.Join(root, "."+id+".installing")
	if err := os.RemoveAll(temporary); err != nil {
		return err
	}
	if err := os.MkdirAll(temporary, 0o700); err != nil {
		return err
	}
	defer os.RemoveAll(temporary)
	if err := os.WriteFile(filepath.Join(temporary, moduleManifest), manifest, 0o600); err != nil {
		return err
	}
	if err := os.WriteFile(filepath.Join(temporary, moduleEntry), code, 0o600); err != nil {
		return err
	}
	if err := writeModuleCatalog(temporary, catalog); err != nil {
		return err
	}
	target := filepath.Join(root, id)
	if err := os.RemoveAll(target); err != nil {
		return err
	}
	return os.Rename(temporary, target)
}

func (engine *nativeEngine) downloadModulePackage(ctx context.Context, address string) ([]byte, error) {
	parsed, err := url.Parse(strings.TrimSpace(address))
	if err != nil || (parsed.Scheme != "https" && parsed.Scheme != "http") || parsed.Host == "" {
		return nil, errors.New("请填写以 http:// 或 https:// 开头的安装包地址")
	}
	raw, err := engine.fetchLimited(ctx, parsed.String(), modulePackBytes)
	if err != nil {
		return nil, fmt.Errorf("下载安装包失败：%w", err)
	}
	return raw, nil
}

func (engine *nativeEngine) fetchLimited(ctx context.Context, address string, limit int) ([]byte, error) {
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, address, nil)
	if err != nil {
		return nil, err
	}
	response, err := engine.downloader.client.Do(request)
	if err != nil {
		return nil, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("HTTP %d", response.StatusCode)
	}
	return readLimitedBody(response.Body, limit)
}

func readLimitedBody(reader io.Reader, limit int) ([]byte, error) {
	raw, err := io.ReadAll(io.LimitReader(reader, int64(limit)+1))
	if err != nil {
		return nil, err
	}
	if len(raw) > limit {
		if limit >= 1<<20 {
			return nil, fmt.Errorf("文件超过 %d MB", limit>>20)
		}
		return nil, fmt.Errorf("文件超过 %d KB", limit>>10)
	}
	return raw, nil
}

func readModulePackage(file string) ([]byte, error) {
	handle, err := os.Open(file)
	if err != nil {
		return nil, errors.New("无法读取所选文件")
	}
	defer handle.Close()
	raw, err := io.ReadAll(io.LimitReader(handle, modulePackBytes+1))
	if err != nil {
		return nil, errors.New("无法读取所选文件")
	}
	if len(raw) > modulePackBytes {
		return nil, fmt.Errorf("安装包超过 %d MB", modulePackBytes>>20)
	}
	return raw, nil
}

func unpackModule(raw []byte) (*jsModule, error) {
	manifest, code, err := modulePackageFiles(raw)
	if err != nil {
		return nil, err
	}
	return parseModule(manifest, code)
}

func modulePackageFiles(raw []byte) (manifest, code []byte, err error) {
	files, units, err := modulePackageUnits(raw)
	if err != nil {
		return nil, nil, err
	}
	if len(units) != 1 {
		return nil, nil, fmt.Errorf("安装包根目录或唯一的文件夹里应有 %s 和 %s", moduleManifest, moduleEntry)
	}
	return readModuleUnit(files, units[0])
}

func readModuleUnit(files map[string]*zip.File, unit modulePackageUnit) (manifest, code []byte, err error) {
	if unit.nested != "" {
		raw, err := readPackageFile(files[unit.nested], modulePackageBytes)
		if err != nil {
			return nil, nil, err
		}
		return modulePackageFiles(raw)
	}
	if manifest, err = readPackageFile(files[unit.dir+moduleManifest], moduleManifestBytes); err != nil {
		return nil, nil, err
	}
	if code, err = readPackageFile(files[unit.dir+moduleEntry], moduleEntryBytes); err != nil {
		return nil, nil, err
	}
	return manifest, normalizeModuleCode(code), nil
}

type modulePackageUnit struct {
	dir    string
	nested string
}

func (unit modulePackageUnit) label() string {
	if unit.nested != "" {
		return strings.TrimSuffix(path.Base(unit.nested), path.Ext(unit.nested))
	}
	return strings.TrimSuffix(unit.dir, "/")
}

func modulePackageUnits(raw []byte) (map[string]*zip.File, []modulePackageUnit, error) {
	archive, err := zip.NewReader(bytes.NewReader(raw), int64(len(raw)))
	if err != nil {
		return nil, nil, errors.New("安装包不是有效的 zip 文件")
	}
	files := map[string]*zip.File{}
	var shallow, nested []string
	for _, file := range archive.File {
		name := strings.TrimPrefix(strings.ReplaceAll(file.Name, `\`, "/"), "./")
		if name == "" || file.FileInfo().IsDir() {
			continue
		}
		files[name] = file
		if strings.HasSuffix(strings.ToLower(name), ".zip") {
			nested = append(nested, name)
			continue
		}
		if path.Base(name) != moduleManifest {
			continue
		}
		folder, _ := path.Split(name)
		if strings.Count(folder, "/") > 1 {
			continue
		}
		shallow = append(shallow, folder)
	}
	var dirs []string
	if len(shallow) > 0 {
		dirs = shallow
	}
	units := make([]modulePackageUnit, 0, len(dirs)+len(nested))
	for _, dir := range dirs {
		units = append(units, modulePackageUnit{dir: dir})
	}
	if len(units) == 0 {
		for _, name := range nested {
			units = append(units, modulePackageUnit{nested: name})
		}
	}
	if len(units) == 0 {
		return nil, nil, fmt.Errorf("安装包里缺少 %s 和 %s", moduleManifest, moduleEntry)
	}
	return files, units, nil
}

func readPackageFile(file *zip.File, limit int) ([]byte, error) {
	if file == nil {
		return nil, fmt.Errorf("安装包里缺少 %s", moduleEntry)
	}
	if file.UncompressedSize64 > uint64(limit) {
		return nil, fmt.Errorf("%s 超过 %d KB", path.Base(file.Name), limit>>10)
	}
	reader, err := file.Open()
	if err != nil {
		return nil, fmt.Errorf("无法解压 %s", path.Base(file.Name))
	}
	defer reader.Close()
	data, err := io.ReadAll(io.LimitReader(reader, int64(limit)+1))
	if err != nil {
		return nil, fmt.Errorf("无法解压 %s", path.Base(file.Name))
	}
	if len(data) > limit {
		return nil, fmt.Errorf("%s 超过 %d KB", path.Base(file.Name), limit>>10)
	}
	return data, nil
}
