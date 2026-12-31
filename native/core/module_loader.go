package core

import (
	"crypto/aes"
	"crypto/cipher"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"reflect"
	"regexp"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/dop251/goja"
)

const (
	moduleMinAPIVersion    = 1
	moduleAPIVersion       = 3
	moduleRuntimeJS        = "js"
	moduleDirectory        = "modules"
	moduleManifest         = "manifest.json"
	moduleEntry            = "main.js"
	moduleEntryBytes       = 4 << 20
	moduleStatePrefix      = "module-"
	moduleLibraryKindLimit = 16
)

var moduleIDPattern = regexp.MustCompile(`^[a-z0-9][a-z0-9_-]{0,31}$`)
var errUnknownModuleCapability = errors.New("未知的模块能力")

var moduleCapabilityTypes = map[string][]reflect.Type{
	"search":          {reflect.TypeFor[Searcher](), reflect.TypeFor[WarningSearcher](), reflect.TypeFor[CategorySearcher]()},
	"account":         {reflect.TypeFor[AccountProvider]()},
	"suggestions":     {reflect.TypeFor[Suggester]()},
	"recommendations": {reflect.TypeFor[Recommender]()},
	"danmaku":         {reflect.TypeFor[DanmakuProvider]()},
	"devices":         {reflect.TypeFor[DeviceProvider]()},
	"rankings":        {reflect.TypeFor[Ranker]()},
	"seasons":         {reflect.TypeFor[SeasonProvider]()},
	"cover":           {reflect.TypeFor[CoverResolver]()},
	"coverDecrypt":    {reflect.TypeFor[CoverDecryptProvider]()},
	"metadata":        {reflect.TypeFor[MetadataEnricher]()},
	"catalogState":    {reflect.TypeFor[CatalogStateful]()},
	"mediaAuth":       {reflect.TypeFor[MediaAuthorizer]()},
	"live":            {reflect.TypeFor[LiveProvider](), reflect.TypeFor[LiveGuide]()},
	"comic":           {reflect.TypeFor[ComicProvider]()},
	"novel":           {reflect.TypeFor[NovelProvider]()},
	"library":         {reflect.TypeFor[LibraryProvider]()},
}

type ModuleRanking struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Description string `json:"description"`
}

type ModuleAuthField struct {
	Hint      string `json:"hint,omitempty"`
	ID        string `json:"id"`
	Label     string `json:"label,omitempty"`
	MaxLength int    `json:"maxLength,omitempty"`
	Required  *bool  `json:"required,omitempty"`
	Type      string `json:"type,omitempty"`
}

type ModuleAuth struct {
	Bridge      bool              `json:"bridge"`
	Fields      []ModuleAuthField `json:"fields,omitempty"`
	RegisterURL string            `json:"registerUrl,omitempty"`
	SaveMode    string            `json:"saveMode"`
	Type        string            `json:"type"`
	URL         string            `json:"url"`
}

type ModuleManifest struct {
	ID                string              `json:"id"`
	Name              string              `json:"name"`
	Version           string              `json:"version"`
	Description       string              `json:"description"`
	Category          string              `json:"category,omitempty"`
	Runtime           string              `json:"runtime"`
	API               int                 `json:"api"`
	Hosts             []string            `json:"hosts"`
	DynamicHosts      *ModuleDynamicHosts `json:"dynamicHosts,omitempty"`
	Capabilities      []string            `json:"capabilities"`
	Adult             *bool               `json:"adult"`
	AllowEmptyCatalog bool                `json:"allowEmptyCatalog"`
	Comic             bool                `json:"comic"`
	Novel             bool                `json:"novel"`
	LibraryKinds      []LibraryKind       `json:"libraryKinds"`
	Settings          ModuleSettings      `json:"settings"`
	Auth              *ModuleAuth         `json:"auth,omitempty"`
	BrowserFetch      bool                `json:"browserFetch"`

	Group              string   `json:"group"`
	GroupName          string   `json:"groupName"`
	EntryName          string   `json:"entryName"`
	SkipVIPPrompt      bool     `json:"skipVipPrompt"`
	Aliases            []string `json:"aliases"`
	HostSuffixes       []string `json:"hostSuffixes"`
	BaseURL            string   `json:"baseUrl"`
	NoHostRotation     bool     `json:"noHostRotation"`
	KeepDetailEpisodes bool     `json:"keepDetailEpisodes"`
	ContinuousFeed     bool     `json:"continuousFeed"`
	BrowserFingerprint bool     `json:"browserFingerprint"`

	Rankings         []ModuleRanking `json:"rankings"`
	SearchCategories []Category      `json:"searchCategories"`
	MediaAuthPaths   []string        `json:"mediaAuthPaths"`
}

type jsModule struct {
	origin         moduleOrigin
	manifest       ModuleManifest
	directory      string
	compileOnce    sync.Once
	program        *goja.Program
	compileErr     error
	capabilities   map[reflect.Type]bool
	active         atomic.Pointer[jsProvider]
	dynamicMu      sync.RWMutex
	dynamicEntries []dynamicHostEntry
	discovered     map[string]time.Time
}

func (module *jsModule) compiledProgram() (*goja.Program, error) {
	module.compileOnce.Do(func() {
		if module.program != nil {
			return
		}
		code, err := module.readInstalledCode()
		if err != nil {
			module.compileErr = err
			return
		}
		module.program, module.compileErr = goja.Compile(
			module.manifest.ID+"/"+moduleEntry,
			"(function(module, exports, host) {"+string(normalizeModuleCode(code))+"\n})",
			true,
		)
	})
	return module.program, module.compileErr
}

func (module *jsModule) readInstalledCode() ([]byte, error) {
	loadedModules.files.RLock()
	defer loadedModules.files.RUnlock()
	origin, err := readModuleOrigin(module.directory)
	if err != nil || origin != module.origin {
		return nil, ErrSourceUnavailable
	}
	return readNativeCacheFile(filepath.Join(module.directory, moduleEntry), moduleEntryBytes)
}

var loadedModules = struct {
	sync.Mutex
	files sync.RWMutex
	ids   map[string]bool
}{ids: map[string]bool{}}

func readModuleManifest(directory string) (*jsModule, error) {
	raw, err := os.ReadFile(filepath.Join(directory, moduleManifest))
	if err != nil {
		return nil, err
	}
	info, err := os.Stat(filepath.Join(directory, moduleEntry))
	if err != nil {
		return nil, err
	}
	if info.Size() > moduleEntryBytes {
		return nil, fmt.Errorf("%s 超过 %d MB", moduleEntry, moduleEntryBytes>>20)
	}
	manifest, capabilities, err := parseModuleManifest(raw)
	if err != nil {
		return nil, err
	}
	origin, err := readModuleOrigin(directory)
	if err != nil {
		return nil, err
	}
	manifest.Category = resolveModuleCategory(manifest.Category, readModuleCatalog(directory))
	return &jsModule{manifest: manifest, directory: directory, capabilities: capabilities, origin: origin}, nil
}

func readModule(directory string) (*jsModule, error) {
	raw, err := os.ReadFile(filepath.Join(directory, moduleManifest))
	if err != nil {
		return nil, err
	}
	info, err := os.Stat(filepath.Join(directory, moduleEntry))
	if err != nil {
		return nil, err
	}
	if info.Size() > moduleEntryBytes {
		return nil, fmt.Errorf("%s 超过 %d MB", moduleEntry, moduleEntryBytes>>20)
	}
	code, err := os.ReadFile(filepath.Join(directory, moduleEntry))
	if err != nil {
		return nil, err
	}
	module, err := parseModule(raw, code)
	if err == nil {
		module.directory = directory
		module.manifest.Category = resolveModuleCategory(module.manifest.Category, readModuleCatalog(directory))
		module.origin, err = readModuleOrigin(directory)
	}
	return module, err
}

func parseModuleManifest(raw []byte) (ModuleManifest, map[reflect.Type]bool, error) {
	var manifest ModuleManifest
	if err := json.Unmarshal(raw, &manifest); err != nil {
		return manifest, nil, fmt.Errorf("%s 无法解析：%w", moduleManifest, err)
	}
	if !moduleIDPattern.MatchString(manifest.ID) {
		return manifest, nil, errors.New("模块标识只能用小写字母、数字、下划线和连字符，最长 32 个字符")
	}
	if strings.TrimSpace(manifest.Name) == "" {
		return manifest, nil, errors.New("模块缺少名称")
	}
	if manifest.Runtime != moduleRuntimeJS {
		return manifest, nil, fmt.Errorf("不支持的模块运行时 %q", manifest.Runtime)
	}
	if manifest.API < moduleMinAPIVersion || manifest.API > moduleAPIVersion {
		return manifest, nil, fmt.Errorf("模块接口版本为 %d，当前应用支持 %d~%d", manifest.API, moduleMinAPIVersion, moduleAPIVersion)
	}
	if manifest.Adult == nil {
		return manifest, nil, errors.New("模块缺少 adult 声明")
	}
	if err := validateDynamicHosts(&manifest); err != nil {
		return manifest, nil, err
	}
	capabilities := map[reflect.Type]bool{}
	for _, name := range manifest.Capabilities {
		types, known := moduleCapabilityTypes[name]
		if !known {
			return manifest, nil, fmt.Errorf("%w %q", errUnknownModuleCapability, name)
		}
		for _, capability := range types {
			capabilities[capability] = true
		}
	}
	if capabilities[reflect.TypeFor[CoverDecryptProvider]()] && manifest.API < 2 {
		return manifest, nil, errors.New("coverDecrypt 能力需要 api 为 2")
	}
	if capabilities[reflect.TypeFor[MediaAuthorizer]()] != (len(manifest.MediaAuthPaths) > 0) {
		return manifest, nil, errors.New("媒体鉴权能力与 mediaAuthPaths 须同时声明")
	}
	for _, path := range manifest.MediaAuthPaths {
		if !strings.HasPrefix(path, "/") {
			return manifest, nil, errors.New("mediaAuthPaths 的每一项须以 / 开头")
		}
	}
	rankings := map[string]bool{}
	for _, ranking := range manifest.Rankings {
		if strings.TrimSpace(ranking.ID) == "" || strings.TrimSpace(ranking.Name) == "" || rankings[ranking.ID] {
			return manifest, nil, errors.New("榜单缺少标识、名称或标识重复")
		}
		rankings[ranking.ID] = true
	}
	if len(manifest.SearchCategories) > 0 && !capabilities[reflect.TypeFor[Searcher]()] {
		return manifest, nil, errors.New("声明 searchCategories 时须同时声明 search 能力")
	}
	searchCategories := map[string]bool{}
	for index := range manifest.SearchCategories {
		id := strings.TrimSpace(manifest.SearchCategories[index].ID)
		name := strings.TrimSpace(manifest.SearchCategories[index].Name)
		if id == "" || name == "" || len(id) > 128 || strings.ContainsAny(id, "|/\\\x00\r\n") || searchCategories[id] {
			return manifest, nil, errors.New("搜索分类缺少标识、名称或标识无效重复")
		}
		searchCategories[id] = true
		manifest.SearchCategories[index] = Category{ID: id, Name: name}
	}
	if err := validateModuleSettings(manifest.Settings.Defaults); err != nil {
		return manifest, nil, err
	}
	if err := validateModuleSettingsSchema(manifest.Settings.Schema); err != nil {
		return manifest, nil, err
	}
	if err := validateModuleAuth(&manifest); err != nil {
		return manifest, nil, err
	}
	if manifest.Comic && !capabilities[reflect.TypeFor[ComicProvider]()] {
		return manifest, nil, errors.New("声明 comic 时须同时声明 comic 能力")
	}
	if manifest.Novel && !capabilities[reflect.TypeFor[NovelProvider]()] {
		return manifest, nil, errors.New("声明 novel 时须同时声明 novel 能力")
	}
	if len(manifest.LibraryKinds) > 0 {
		if !capabilities[reflect.TypeFor[LibraryProvider]()] {
			return manifest, nil, errors.New("声明 libraryKinds 时须同时声明 library 能力")
		}
		if len(manifest.LibraryKinds) > moduleLibraryKindLimit {
			return manifest, nil, fmt.Errorf("书架分类最多 %d 个", moduleLibraryKindLimit)
		}
		kinds := map[string]bool{}
		for index := range manifest.LibraryKinds {
			kind := &manifest.LibraryKinds[index]
			kind.ID = strings.TrimSpace(kind.ID)
			kind.Name = strings.TrimSpace(kind.Name)
			kind.Style = strings.ToLower(strings.TrimSpace(kind.Style))
			if !moduleIDPattern.MatchString(kind.ID) {
				return manifest, nil, errors.New("书架分类标识只能用小写字母、数字、下划线和连字符，最长 32 个字符")
			}
			if kind.Name == "" || len(kind.Name) > 32 {
				return manifest, nil, errors.New("书架分类缺少名称或名称过长")
			}
			if kind.Style == "" {
				kind.Style = "cover"
			}
			if kind.Style != "cover" && kind.Style != "avatar" {
				return manifest, nil, fmt.Errorf("书架分类样式 %q 只支持 cover 或 avatar", kind.Style)
			}
			if kinds[kind.ID] {
				return manifest, nil, errors.New("书架分类标识重复")
			}
			kinds[kind.ID] = true
		}
	}
	manifest.Category = normalizeModuleCategory(manifest.Category)
	return manifest, capabilities, nil
}

const (
	coverDecryptMaxRules     = 4
	coverDecryptMaxXORKeyLen = 256
	coverDecryptDefaultText  = 4096
)

var coverDecryptBlockCache = struct {
	sync.RWMutex
	blocks map[string]cipher.Block
}{blocks: map[string]cipher.Block{}}

func cachedCoverAESBlock(key []byte) (cipher.Block, error) {
	id := string(key)
	coverDecryptBlockCache.RLock()
	block, ok := coverDecryptBlockCache.blocks[id]
	coverDecryptBlockCache.RUnlock()
	if ok {
		return block, nil
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	coverDecryptBlockCache.Lock()
	if len(coverDecryptBlockCache.blocks) >= 64 {
		clear(coverDecryptBlockCache.blocks)
	}
	coverDecryptBlockCache.blocks[id] = block
	coverDecryptBlockCache.Unlock()
	return block, nil
}

func prepareCoverDecrypt(decrypt *CoverDecrypt) error {
	if decrypt == nil {
		return errors.New("coverDecrypt 项无效")
	}
	if decrypt.Limit < 0 {
		return errors.New("coverDecrypt.limit 不能为负数")
	}
	switch decrypt.Type {
	case "aes-cbc":
		key, err := hex.DecodeString(decrypt.Key)
		if err != nil || (len(key) != 16 && len(key) != 24 && len(key) != 32) {
			return errors.New("coverDecrypt.key 须为 16、24 或 32 字节的十六进制字符串")
		}
		iv, err := hex.DecodeString(decrypt.IV)
		if err != nil || len(iv) != aes.BlockSize {
			return errors.New("coverDecrypt.iv 须为 16 字节的十六进制字符串")
		}
		if decrypt.Padding != "" && decrypt.Padding != "pkcs7" && decrypt.Padding != "none" {
			return fmt.Errorf("coverDecrypt.padding 只支持 pkcs7 或 none，不支持 %q", decrypt.Padding)
		}
		if decrypt.Limit != 0 {
			return errors.New("coverDecrypt 为 aes-cbc 时不支持 limit")
		}
		block, err := cachedCoverAESBlock(key)
		if err != nil {
			return err
		}
		decrypt.block = block
		decrypt.keyBytes = key
		decrypt.ivBytes = iv
		return nil
	case "aes-ecb":
		key, err := hex.DecodeString(decrypt.Key)
		if err != nil || (len(key) != 16 && len(key) != 24 && len(key) != 32) {
			return errors.New("coverDecrypt.key 须为 16、24 或 32 字节的十六进制字符串")
		}
		if decrypt.IV != "" {
			return errors.New("coverDecrypt 为 aes-ecb 时不能声明 iv")
		}
		if decrypt.Padding != "" && decrypt.Padding != "none" && decrypt.Padding != "pkcs7" {
			return fmt.Errorf("coverDecrypt.padding 只支持 none 或 pkcs7，不支持 %q", decrypt.Padding)
		}
		if decrypt.Limit != 0 {
			return errors.New("coverDecrypt 为 aes-ecb 时不支持 limit")
		}
		block, err := cachedCoverAESBlock(key)
		if err != nil {
			return err
		}
		decrypt.block = block
		decrypt.keyBytes = key
		decrypt.ivBytes = nil
		return nil
	case "xor":
		key, err := hex.DecodeString(decrypt.Key)
		if err != nil || len(key) == 0 || len(key) > coverDecryptMaxXORKeyLen {
			return fmt.Errorf("coverDecrypt.key 须为 1 到 %d 字节的十六进制字符串", coverDecryptMaxXORKeyLen)
		}
		if decrypt.IV != "" {
			return errors.New("coverDecrypt 为 xor 时不能声明 iv")
		}
		if decrypt.Padding != "" {
			return errors.New("coverDecrypt 为 xor 时不能声明 padding")
		}
		decrypt.block = nil
		decrypt.keyBytes = key
		decrypt.ivBytes = nil
		return nil
	case "text-xor":
		key, err := hex.DecodeString(decrypt.Key)
		if err != nil || len(key) != 1 {
			return errors.New("coverDecrypt 为 text-xor 时 key 须为 1 字节的十六进制字符串")
		}
		if decrypt.IV != "" {
			return errors.New("coverDecrypt 为 text-xor 时不能声明 iv")
		}
		if decrypt.Padding != "" {
			return errors.New("coverDecrypt 为 text-xor 时不能声明 padding")
		}
		decrypt.block = nil
		decrypt.keyBytes = key
		decrypt.ivBytes = nil
		return nil
	default:
		return fmt.Errorf("coverDecrypt 只支持 aes-cbc、aes-ecb、xor 或 text-xor，不支持 %q", decrypt.Type)
	}
}

func validateCoverDecryptRules(rules []CoverDecrypt) error {
	if len(rules) == 0 {
		return nil
	}
	if len(rules) > coverDecryptMaxRules {
		return fmt.Errorf("coverDecrypt 最多声明 %d 条规则", coverDecryptMaxRules)
	}
	for index := range rules {
		if err := prepareCoverDecrypt(&rules[index]); err != nil {
			return err
		}
	}
	return nil
}

func parseModule(raw, code []byte) (*jsModule, error) {
	manifest, capabilities, err := parseModuleManifest(raw)
	if err != nil {
		return nil, err
	}
	if len(code) > moduleEntryBytes {
		return nil, fmt.Errorf("%s 超过 %d MB", moduleEntry, moduleEntryBytes>>20)
	}
	program, err := goja.Compile(manifest.ID+"/"+moduleEntry, "(function(module, exports, host) {"+string(normalizeModuleCode(code))+"\n})", true)
	if err != nil {
		return nil, err
	}
	return &jsModule{manifest: manifest, program: program, capabilities: capabilities}, nil
}

func (module *jsModule) descriptor() SourceDescriptor {
	var rankings []RankingBoard
	for _, ranking := range module.manifest.Rankings {
		rankings = append(rankings, RankingBoard{ID: ranking.ID, Source: module.manifest.ID, Name: ranking.Name, Description: ranking.Description})
	}
	var matchesHost func(string) bool
	if module.manifest.DynamicHosts != nil {
		matchesHost = module.allowsDynamicHost
	}
	kind := module.contentKind()
	loginURL, loginSaveMode, registerURL := "", "", ""
	var loginFields []ModuleAuthField
	if auth := module.manifest.Auth; auth != nil {
		loginURL, loginSaveMode, registerURL = auth.URL, auth.SaveMode, auth.RegisterURL
		loginFields = append([]ModuleAuthField(nil), auth.Fields...)
	}
	return SourceDescriptor{
		Kind:              kind,
		LibraryKinds:      append([]LibraryKind(nil), module.manifest.LibraryKinds...),
		Settings:          moduleSettingsDefaultsCopy(module.manifest.Settings.Defaults),
		SettingsSchema:    module.manifest.Settings.Schema,
		LoginFields:       loginFields,
		LoginURL:          loginURL,
		LoginSaveMode:     loginSaveMode,
		RegisterURL:       registerURL,
		BrowserFetch:      module.manifest.BrowserFetch,
		Rankings:          rankings,
		SearchCategories:  append([]Category(nil), module.manifest.SearchCategories...),
		ID:                module.manifest.ID,
		Name:              module.manifest.Name,
		Description:       module.manifest.Description,
		Category:          module.manifest.Category,
		AllowEmptyCatalog: module.manifest.AllowEmptyCatalog,
		ValidCategory:     module.validCategory,

		Group:              module.manifest.Group,
		GroupName:          module.manifest.GroupName,
		EntryName:          module.manifest.EntryName,
		Adult:              *module.manifest.Adult,
		SkipVIPPrompt:      module.manifest.SkipVIPPrompt,
		Aliases:            module.manifest.Aliases,
		HostSuffixes:       module.manifest.HostSuffixes,
		StaticHosts:        module.manifest.Hosts,
		MatchesHost:        matchesHost,
		BaseURL:            module.manifest.BaseURL,
		NoHostRotation:     module.manifest.NoHostRotation,
		KeepDetailEpisodes: module.manifest.KeepDetailEpisodes,
		ContinuousFeed:     module.manifest.ContinuousFeed,
		BrowserFingerprint: module.manifest.BrowserFingerprint,
	}
}

func moduleContentKind(manifest ModuleManifest, capabilities map[reflect.Type]bool) string {
	comic := capabilities[reflect.TypeFor[ComicProvider]()]
	novel := capabilities[reflect.TypeFor[NovelProvider]()]
	if (manifest.Comic && manifest.Novel) || (comic && novel) {
		return contentKindMixed
	}
	if manifest.Comic {
		return contentKindComic
	}
	if manifest.Novel {
		return contentKindNovel
	}
	return contentKindVideo
}

func moduleManifestCapabilities(manifest ModuleManifest) map[reflect.Type]bool {
	capabilities := map[reflect.Type]bool{}
	for _, name := range manifest.Capabilities {
		for _, capability := range moduleCapabilityTypes[name] {
			capabilities[capability] = true
		}
	}
	return capabilities
}

func (module *jsModule) contentKind() string {
	return moduleContentKind(module.manifest, module.capabilities)
}

func (module *jsModule) allowsHost(host string) bool {
	return module.allowsStaticHost(host) || module.allowsDynamicHost(host)
}

func (d *Downloader) loadModules() {
	loadedModules.Lock()
	defer loadedModules.Unlock()
	for id := range loadedModules.ids {
		Unregister(id)
	}
	clear(loadedModules.ids)
	d.installBundledModulesLocked()
	entries, err := os.ReadDir(d.moduleRoot())
	if err != nil {
		if !errors.Is(err, fs.ErrNotExist) {
			d.recordModuleFailure("", err)
		}
		return
	}
	var names []string
	for _, entry := range entries {
		if entry.IsDir() && !strings.HasPrefix(entry.Name(), ".") {
			names = append(names, entry.Name())
		}
	}
	if len(names) <= 1 {
		for _, name := range names {
			d.registerModuleLocked(name)
		}
		return
	}
	type loadedModule struct {
		module *jsModule
		err    error
	}
	results := make([]loadedModule, len(names))
	root := d.moduleRoot()
	var wg sync.WaitGroup
	wg.Add(len(names))
	for index, name := range names {
		go func(index int, name string) {
			defer wg.Done()
			module, err := readModuleManifest(filepath.Join(root, name))
			results[index] = loadedModule{module: module, err: err}
		}(index, name)
	}
	wg.Wait()
	for index, name := range names {
		loaded := results[index]
		module, err := loaded.module, loaded.err
		if err == nil && module.manifest.ID != name {
			err = fmt.Errorf("模块文件夹名应与标识 %q 一致", module.manifest.ID)
		}
		if err == nil {
			err = moduleConflict(module.manifest)
		}
		if err != nil {
			d.recordModuleFailure(name, err)
			continue
		}
		d.loadModuleDynamicHosts(module)
		Register(module.descriptor(), module.provider)
		loadedModules.ids[module.manifest.ID] = true
	}
}

func (d *Downloader) moduleRoot() string { return filepath.Join(d.cfg.dataDir, moduleDirectory) }

func (d *Downloader) reloadModuleLocked(id string) {
	if _, err := os.Stat(filepath.Join(d.moduleRoot(), id)); err != nil {
		if loadedModules.ids[id] {
			Unregister(id)
			delete(loadedModules.ids, id)
		}
		return
	}
	module, err := readModule(filepath.Join(d.moduleRoot(), id))
	if err == nil && module.manifest.ID != id {
		err = fmt.Errorf("模块文件夹名应与标识 %q 一致", module.manifest.ID)
	}
	if err == nil {
		err = moduleConflict(module.manifest)
	}
	if err != nil {
		d.recordModuleFailure(id, err)
		return
	}
	d.replaceModuleLocked(module)
}

func (d *Downloader) replaceModuleLocked(module *jsModule) {
	id := module.manifest.ID
	var state json.RawMessage
	var carriedHosts []string
	var carriedDiscovered []string
	if previous, ok := d.provider(id); ok && providerStateKey(previous) == module.stateKey() {
		if stateful, ok := providerAs[CatalogStateful](previous); ok {
			state = stateful.CatalogState()
		}
		if prevJS, ok := previous.(*jsProvider); ok &&
			prevJS.module.manifest.DynamicHosts != nil &&
			module.manifest.DynamicHosts != nil &&
			prevJS.module.manifest.DynamicHosts.fingerprint() == module.manifest.DynamicHosts.fingerprint() {
			carriedHosts = prevJS.module.dynamicHostsSnapshot()
			carriedDiscovered = prevJS.module.discoveredHostsSnapshot()
		}
	} else {
		d.RememberSite(id, "")
	}
	d.loadModuleDynamicHosts(module)
	if len(carriedHosts) > 0 && len(module.dynamicHostsSnapshot()) == 0 {
		module.restoreDynamicHosts(carriedHosts)
	}
	if len(carriedDiscovered) > 0 {
		module.recordDiscoveredHosts(carriedDiscovered...)
	}
	Replace(module.descriptor(), module.provider)
	loadedModules.ids[id] = true
	if len(state) > 0 {
		if next, ok := d.provider(id); ok {
			if stateful, ok := providerAs[CatalogStateful](next); ok {
				stateful.RestoreCatalogState(state)
			}
		}
	}
}

func (d *Downloader) registerModuleLocked(name string) {
	module, err := readModuleManifest(filepath.Join(d.moduleRoot(), name))
	if err == nil && module.manifest.ID != name {
		err = fmt.Errorf("模块文件夹名应与标识 %q 一致", module.manifest.ID)
	}
	if err == nil {
		err = moduleConflict(module.manifest)
	}
	if err != nil {
		d.recordModuleFailure(name, err)
		return
	}
	d.loadModuleDynamicHosts(module)
	Register(module.descriptor(), module.provider)
	loadedModules.ids[module.manifest.ID] = true
}

func moduleConflict(manifest ModuleManifest) error {
	if !reservedModuleID(manifest.ID) {
		for _, alias := range manifest.Aliases {
			if reservedModuleID(strings.ToLower(strings.TrimSpace(alias))) {
				return errors.New("不能使用内置模块标识或别名")
			}
		}
		if len(manifest.HostSuffixes) > 0 {
			ids := []string{"hongguo"}
			entries, _ := fs.ReadDir(bundledModules, ".")
			for _, entry := range entries {
				if entry.IsDir() {
					ids = append(ids, entry.Name())
				}
			}
			for _, suffix := range manifest.HostSuffixes {
				for _, id := range ids {
					if strings.HasSuffix(id, suffix) {
						return errors.New("不能使用内置模块标识或别名")
					}
				}
			}
		}
	}
	for _, name := range append([]string{manifest.ID}, manifest.Aliases...) {
		if owner, taken := registeredStaticSource(name); taken && owner != manifest.ID {
			return fmt.Errorf("模块标识或别名 %q 与已有站源 %q 重复", name, owner)
		}
	}
	return nil
}

func (d *Downloader) recordModuleFailure(module string, err error) {
	d.recordDiagnostic(diagnosticEvent{Time: time.Now(), Level: "error", Event: "module_load", Source: module, Message: err.Error()})
}
