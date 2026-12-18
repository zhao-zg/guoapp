package core

type nativeSourceInfo struct {
	ID               string            `json:"id"`
	Name             string            `json:"name"`
	Description      string            `json:"description"`
	Kind             string            `json:"kind"`
	Category         string            `json:"category,omitempty"`
	Group            string            `json:"group"`
	GroupName        string            `json:"groupName"`
	EntryName        string            `json:"entryName"`
	Available        bool              `json:"available"`
	Search           bool              `json:"search"`
	SearchCategories []Category        `json:"searchCategories,omitempty"`
	Suggestions      bool              `json:"suggestions"`
	Recommendations  bool              `json:"recommendations"`
	Danmaku          bool              `json:"danmaku"`
	Devices          bool              `json:"devices"`
	Account          bool              `json:"account"`
	Metadata         bool              `json:"metadata"`
	Seasons          bool              `json:"seasons"`
	Live             bool              `json:"live"`
	Comic            bool              `json:"comic"`
	Novel            bool              `json:"novel"`
	LibraryKinds     []LibraryKind     `json:"libraryKinds,omitempty"`
	Settings         map[string]any    `json:"settings,omitempty"`
	SettingSchema    []ModuleSetting   `json:"settingSchema,omitempty"`
	LoginFields      []ModuleAuthField `json:"loginFields,omitempty"`
	LoginURL         string            `json:"loginUrl,omitempty"`
	LoginSaveMode    string            `json:"loginSaveMode,omitempty"`
	RegisterURL      string            `json:"registerUrl,omitempty"`
	BrowserFetch     bool              `json:"browserFetch"`
	Adult            bool              `json:"adult"`
	Bundled          bool              `json:"bundled"`
	VIPPrompt        bool              `json:"vipPrompt"`
}

func (engine *nativeEngine) sourceList() []nativeSourceInfo {
	registered := registeredDescriptors()
	list := make([]nativeSourceInfo, 0, len(registered))
	for _, descriptor := range registered {
		id := descriptor.ID
		p, ok := engine.downloader.provider(id)
		if !ok {
			continue
		}
		info := nativeSourceInfo{
			ID: id, Name: descriptor.Name, Description: descriptor.Description, Kind: descriptorContentKind(descriptor), Category: descriptor.Category,
			Group: descriptor.Group, GroupName: descriptor.GroupName, EntryName: descriptor.EntryName,
			Available: nativeSourceAvailable(id), VIPPrompt: !descriptor.SkipVIPPrompt, Adult: descriptor.Adult,
			Bundled: isBundledModule(id),
		}
		_, search := providerAs[Searcher](p)
		_, warningSearch := providerAs[WarningSearcher](p)
		_, categorySearch := providerAs[CategorySearcher](p)
		info.Search = search || warningSearch || categorySearch
		if info.Search && len(descriptor.SearchCategories) > 0 {
			info.SearchCategories = append([]Category(nil), descriptor.SearchCategories...)
		}
		_, info.Suggestions = providerAs[Suggester](p)
		_, info.Recommendations = providerAs[Recommender](p)
		_, info.Danmaku = providerAs[DanmakuProvider](p)
		_, info.Devices = providerAs[DeviceProvider](p)
		_, info.Account = providerAs[AccountProvider](p)
		_, info.Metadata = providerAs[MetadataEnricher](p)
		_, info.Seasons = providerAs[SeasonProvider](p)
		_, info.Live = providerAs[LiveProvider](p)
		_, info.Comic = providerAs[ComicProvider](p)
		_, info.Novel = providerAs[NovelProvider](p)
		if library, ok := providerAs[LibraryProvider](p); ok {
			info.LibraryKinds = library.LibraryKinds()
		}
		if len(descriptor.Settings) > 0 {
			info.Settings = moduleSettingsValues(descriptor.Settings, id)
		}
		info.SettingSchema = append([]ModuleSetting(nil), descriptor.SettingsSchema...)
		info.LoginFields = append([]ModuleAuthField(nil), descriptor.LoginFields...)
		info.LoginURL = descriptor.LoginURL
		info.LoginSaveMode = descriptor.LoginSaveMode
		info.RegisterURL = descriptor.RegisterURL
		info.BrowserFetch = descriptor.BrowserFetch
		list = append(list, info)
	}
	return list
}
