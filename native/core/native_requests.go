package core

import (
	"encoding/json"
)

type emptyRequest struct{}

type initializeRequest struct {
	Directory string `json:"directory"`
	Cache     string `json:"cache"`
	Downloads string `json:"downloads"`
}

type systemProxyRequest struct {
	SystemProxy nativeSystemProxy `json:"systemProxy"`
}

type bridgeDiagnosticRequest struct {
	Drama       LibraryDrama      `json:"drama"`
	Chapter     Chapter           `json:"chapter"`
	Source      string            `json:"source"`
	Message     string            `json:"message"`
	Diagnostics []diagnosticEvent `json:"diagnostics"`
}
type resetNetworkRequest struct {
	Reason string `json:"reason"`
}

type sourceRequest struct {
	Source string `json:"source"`
}

type moduleSettingsRequest struct {
	Source string `json:"source"`
}

type saveModuleSettingsRequest struct {
	Source string         `json:"source"`
	Values map[string]any `json:"values"`
}

type saveResourceSettingsRequest struct {
	Settings nativeResourceSettings `json:"settings"`
}

func (request *saveResourceSettingsRequest) UnmarshalJSON(data []byte) error {
	type plain saveResourceSettingsRequest
	value := plain{Settings: defaultResourceSettings()}
	if err := json.Unmarshal(data, &value); err != nil {
		return err
	}
	*request = saveResourceSettingsRequest(value)
	return nil
}

type controlDownloadBatchRequest struct {
	JobIDs  []string `json:"jobIds"`
	Command string   `json:"command"`
}

type resolveRequest struct {
	Drama        LibraryDrama `json:"drama"`
	Chapter      Chapter      `json:"chapter"`
	Index        int          `json:"index"`
	Quality      int          `json:"quality"`
	Force        bool         `json:"force"`
	QueueManaged bool         `json:"queueManaged"`
}

type danmakuRequest struct {
	PlaybackSession string `json:"playbackSession"`
	StartMS         int64  `json:"startMs"`
	DurationMS      int64  `json:"durationMs"`
}

type recommendationsRequest struct {
	Source   string `json:"source"`
	Category string `json:"category"`
	Command  string `json:"command"`
	Force    bool   `json:"force"`
}

type cachedRecommendationsRequest struct {
	Source   string `json:"source"`
	Category string `json:"category"`
}

type switchModuleRepositoryRequest struct {
	URL string `json:"url"`
}

type webVerifyRegisterRequest struct {
	Source    string `json:"source"`
	Host      string `json:"host"`
	URL       string `json:"url"`
	Cookie    string `json:"cookie"`
	UserAgent string `json:"userAgent"`
}

type moduleIndexRequest struct {
	IndexURL string `json:"indexUrl"`
}

type prepareModuleRequest struct {
	IndexURL string `json:"indexUrl"`
	Revision string `json:"revision"`
	File     string `json:"file"`
	URL      string `json:"url"`
	Source   string `json:"source"`
	Bundled  bool   `json:"bundled"`
	Category string `json:"category"`
}

type tokenRequest struct {
	AllowSourceChange bool   `json:"allowSourceChange"`
	Token             string `json:"token"`
}

type sourceDevicesRequest struct {
	Source  string `json:"source"`
	Command string `json:"command"`
}

type sourceAccountRequest struct {
	Source  string          `json:"source"`
	Command string          `json:"command"`
	Account json.RawMessage `json:"account"`
}

type rankingRequest struct {
	Board string `json:"board"`
	Page  int    `json:"page"`
	Force bool   `json:"force"`
}

type suggestionsRequest struct {
	Source string `json:"source"`
	Query  string `json:"query"`
}

type liveChannelsRequest struct {
	Source   string `json:"source"`
	Category string `json:"category"`
}

type liveNowRequest struct {
	Source     string   `json:"source"`
	ChannelIDs []string `json:"channelIds"`
}

type liveProgramsRequest struct {
	Source     string   `json:"source"`
	ChannelIDs []string `json:"channelIds"`
	From       int64    `json:"from"`
	To         int64    `json:"to"`
}

type moveDownloadsRequest struct {
	Directory string `json:"directory"`
}

type workLeaseRequest struct {
	JobID   string `json:"jobId"`
	Command string `json:"command"`
}

type downloadsRequest struct {
	Since string `json:"since"`
}

type enqueueDownloadsRequest struct {
	Drama   LibraryDrama            `json:"drama"`
	Entries []nativeDownloadEpisode `json:"entries"`
	Quality int                     `json:"quality"`
	Force   bool                    `json:"force"`
}

type controlDownloadsRequest struct {
	JobID   string `json:"jobId"`
	Command string `json:"command"`
}

type jobRequest struct {
	JobID string `json:"jobId"`
}

type finishConversionRequest struct {
	JobID      string `json:"jobId"`
	Command    string `json:"command"`
	DurationMS int64  `json:"durationMs"`
}

type cacheDownloadDanmakuRequest struct {
	JobID      string `json:"jobId"`
	DurationMS int64  `json:"durationMs"`
}

type localPlaybackRequest struct {
	Drama LibraryDrama `json:"drama"`
	Index int          `json:"index"`
}

type catalogRequest struct {
	Source   string `json:"source"`
	Category string `json:"category"`
	Query    string `json:"query"`
	Page     int    `json:"page"`
	Force    bool   `json:"force"`
}

type cachedRequest struct {
	Source        string `json:"source"`
	Category      string `json:"category"`
	AllCategories bool   `json:"allCategories"`
}

type categoriesRequest struct {
	Source string `json:"source"`
	Force  bool   `json:"force"`
}

type dramaRequest struct {
	Drama LibraryDrama `json:"drama"`
}

type dramaForceRequest struct {
	Drama LibraryDrama `json:"drama"`
	Force bool         `json:"force"`
}

type readingContentRequest struct {
	Source  string       `json:"source"`
	Drama   LibraryDrama `json:"drama"`
	Chapter Chapter      `json:"chapter"`
	Index   int          `json:"index"`
}

type comicImageRequest struct {
	Source  string `json:"source"`
	URL     string `json:"url"`
	Referer string `json:"referer"`
}

type libraryItemsRequest struct {
	Source string `json:"source"`
	Kind   string `json:"kind"`
	Page   int    `json:"page"`
}

type libraryWriteRequest struct {
	Source string       `json:"source"`
	Drama  LibraryDrama `json:"drama"`
	Kind   string       `json:"kind"`
	Add    bool         `json:"add"`
}

type castRequest struct {
	Command string       `json:"command"`
	Device  string       `json:"device"`
	Drama   LibraryDrama `json:"drama"`
	Chapter Chapter      `json:"chapter"`
	Index   int          `json:"index"`
	Quality int          `json:"quality"`
	StartMS int64        `json:"startMs"`
}

type versionRequest struct {
	Version    string `json:"version"`
	Prerelease bool   `json:"prerelease"`
}

type urlRequest struct {
	URL string `json:"url"`
}
