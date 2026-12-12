package core

import "context"

// 直播能力：模块声明 capabilities: ["live"] 后，App 通过这四个只读接口拿频道与节目单。
// 播放仍走 Provider.Detail + ResolveMedia（章节带 mediaType: live），这里不掺和播放。

type LiveCategory struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

type LiveChannel struct {
	ID      string `json:"id"`
	DramaID string `json:"dramaId"`
	Name    string `json:"name"`
	Logo    string `json:"logo,omitempty"`
	Group   string `json:"group,omitempty"`
	Number  string `json:"number,omitempty"`
	Lines   int    `json:"lines,omitempty"`
	// EPG 缺省视为有节目单；显式 false 时 App 不再请求 now/next。
	EPG *bool `json:"epg,omitempty"`
}

func (channel LiveChannel) hasEPG() bool {
	return channel.EPG == nil || *channel.EPG
}

type LiveProgram struct {
	Start       int64  `json:"start"`
	End         int64  `json:"end"`
	Title       string `json:"title"`
	Description string `json:"description,omitempty"`
}

type LiveWindow struct {
	Now  *LiveProgram `json:"now"`
	Next *LiveProgram `json:"next"`
}

type LiveProvider interface {
	LiveCategories(ctx context.Context) ([]LiveCategory, error)
	LiveChannels(ctx context.Context, category string) ([]LiveChannel, error)
}

type LiveGuide interface {
	LiveNow(ctx context.Context, channelIDs []string) (map[string]LiveWindow, error)
	LivePrograms(ctx context.Context, channelIDs []string, startMS, endMS int64) (map[string][]LiveProgram, error)
}
